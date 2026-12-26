import WebKit

/// Blocks ads in a web view, with a switch for each site.
///
///     let ads = AdBlocker()
///     ads.attach(to: configuration)           // after filter.attach, before creating the web view
///     await ads.prepare(for: url)             // in decidePolicyFor, before the main page loads
///     ads.setBlocking(false, on: url)         // then reload the page
///
/// `ads.txt` lists what to block, `ads.js` removes ads that video sites deliver themselves.
/// Apple's own rules do the blocking, so Sukut never sees or stores the addresses.
@MainActor final class AdBlocker {
    private var controller: WKUserContentController?
    private var rules: WKContentRuleList?, applied = false
    private var preparing: Task<Void, Never>?
    private let script: WKUserScript? = Bundle.main.url(forResource: "ads", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { WKUserScript(source: $0, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page) }
    private var memory: UserDefaults { .standard }

    /// For all sites. On at first.
    var isOn: Bool {
        get { memory.object(forKey: "blockAds") as? Bool ?? true }
        set { memory.set(newValue, forKey: "blockAds") }
    }
    /// Sites where the person allowed ads.
    private(set) var allowed: [String] {
        get { memory.stringArray(forKey: "adsAllowedOn") ?? [] }
        set { memory.set(newValue, forKey: "adsAllowedOn") }
    }
    /// False when `ads.txt` has a mistake.
    private(set) var isReady = false

    func attach(to configuration: WKWebViewConfiguration) {
        controller = configuration.userContentController
        preparing = Task {
            guard let url = Bundle.main.url(forResource: "ads", withExtension: "txt"), let list = try? String(contentsOf: url, encoding: .utf8) else { return }
            do { rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: Self.compile(list)); isReady = true } catch { print("ads.txt:", error.localizedDescription) }
        }
    }

    static func site(_ url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme ?? ""), var host = url.host()?.lowercased() else { return nil }
        for start in ["www.", "m.", "mobile."] where host.hasPrefix(start) && host.dropFirst(start.count).contains(".") { host.removeFirst(start.count); break }
        return host
    }
    func isBlocking(on url: URL?) -> Bool {
        guard isOn else { return false }
        guard let site = Self.site(url) else { return true }
        return !allowed.contains { site == $0 || site.hasSuffix("." + $0) }
    }
    /// Reload the page afterwards.
    func setBlocking(_ block: Bool, on url: URL?) {
        guard let site = Self.site(url) else { return }
        allowed.removeAll { site == $0 || site.hasSuffix("." + $0) }
        if !block { allowed.append(site) }
    }

    /// Turns the rules on or off for the page that is about to load.
    func prepare(for url: URL?) async {
        await preparing?.value
        guard let controller else { return }
        let wanted = isBlocking(on: url)
        guard wanted != applied else { return }
        applied = wanted
        if let rules { if wanted { controller.add(rules) } else { controller.remove(rules) } }
        // One script cannot be removed alone, so the others are put back in the same order.
        let others = controller.userScripts.filter { $0 !== script }
        controller.removeAllUserScripts()
        others.forEach(controller.addUserScript)
        if wanted, let script { controller.addUserScript(script) }
    }

    /// Turns the lines of `ads.txt` into Apple's rule format.
    private static func compile(_ list: String) throws -> String {
        func escape(_ text: Substring) -> String { text.map { ".+*?^$()[]{}|\\".contains($0) ? "\\\($0)" : "\($0)" }.joined() }
        var rules: [[String: Any]] = [], hidden: [String: [String]] = [:]
        for line in list.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty && (!line.hasPrefix("#") || line.hasPrefix("##")) {
            if let mark = line.range(of: "##") { hidden[String(line[..<mark.lowerBound]), default: []].append(String(line[mark.upperBound...])); continue }
            let slash = line.firstIndex(of: "/"), host = escape(line[..<(slash ?? line.endIndex)])
            var trigger: [String: Any] = ["url-filter": "^[a-z]+://([^/]+\\.)?" + host + (slash.map { escape(line[$0...]) } ?? "[:/]")]
            if slash == nil { trigger["load-type"] = ["third-party"] }
            rules.append(["trigger": trigger, "action": ["type": "block"]])
        }
        for (site, parts) in hidden.sorted(by: { $0.key < $1.key }) {
            var trigger: [String: Any] = ["url-filter": ".*"]
            if !site.isEmpty { trigger["if-domain"] = ["*" + site] }
            rules.append(["trigger": trigger, "action": ["type": "css-display-none", "selector": parts.joined(separator: ", ")]])
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
    }
}
