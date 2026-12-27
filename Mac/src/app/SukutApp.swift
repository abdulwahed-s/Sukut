import SwiftUI

// AppKit chooses the title bar and split-view direction before constructing the
// SwiftUI App. Keep these overrides process-local and install them before NSApp.
@main
enum Launch {
    @MainActor private(set) static var lock: Int32 = -1

    @MainActor static func main() {
        if showRunningCopy() { return }
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        for key in ["setupSeen", "startFiltering"] {
            if let index = CommandLine.arguments.firstIndex(of: "-" + key),
               CommandLine.arguments.dropFirst(index + 1).first?.hasPrefix("-") ?? true {
                arguments[key] = true
            }
        }
        arguments["AppleTextDirection"] = isArabic
        arguments["NSForceRightToLeftWritingDirection"] = isArabic
        // The window keeps its own frame. After a crash or force quit, macOS would
        // otherwise restore a saved state without windows and show nothing.
        arguments["ApplePersistenceIgnoreState"] = true
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        NSWindow.allowsAutomaticWindowTabbing = false
        SukutApp.main()
    }

    // Finder starts a second copy from another folder or disk image. Two copies
    // would capture each other's sound, so show the first one and leave. The
    // system releases the lock when its owner ends, even after a crash.
    @MainActor private static func showRunningCopy() -> Bool {
        #if SUKUT_PREVIEW
        return false
        #else
        // Keep the lock local to this Mac even with a shared or read-only home.
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard let id = Bundle.main.bundleIdentifier,
              (1...path.count).contains(confstr(_CS_DARWIN_USER_DIR, &path, path.count)) else { return false }
        let folder = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        let fd = open(folder.appendingPathComponent(id + ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return false }
        defer { if lock != fd { close(fd) } }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1 else { return false }
        // Only the owner advertises itself. Other copies may be handing over
        // files too. A quitting owner can take three seconds to release the tap.
        for _ in 0..<80 {
            var pid = getpid()
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                guard pwrite(fd, &pid, MemoryLayout<pid_t>.size, 0) == MemoryLayout<pid_t>.size else { return false }
                lock = fd
                return false
            }
            if errno == EINTR { continue }
            guard errno == EWOULDBLOCK else { return false }
            if pread(fd, &pid, MemoryLayout<pid_t>.size, 0) == MemoryLayout<pid_t>.size,
               pid > 0, pid != getpid(), let copy = NSRunningApplication(processIdentifier: pid),
               copy.bundleIdentifier == id, !copy.isTerminated, let url = copy.bundleURL {
                let handover = Handover(to: copy, at: url)
                NSApplication.shared.delegate = handover
                withExtendedLifetime(handover) { NSApplication.shared.run() }
                return true
            }
            usleep(50_000)
        }
        return false
        #endif
    }
}

// Runs in the second copy only. AppKit delivers a file opened from Finder just
// before it finishes launching, so wait for that and pass the file on.
@MainActor private final class Handover: NSObject, NSApplicationDelegate {
    private let copy: NSRunningApplication
    private let url: URL
    private var files = [URL]()

    init(to copy: NSRunningApplication, at url: URL) {
        self.copy = copy
        self.url = url
    }

    func application(_ application: NSApplication, open urls: [URL]) { files += urls }

    func applicationDidFinishLaunching(_ notification: Notification) {
        forward()
    }

    private func forward() {
        let batch = files
        files.removeAll()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { [self] _, error in
            DispatchQueue.main.async {
                if error != nil { self.failed(batch) }
                // More open events can arrive while Launch Services is busy.
                if self.files.isEmpty { exit(0) }
                self.forward()
            }
        }
        // Launch Services takes 20 seconds to notice that the running copy's
        // app was moved or deleted.
        guard FileManager.default.fileExists(atPath: url.path) else { done(nil, CocoaError(.fileNoSuchFile)); return }
        if batch.isEmpty {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: done)
        } else {
            NSWorkspace.shared.open(batch, withApplicationAt: url, configuration: configuration, completionHandler: done)
        }
    }

    // Never drop a file without a word.
    private func failed(_ batch: [URL]) {
        copy.activate()
        guard !batch.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L("Video", "Can’t open this file")
        alert.informativeText = L("Video", "Quit Sukut, then open the file again.")
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
        alert.runModal()
    }
}

struct SukutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        Window(L("Core", "Sukut"), id: "main") {
            MainWindow()
                #if SUKUT_PREVIEW
                .previewTextSize()
                #endif
                .buttonStyle(KeyButtonStyle(.automatic))
                .frame(minWidth: 640, minHeight: 400)
                .environment(app.navigation)
                .environment(app.preferences)
                .environment(app.audio)
                .environment(app.phone)
                .environment(app.video)
                .environment(app.files)
                .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
                .environment(\.locale, Locale(identifier: isArabic ? "ar" : "en"))
                // Preferences sets the theme for the whole app. SwiftUI's
                // preferredColorScheme leaves half of it behind when it returns to nil.
        }
        .defaultSize(width: 1080, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            VideoCommands(video: app.video, files: app.files, navigation: app.navigation)
            SukutCommands(app: app)
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = Preferences()
    let navigation = Navigation()
    let phone = PhoneModel()
    let video = VideoModel()
    let files = FileModel()
    lazy var audio: AudioModel = {
        let model = AudioModel(video: video)
        video.connect(model, preferences: preferences)
        files.connect(model, navigation: navigation)
        return model
    }()
    lazy var sleepRecovery = SleepRecovery(audio: audio)
    private(set) var menu: MenuBarController?
    private var quitting = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        navigation.quietLaunch = isLoginLaunch
        // Before the first window, or its search field keeps the system theme's text color.
        preferences.applyAppearance()
    }

    private var isLoginLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem ||
            event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = MenuBarController(audio: audio, video: video, navigation: navigation, preferences: preferences)
        menu?.install()
        observeWorkspace()
        CopyPlace.cleanUp()
        navigation.quietLaunch = navigation.quietLaunch || isLoginLaunch
        if navigation.quietLaunch { navigation.window?.orderOut(nil) }
        audio.refresh()
        let d = UserDefaults.standard
        // A language relaunch can override this launch only, including an explicit NO.
        let start = d.object(forKey: "startFiltering") == nil ? audio.filterOnOpen : d.bool(forKey: "startFiltering")
        if start { audio.start() }
        guard !navigation.quietLaunch else { return }
        #if SUKUT_PREVIEW
        if video.startPreview() { return }
        if FilesFlowTest.start(files, audio, navigation) { return }
        #endif
        if let path = d.string(forKey: "openVideo"), !path.isEmpty { video.open(URL(fileURLWithPath: path)) }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { menu?.commands(dock: true) }

    private var arrived = [URL]()
    private var arrival: Task<Void, Never>?

    func application(_ application: NSApplication, open urls: [URL]) {
        // Finder can send several files in one event, even with the main window closed.
        guard urls.contains(where: \.isFileURL) else { return }
        navigation.openingFile = true
        _ = audio // Connect the player before the first window appears.
        // Files of different kinds come one after the other, although they were opened together.
        arrived += urls
        arrival?.cancel()
        arrival = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let urls = arrived
            arrived = []
            show(urls)
        }
    }

    private func show(_ urls: [URL]) {
        guard !quitting else { return }
        if FileModel.wants(urls) {
            // One file plays at once. Several go to the list.
            navigation.page = .files
            files.add(urls)
            DispatchQueue.main.async { [self] in
                navigation.show(.files)
                navigation.openingFile = false
            }
            return
        }
        video.openFiles(urls)
        DispatchQueue.main.async { [self] in
            // The main window may have finished opening after the player.
            video.show()
            navigation.openingFile = false
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard navigation.reopen != nil else { return true }
        navigation.show()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if video.saving {
            // Release the tap before asking. Keep the main queue free for the
            // export callback, which reissues Quit after cleaning up.
            if audio.canStop { audio.stop() }
            menu?.dismiss()
            video.requestExit(.quit)
            return .terminateCancel
        }
        if files.saving {
            if audio.canStop { audio.stop() }
            menu?.dismiss()
            files.requestExit { NSApp.terminate(nil) }
            return .terminateCancel
        }
        if !quitting {
            quitting = true
            if Launch.lock >= 0 { ftruncate(Launch.lock, 0) }
            phone.shutdown()
            menu?.dismiss()
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willBeginSheetNotification, object: nil)
            video.close()
            files.close()
            audio.shutdown { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }
}

struct MainWindow: View {
    @Environment(Navigation.self) private var navigation
    @Environment(VideoModel.self) private var video
    @Environment(FileModel.self) private var files
    @Environment(AudioModel.self) private var audio
    @Environment(\.openWindow) private var openWindow
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var targeted = false

    var body: some View {
        @Bindable var navigation = navigation
        NavigationSplitView(columnVisibility: $visibility) {
            Sidebar().navigationSplitViewColumnWidth(min: 170, ideal: 205, max: 260)
        } detail: {
            Group {
                switch navigation.page {
                case .audio: AudioPage()
                case .files: FilesPage()
                case .phone: PhonePage()
                case .appearance: AppearancePage()
                case .news: NewsPage()
                case .settings: SettingsPage()
                case .help: HelpPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .revealKeyboardFocus()
            .environment(\.keyboardInside, nil)
            .navigationTitle(navigation.page.title)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            if audio.phase == .starting {
                ToolbarItem(placement: .primaryAction) {
                    Button(audio.powerTitle, action: audio.stop)
                }
            }
        }
        .environment(\.keyboardInside, 500)
        .background(WindowReader(onWindow: navigation.attach))
        .onAppear { navigation.reopen = { [openWindow] in openWindow(id: "main") } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            navigation.constrainFrame()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            navigation.presentWelcomeIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if navigation.quietLaunch, let window = note.object as? NSWindow, window === navigation.window {
                window.orderOut(nil)
            } else { navigation.presentWelcomeIfNeeded() }
        }
        .sheet(isPresented: $navigation.upgrade) { UpgradeWelcome() }
        .sheet(isPresented: $navigation.setup) { SetupPage() }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            if navigation.page == .files || FileModel.wants(urls) {
                guard files.add(urls) else { return false }
                navigation.page = .files
                return true
            }
            return video.openFiles(urls)
        } isTargeted: { targeted = $0 }
    }
}

private struct Sidebar: View {
    @Environment(Navigation.self) private var navigation
    @FocusState private var focused: Page?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                SeenMark()
                Text(L("Core", "Sukut")).font(.system(size: 16, weight: .semibold))
                Spacer()
            }.padding(.horizontal, 18).padding(.vertical, 14)
            group([.audio, .files, .phone, .appearance])
            Divider().padding(.horizontal, 16)
            group([.news, .settings, .help]).frame(height: 132)
        }
    }

    private func group(_ pages: [Page]) -> some View {
        let selection = Binding<Page?>(get: { pages.contains(navigation.page) ? navigation.page : nil },
                                       set: { if let page = $0 { navigation.page = page } })
        return List(pages, selection: selection) { page in
            Label(page.title, systemImage: page.symbol).padding(.vertical, 4).tag(page)
        }.listStyle(.sidebar)
            .focused($focused, equals: pages[0])
            .overlay {
                // A list without a selected row draws no focus of its own.
                if focused == pages[0] && !pages.contains(navigation.page) { KeyboardRing().padding(.horizontal, 8) }
            }
    }
}
