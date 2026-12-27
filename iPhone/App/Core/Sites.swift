import SwiftUI

struct Site: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    /// "youtube", "instagram" or "tiktok" for the ones Sukut starts with.
    var known: String?

    var host: String { URL(string: url)?.host()?.replacing(/^(www|m)\./, with: "") ?? url }
    /// Plain symbols, not the services' own logos.
    var symbol: String? {
        switch known {
        case "youtube": "play.rectangle.fill"
        case "instagram": "camera.fill"
        case "tiktok": "play.square.stack.fill"
        default: nil
        }
    }
}

/// The websites on Home, in the person's own order.
@MainActor @Observable final class Sites {
    static let shared = Sites()
    static let known = [Site(name: L("YouTube", "يوتيوب"), url: "https://m.youtube.com/", known: "youtube"),
                        Site(name: L("Instagram", "إنستغرام"), url: "https://www.instagram.com/", known: "instagram"),
                        Site(name: L("TikTok", "تيك توك"), url: "https://www.tiktok.com/", known: "tiktok")]
    private(set) var all: [Site] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: "websites") } }

    private init() {
        let saved = UserDefaults.standard.data(forKey: "websites").flatMap { try? JSONDecoder().decode([Site].self, from: $0) }
        // Sukut's own names follow the language. Names the person typed stay as they are.
        all = saved?.map { site in
            var site = site
            if let known = Self.known.first(where: { $0.known == site.known }), ["YouTube", "Instagram", "TikTok", "يوتيوب", "إنستغرام", "تيك توك"].contains(site.name) { site.name = known.name }
            return site
        } ?? Self.known
    }
    /// The first websites that the person removed and may want back.
    var missing: [Site] { Self.known.filter { known in !all.contains { $0.known == known.known } } }

    func add(_ site: Site) { all.append(site) }
    /// Whether this address is on Home already. Other pages of the same website are welcome.
    func has(_ url: URL, besides site: Site?) -> Bool { all.contains { $0.id != site?.id && URL(string: $0.url).map(Self.key) == Self.key(url) } }
    private static func key(_ url: URL) -> String {
        let host = (url.host() ?? "").lowercased().replacing(/^www\./, with: ""), path = url.path(percentEncoded: true)
        return host + ":\(url.port ?? 0)" + (path.hasSuffix("/") ? String(path.dropLast()) : path) + "?" + (url.query() ?? "")
    }
    func rename(_ site: Site, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = all.firstIndex(where: { $0.id == site.id }), !name.isEmpty { all[i].name = name }
    }
    func change(_ site: Site, name: String, url: URL) {
        guard let i = all.firstIndex(where: { $0.id == site.id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if all[i].url != url.absoluteString { all[i].known = nil }
        all[i].url = url.absoluteString
        all[i].name = name.isEmpty ? all[i].host : name
    }
    func remove(_ site: Site) { all.removeAll { $0.id == site.id } }
    func remove(at places: IndexSet) { all.remove(atOffsets: places) }
    func move(from places: IndexSet, to place: Int) { all.move(fromOffsets: places, toOffset: place) }
    func contains(_ url: URL?) -> Bool { guard let host = url?.host() else { return false }; return all.contains { URL(string: $0.url)?.host() == host } }
}

/// Decides whether typed text is an address or words to search for.
enum Address {
    static func url(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if text.contains("://") {
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host(percentEncoded: true), !host.isEmpty, !host.contains("%") else { return nil }
            return url
        }
        guard let url = URL(string: "https://" + text), let host = url.host(), !host.isEmpty, url.user() == nil else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numeric = parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
        if host == "localhost" || numeric { return URL(string: "http://" + text) }
        // "example.com" is an address, "3.14" and "e.g." are not.
        guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty }), let last = parts.last, last.count > 1, last.contains(where: \.isLetter) else { return nil }
        return url
    }
    @MainActor static func destination(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        // A pasted address with a mistake or a line break can hold private parts, so it is never sent to a search engine.
        if let known = url(text) { return known }
        let parts = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let isAddress = text.contains("://") || (parts[0].contains("/") && url(parts[0]) != nil)
        return isAddress ? url(parts.joined(separator: "%20")) : Preferences.shared.search.address(for: text)
    }
}
