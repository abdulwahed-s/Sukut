import AppKit
import Observation

enum AudioMode: Int, CaseIterable, Identifiable {
    case musicFilter = 1, customMix, strict
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .musicFilter: L("Audio", "Music Filter")
        case .customMix: L("Audio", "Custom Mix")
        case .strict: L("Audio", "Strict")
        }
    }
    var symbol: String {
        switch self {
        case .musicFilter: "waveform"
        case .customMix: "slider.horizontal.3"
        case .strict: "lock"
        }
    }
    func detail(advanced: Bool) -> String {
        switch self {
        case .musicFilter: L("Audio", "Remove music, keep speech")
        case .customMix: advanced ? L("Audio", "Mix voice, music and background") : L("Audio", "Adjust background sounds")
        case .strict: L("Audio", "Isolate speech only")
        }
    }
}

enum Profile: Int, CaseIterable, Identifiable {
    case lowest = 0, balanced = 1, high = 4, maximum = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .lowest: L("Audio", "Lowest")
        case .balanced: L("Audio", "Balanced")
        case .high: L("Audio", "High")
        case .maximum: L("Audio", "Maximum")
        }
    }
}

struct Performance: Equatable {
    var smart: Bool
    var profile: Profile
    var cpu: Int
    var buffering: Int { smart ? 3 : profile.rawValue }
    var title: String { smart ? L("Audio", "Smart Mode") : profile.title }
    static var cpuNames: [String] {
        [L("Audio", "Off"), L("Audio", "Light"), L("Audio", "Moderate"), L("Audio", "Maximum")]
    }
}

enum RouteKind: Identifiable {
    case source, output
    var id: Self { self }
    var title: String { self == .source ? L("Audio", "Audio Source") : L("Audio", "Output Device") }
    var symbol: String { self == .source ? "macwindow" : "hifispeaker" }
    var automatic: String { self == .source ? L("Audio", "All System Audio") : L("Audio", "Follow System Default") }
    var missing: String { self == .source ? L("Audio", "Selected app unavailable") : L("Audio", "Selected device unavailable") }
}

enum AudioPhase: String {
    case off, starting, on, standby, stopping, failed, sourceMissing, warning
    var running: Bool { self == .on || self == .standby }
    var active: Bool { running || self == .warning }
    var busy: Bool { self == .starting || self == .stopping }
    var title: String {
        switch self {
        case .off: L("Audio", "Sukut is off")
        case .starting: L("Audio", "Starting…")
        case .on: L("Audio", "Sukut is on")
        case .standby: L("Audio", "Standby · Waiting for sound")
        case .stopping: L("Audio", "Stopping…")
        case .failed: L("Audio", "Filtering stopped")
        case .sourceMissing: L("Audio", "Source unavailable")
        case .warning: L("Audio", "No sound detected")
        }
    }
}

@MainActor @Observable final class AudioModel {
    private let session = SukutAudio()
    private let defaults = UserDefaults.standard
    private let video: VideoModel
    @ObservationIgnored private var monitor: Timer?
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var afterRefresh: (() -> Void)?
    @ObservationIgnored private var quitting = false
    @ObservationIgnored private var checking = false
    // Filtered sound has played since the last start. Announced once.
    @ObservationIgnored private(set) var confirmed = false
    @ObservationIgnored private var clicks = 0
    @ObservationIgnored private var lastClick = 0.0
    private(set) var phase = AudioPhase.off {
        didSet {
            guard phase != oldValue, !quitting else { return }
            switch phase {
            case .starting, .failed, .sourceMissing:
                confirmed = false
                announce(phase.title)
            case .warning: announce(phase.title)
            case .standby where oldValue == .starting: announce(phase.title)
            case .on where !confirmed:
                // Once per session. Sound that pauses and resumes is not news.
                confirmed = true
                announce(phase.title)
            case .off where oldValue == .stopping: announce(phase.title)
            default: break
            }
        }
    }
    private(set) var message = ""
    private(set) var recovery = SKRecovery.retry
    private(set) var sources = [AudioRoute]()
    private(set) var outputs = [AudioRoute]()
    private var selectedSource = AudioRoute(id: "", name: "")
    var source: String { selectedSource.id }
    private(set) var output: String
    private(set) var refreshing = false
    private(set) var routeError = ""
    private(set) var mode: AudioMode
    private(set) var performance: Performance
    private(set) var advanced: Bool
    var asksForCode = false
    var filterOnOpen = UserDefaults.standard.bool(forKey: "filterOnOpen") {
        didSet { defaults.set(filterOnOpen, forKey: "filterOnOpen") }
    }
    var background: Int { didSet { update("background", background) } }
    var voice: Int { didSet { update("voice", voice, apply: advanced) } }
    var music: Int { didSet { update("music", music, apply: advanced) } }
    var ambience: Int { didSet { update("ambience", ambience, apply: advanced) } }
    private static let initialGain = 6
    var amplification: Int { didSet { update("amplification", amplification) } }
    var amplify: Bool { didSet { update("amplify", amplify) } }
    var canStop: Bool { phase.active || phase == .starting }
    var powerTitle: String {
        if phase == .stopping { return phase.title }
        return canStop ? L("Audio", "Stop Filtering") : L("Audio", "Start Filtering")
    }

    #if SUKUT_PREVIEW
    private let simulated: Bool
    #endif

    init(video: VideoModel) {
        self.video = video
        let d = UserDefaults.standard
        d.register(defaults: ["mode": 1, "buffering": 3, "background": 0, "voice": 0,
                              "music": -20, "ambience": 0])
        func read(_ key: String, _ bounds: ClosedRange<Int>) -> Int {
            min(bounds.upperBound, max(bounds.lowerBound, d.integer(forKey: key)))
        }
        mode = AudioMode(rawValue: read("mode", 1...3)) ?? .musicFilter
        let level = read("buffering", 0...4)
        let manual = level == 3 ? d.object(forKey: "manualProfile") as? Int ?? 1 : level
        performance = Performance(smart: level == 3, profile: Profile(rawValue: manual) ?? .balanced,
                                  cpu: read("cpuSaving", 0...3))
        output = d.string(forKey: "output") ?? ""
        advanced = d.bool(forKey: "advanced")
        background = read("background", -20...10)
        voice = read("voice", -21...10)
        music = read("music", -21...10)
        ambience = read("ambience", -21...10)
        // A fresh install has a suggested gain but no boost. Preserve explicit
        // zeroes and migrate older installations that stored only the gain.
        let savedGain = d.object(forKey: "amplification").map { _ in read("amplification", 0...20) }
        amplification = savedGain ?? Self.initialGain
        amplify = d.object(forKey: "amplify") == nil ? (savedGain ?? 0) > 0 : d.bool(forKey: "amplify")
        if d.bool(forKey: "needsSource") {
            selectedSource = AudioRoute(id: "missing", name: RouteKind.source.missing, sourceObject: "missing")
        }
        #if SUKUT_PREVIEW
        simulated = d.object(forKey: "previewState") != nil || d.object(forKey: "previewMode") != nil
        if simulated {
            mode = AudioMode(rawValue: d.integer(forKey: "previewMode")) ?? mode
            phase = AudioPhase(rawValue: d.string(forKey: "previewState") ?? "") ?? .off
            output = ""
            if d.bool(forKey: "previewRoutes") {
                sources = AudioRoute.previewApps
                outputs = AudioRoute.previewOutputs
                selectedSource = sources[0]
                output = "5"
            }
            switch phase {
            case .failed:
                recovery = .permission
                message = L("Errors", "Sukut received no audio. Check its system audio recording permission.")
            case .warning:
                recovery = .permission
                message = L("Errors", "Sukut hears only silence. Allow it in System Settings → Privacy & Security → Screen & System Audio Recording, then start again.")
            case .sourceMissing:
                recovery = .source
                selectedSource = AudioRoute(id: "missing", name: RouteKind.source.missing)
                message = L("Errors", "The selected audio app closed.")
            default: break
            }
        }
        #endif
        sync()
    }

    private func sync() {
        session.mode = mode.rawValue
        session.buffering = performance.buffering
        session.cpuSaving = performance.cpu
        session.output = output
        session.source = selectedSource.sourceObject
        session.sourcePID = selectedSource.pid
        session.advanced = advanced
        session.background = background
        session.voice = voice
        session.music = music
        session.ambience = ambience
        session.amplification = amplify ? amplification : 0
        video.setMix(VideoMix(mode: mode, advanced: advanced, levels: session.levels))
    }

    private func update(_ key: String, _ value: Any, apply: Bool = true) {
        defaults.set(value, forKey: key)
        guard apply else { return }
        sync()
        #if SUKUT_PREVIEW
        if simulated { return }
        #endif
        if phase.active || phase == .starting {
            session.apply { [weak self] report in
                guard let self, canStop, report.state == .failed else { return }
                receive(report)
            }
        }
    }

    func select(_ newMode: AudioMode) {
        guard mode != newMode else { return }
        clicks = 0
        mode = newMode
        update("mode", mode.rawValue)
    }

    func pressMode(_ newMode: AudioMode) {
        select(newMode)
        let now = ProcessInfo.processInfo.systemUptime
        if newMode != .customMix || now - lastClick > 0.85 { clicks = 0 }
        guard newMode == .customMix else { return }
        lastClick = now
        clicks += 1
        if clicks == 5 {
            clicks = 0
            if advanced {
                advanced = false
                update("advanced", false)
            } else { asksForCode = true }
        }
    }

    var lockSeconds: Int { session.lockSeconds }
    var attemptsRemaining: Int { session.attemptsRemaining }
    func unlock(_ code: String) -> Bool {
        guard !advanced, session.unlock(code) else { return false }
        // Seed only on explicit unlock. Relaunching in advanced mode keeps
        // the saved stems. Publish all three together when enabling the mix.
        voice = 0
        music = -20
        ambience = background
        advanced = true
        update("advanced", true)
        asksForCode = false
        return true
    }

    func apply(_ settings: Performance) {
        guard !phase.busy, settings != performance else { return }
        let rebuild = settings.buffering != performance.buffering
        performance = settings
        defaults.set(settings.buffering, forKey: "buffering")
        defaults.set(settings.profile.rawValue, forKey: "manualProfile")
        defaults.set(settings.cpu, forKey: "cpuSaving")
        if rebuild { restartIfActive() }
        else { update("cpuSaving", settings.cpu) }
    }

    // Keep the selected stream reachable even if it goes quiet. Search and
    // Show All can still reach every process that Core Audio exposes.
    func routes(_ kind: RouteKind, all: Bool = false) -> [AudioRoute] {
        let rows = kind == .output ? outputs : sources.filter {
            all || ($0.application && $0.running) || $0.id == source
        }
        return [AudioRoute(id: "", name: kind.automatic)] + rows
    }

    func selected(_ kind: RouteKind) -> String { kind == .source ? source : output }
    func routeName(_ kind: RouteKind) -> String {
        routes(kind).first { $0.id == selected(kind) }?.name ?? kind.missing
    }

    func choose(_ kind: RouteKind, id: String) {
        guard !phase.busy, !quitting, let route = routes(kind, all: true).first(where: { $0.id == id }) else { return }
        let recovering = (kind == .source && recovery == .source) || (kind == .output && recovery == .output)
        guard selected(kind) != id || recovering else { return }
        if kind == .source {
            selectedSource = route
            // Remember the scope, never the process identity. Start from a
            // shortcut after relaunch must still require a fresh choice.
            defaults.set(!id.isEmpty, forKey: "needsSource")
            if !id.isEmpty { filterOnOpen = false }
        } else {
            output = id
            defaults.set(id, forKey: "output")
        }
        if recovering {
            phase = .off
            message = ""
            recovery = .retry
        }
        restartIfActive()
    }

    func refreshThenShowMenu(_ show: @escaping () -> Void) {
        // Don't queue the Stop command behind a pending permission prompt.
        if phase.busy { show(); return }
        afterRefresh = show
        refresh()
    }

    func refresh() {
        #if SUKUT_PREVIEW
        if simulated { finishRefresh(); return }
        #endif
        guard !quitting else { return }
        guard !refreshing else { refreshPending = true; return }
        refreshing = true
        session.routes { [weak self] apps, devices, error in
            Task { @MainActor [weak self] in
                guard let self, !quitting else { return }
                defer { finishRefresh() }
                routeError = error
                guard error.isEmpty else {
                    sources = []
                    outputs = []
                    return
                }
                let (running, symbols) = await RouteMetadata.read(processes: apps.map(\.key), devices: devices.map(\.key))
                guard !quitting, !refreshPending else { return }
                sources = AudioRoute.applications(apps, running: running)
                outputs = devices.map { AudioRoute(id: $0.key, name: $0.name, symbol: symbols[$0.key]) }
            }
        }
    }

    private func finishRefresh() {
        refreshing = false
        if refreshPending { refreshPending = false; refresh(); return }
        let show = afterRefresh
        afterRefresh = nil
        show?()
    }

    private func restartIfActive() {
        if phase.active { start() }
    }

    func toggle() {
        if canStop { stop() } else { start() }
    }

    func start() {
        guard !phase.busy, !quitting else { return }
        if source == "missing" {
            phase = .sourceMissing
            recovery = .source
            message = L("Errors", "Choose an app that is playing audio.")
            return
        }
        #if SUKUT_PREVIEW
        if simulated {
            guard phase != .sourceMissing else { return }
            phase = .on
            message = ""
            recovery = .retry
            return
        }
        #else
        guard Launch.lock >= 0 else {
            phase = .failed
            recovery = .retry
            message = L("Errors", "Sukut couldn’t verify that it’s the only copy running. Quit all copies and reopen Sukut to filter audio.")
            return
        }
        #endif
        pauseMonitor()
        phase = .starting
        recovery = .retry
        message = ""
        sync()
        session.start { [weak self] in self?.receive($0) }
    }

    // Reset only while stopped. Changing the source during capture would
    // otherwise broaden a single-app session to all system audio.
    func resetSettings() {
        guard !phase.active, !phase.busy else { return }
        filterOnOpen = false
        choose(.source, id: "")
        choose(.output, id: "")
        apply(Performance(smart: true, profile: .balanced, cpu: 0))
        select(.musicFilter)
        advanced = false
        update("advanced", false)
        background = 0
        voice = 0
        music = -20
        ambience = 0
        amplify = false
        amplification = Self.initialGain
    }

    func stop() { stopThen {} }

    func interruptSession() {
        guard canStop else { return }
        stopThen { [weak self] in
            self?.message = L("MenuBar", "Filtering stopped when the Mac session changed. Start again when you’re ready.")
            self?.recovery = .retry
            self?.phase = .failed
        }
    }

    func stopThen(_ completion: @escaping () -> Void) {
        guard canStop, !quitting else { return }
        #if SUKUT_PREVIEW
        if simulated { phase = .off; message = ""; completion(); return }
        #endif
        pauseMonitor()
        message = phase == .starting ? L("Audio", "Sukut will stop as soon as macOS responds.") : ""
        phase = .stopping
        recovery = .retry
        session.stop { [weak self] report in
            self?.receive(report)
            if self?.phase == .off { completion() }
        }
    }

    private func receive(_ report: SKAudioReport, idle: Bool = false) {
        checking = false
        message = report.message
        recovery = report.recovery
        switch report.state {
        case .active:
            // An explicit device may have returned since the previous failure.
            if phase == .starting && (!output.isEmpty || !source.isEmpty) { refresh() }
            if idle && !source.isEmpty {
                // Other applications playing cannot prove a quiet selected app
                // has a permission problem.
                message = ""
                recovery = .retry
            }
            // "On" only after sound has arrived and played filtered. Until then
            // a running session is waiting, perhaps without permission.
            phase = !message.isEmpty ? .warning : idle || !report.heard ? .standby : .on
            if monitor == nil {
                let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                    Task { @MainActor in
                        guard let self else { timer.invalidate(); return }
                        self.check()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                monitor = timer
            }
        case .restart:
            phase = .off
            start()
        case .stopped:
            phase = .off
            pauseMonitor()
        default:
            phase = recovery == .source ? .sourceMissing : .failed
            pauseMonitor()
            refresh()
        }
    }

    private func check() {
        guard phase.active, !checking, !quitting else { return }
        checking = true
        let route = selectedSource.sourceObject
        Task { [weak self, weak monitor] in
            let idle = await RouteMetadata.isIdle(source: route)
            guard let self, let monitor, self.monitor === monitor, phase.active else { return }
            session.check { [weak self] report in
                guard let self, phase.active else { return }
                receive(report, idle: idle)
            }
        }
    }

    private func pauseMonitor() {
        monitor?.invalidate()
        monitor = nil
        checking = false
    }

    func shutdown(_ done: @escaping @MainActor () -> Void) {
        quitting = true
        afterRefresh = nil
        if canStop { phase = .stopping }
        pauseMonitor()
        session.shutdown(done)
    }
}
