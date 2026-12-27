import AppKit
import Observation
import ServiceManagement

struct WindowBackground: Equatable {
    var tinted = false
    var rgb = 0x2379B5

    init() {}

    init(_ defaults: UserDefaults, dark: Bool) {
        let key = dark ? "darkBackground" : "lightBackground"
        tinted = defaults.bool(forKey: key)
        if defaults.object(forKey: key + "RGB") != nil {
            rgb = defaults.integer(forKey: key + "RGB") & 0xFFFFFF
        }
    }

    func save(_ defaults: UserDefaults, dark: Bool) {
        let key = dark ? "darkBackground" : "lightBackground"
        defaults.set(tinted, forKey: key)
        defaults.set(rgb, forKey: key + "RGB")
    }
}

@MainActor @Observable final class Preferences {
    private let defaults = UserDefaults.standard
    var appearance: Int { didSet { defaults.set(appearance, forKey: "appearance"); applyAppearance() } }
    var compact: Bool { didSet { defaults.set(compact, forKey: "compact") } }
    var animations: Bool { didSet { defaults.set(animations, forKey: "animations") } }
    var keepRunning: Bool { didSet { defaults.set(keepRunning, forKey: "keepRunning") } }
    var language: String {
        didSet {
            guard language != oldValue else { return }
            if language.isEmpty { defaults.removeObject(forKey: "AppleLanguages") }
            else { defaults.set([language], forKey: "AppleLanguages") }
            offerReopen = true
        }
    }
    var offerReopen = false
    var reopenFailed = false
    private(set) var login = SMAppService.mainApp.status
    private(set) var loginError = ""
    private(set) var design: Int
    private(set) var shade: Int
    private(set) var light: WindowBackground
    private(set) var dark: WindowBackground
    var previewBackground: WindowBackground?
    var previewDark = false

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["keepRunning": true, "animations": true])
        appearance = max(0, min(2, d.integer(forKey: "appearance")))
        compact = d.bool(forKey: "compact")
        animations = d.bool(forKey: "animations")
        keepRunning = d.bool(forKey: "keepRunning")
        let stored = d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        language = (stored?["AppleLanguages"] as? [String])?.first ?? ""
        design = d.object(forKey: "iconDesign") == nil ? 4 : max(0, min(5, d.integer(forKey: "iconDesign")))
        shade = max(0, min(8, d.integer(forKey: "iconColor")))
        light = WindowBackground(d, dark: false)
        dark = WindowBackground(d, dark: true)
        #if SUKUT_PREVIEW
        if d.bool(forKey: "previewTint") {
            previewDark = appearance == 2
            previewBackground = previewDark ? dark : light
            previewBackground?.tinted = true
        }
        if d.bool(forKey: "previewApproval") { login = .requiresApproval }
        #endif
    }

    func background(dark: Bool) -> WindowBackground {
        if previewDark == dark, let previewBackground { return previewBackground }
        return dark ? self.dark : light
    }

    func commitBackground() {
        guard let previewBackground else { return }
        previewBackground.save(defaults, dark: previewDark)
        if previewDark { dark = previewBackground } else { light = previewBackground }
        self.previewBackground = nil
    }

    func applyAppearance() {
        NSApp.appearance = appearance == 0 ? nil : NSAppearance(named: appearance == 1 ? .aqua : .darkAqua)
        if defaults.object(forKey: "iconDesign") != nil || defaults.object(forKey: "iconColor") != nil {
            previewIcon(design: design, shade: shade)
        }
    }

    private func previewIcon(design: Int, shade: Int) {
        NSApp.applicationIconImage = design == 4 && shade == 0 ? nil : SeenMark.icon(design: design, shade: shade)
    }

    func setIcon(design: Int, shade: Int) {
        self.design = design
        self.shade = shade
        defaults.set(design, forKey: "iconDesign")
        defaults.set(shade, forKey: "iconColor")
        previewIcon(design: design, shade: shade)
    }

    func refreshLogin() {
        #if SUKUT_PREVIEW
        if defaults.bool(forKey: "previewApproval") { return }
        #endif
        login = SMAppService.mainApp.status
    }

    func setLogin(_ enabled: Bool) {
        #if SUKUT_PREVIEW
        if defaults.bool(forKey: "previewApproval") {
            login = enabled ? .requiresApproval : .notRegistered
            return
        }
        #endif
        refreshLogin()
        loginError = ""
        guard (login == .enabled || login == .requiresApproval) != enabled else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = L("Settings", "Could not change the login item.") }
        refreshLogin()
    }

    func reset() {
        setLogin(false)
        compact = false
        animations = true
        keepRunning = true
        previewBackground = nil
        light = WindowBackground()
        dark = WindowBackground()
        light.save(defaults, dark: false)
        dark.save(defaults, dark: true)
        setIcon(design: 4, shade: 0)
        appearance = 0
        language = ""
    }

    func reopen() { reopen(resumeSystemAudio: false) }

    func reopen(resumeSystemAudio: Bool) {
        do { try LanguageRelaunch.begin(resume: resumeSystemAudio) }
        catch { reopenFailed = true }
    }
}
