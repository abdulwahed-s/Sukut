import SwiftUI

/// Choices kept on this iPhone. Sukut keeps no list of visited pages.
@MainActor @Observable final class Preferences {
    static let shared = Preferences()
    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String {
            switch self {
            case .system: L("System", "النظام")
            case .light: L("Light", "فاتح")
            case .dark: L("Dark", "داكن")
            }
        }
        var style: UIUserInterfaceStyle { self == .light ? .light : self == .dark ? .dark : .unspecified }
    }
    enum Search: String, CaseIterable, Identifiable {
        case duckduckgo, google, bing
        var id: String { rawValue }
        var title: String { self == .duckduckgo ? "DuckDuckGo" : self == .google ? "Google" : "Bing" }
        func address(for words: String) -> URL {
            var parts = URLComponents(string: self == .duckduckgo ? "https://duckduckgo.com/" : self == .google ? "https://www.google.com/search" : "https://www.bing.com/search")!
            parts.queryItems = [URLQueryItem(name: "q", value: words)]
            return parts.url!
        }
    }

    var appearance: Appearance { didSet { memory.set(appearance.rawValue, forKey: "appearance"); applyAppearance() } }
    var search: Search { didSet { memory.set(search.rawValue, forKey: "search") } }
    var startsOn: Bool { didSet { memory.set(startsOn, forKey: "startsOn") } }
    var introSeen: Bool { didSet { memory.set(introSeen, forKey: "introSeen") } }
    @ObservationIgnored private let memory = UserDefaults.standard

    private init() {
        appearance = memory.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        search = memory.string(forKey: "search").flatMap(Search.init) ?? .duckduckgo
        startsOn = memory.object(forKey: "startsOn") as? Bool ?? true
        introSeen = memory.bool(forKey: "introSeen")
    }
    func applyAppearance() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = appearance.style }
        }
    }
}
