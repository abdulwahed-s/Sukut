import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case audio, files, phone, appearance, news, settings, help
    var id: Self { self }
    var title: String {
        switch self {
        case .audio: L("Core", "Audio")
        case .files: L("Core", "Filter a File")
        case .phone: L("Core", "Phone")
        case .appearance: L("Core", "Appearance")
        case .news: L("Core", "What’s New")
        case .settings: L("Core", "Settings")
        case .help: L("Core", "Help")
        }
    }
    var symbol: String {
        switch self {
        case .audio: "waveform"
        case .files: "film"
        case .phone: "iphone"
        case .appearance: "paintpalette"
        case .news: "sparkles"
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }
}

@MainActor @Observable final class Navigation {
    var page = Page(rawValue: UserDefaults.standard.string(forKey: "page") ?? "") ?? .audio
    var setup = false
    var setupCloseRequests = 0
    var upgrade = false
    var quietLaunch = false
    @ObservationIgnored var openingFile = false
    private var pendingUpgrade = SetupHistory.upgrade
    private var pendingSetup = !UserDefaults.standard.bool(forKey: "setupSeen")

    func presentWelcomeIfNeeded() {
        guard !quietLaunch, !openingFile, NSApp.isActive, window?.isKeyWindow == true, !setup, !upgrade else { return }
        if pendingSetup {
            pendingSetup = false
            setup = true
        } else if pendingUpgrade {
            pendingUpgrade = false
            upgrade = true
        }
    }
    var performance = false
    var audioHelp = false
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var reopen: (() -> Void)?

    func show(_ destination: Page? = nil) {
        let orderedOut = quietLaunch
        quietLaunch = false
        if NSApp.isHidden { NSApp.unhide(nil) }
        if let destination { page = destination }
        if let window, orderedOut || window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else { reopen?() }
        NSApp.activate()
    }

    @ObservationIgnored private var closeObserver: NSObjectProtocol?

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        // Only closing the main window counts. Hiding, minimizing and
        // dismissing a player, panel or sheet must leave capture alone.
        let center = NotificationCenter.default
        if let closeObserver { center.removeObserver(closeObserver) }
        closeObserver = center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            guard !UserDefaults.standard.bool(forKey: "keepRunning") else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        window.minSize = NSSize(width: 640, height: 480)
        window.isRestorable = false
        var restore = window.setFrameUsingName("SukutHome")
        #if SUKUT_PREVIEW
        if let size = UserDefaults.standard.string(forKey: "previewSize") {
            let values = size.split(separator: "x").compactMap { Int($0) }
            if values.count == 2 {
                let requested = NSSize(width: max(640, values[0]), height: max(480, values[1]))
                window.setFrame(NSRect(origin: .zero, size: requested), display: false)
                window.center()
                restore = true
                // SwiftUI can revise the content minimum after mounting the sidebar.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak window] in
                    guard let window, window.frame.size != requested else { return }
                    window.minSize = NSSize(width: 640, height: 480)
                    window.setFrame(NSRect(origin: window.frame.origin, size: requested), display: true)
                    self?.constrainFrame()
                }
            }
        } else {
            window.setFrameAutosaveName("SukutHome")
        }
        #else
        window.setFrameAutosaveName("SukutHome")
        #endif
        if !restore {
            window.setFrame(NSRect(x: 0, y: 0, width: 1080, height: 760), display: false)
            window.center()
        }
        constrainFrame()
        if quietLaunch { window.orderOut(nil) } else { presentWelcomeIfNeeded() }
    }

    func constrainFrame() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(visible.width, max(640, frame.width))
        frame.size.height = min(visible.height, max(480, frame.height))
        frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - frame.height))
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
}

struct WindowReader: NSViewRepresentable {
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let window = view.window { onWindow(window) } }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        let dark = scheme == .dark
        let surface = preferences.background(dark: dark).surface(dark: dark, contrast: contrast)
        DispatchQueue.main.async {
            if let window = view.window, window.backgroundColor != surface {
                window.backgroundColor = surface
            }
        }
    }
}
