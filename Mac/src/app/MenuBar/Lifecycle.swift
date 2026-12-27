import AppKit

extension AppDelegate {
    func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                      NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                      NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: event, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(sheetOpened(_:)),
                                               name: NSWindow.willBeginSheetNotification, object: nil)
    }

    // AppKit ignores Quit while a sheet is open. Sukut must always be able to
    // quit and give the original sound back, also during first-run setup.
    @objc private func sheetOpened(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        DispatchQueue.main.async {
            for sheet in window.sheets { sheet.preventsApplicationTerminationWhenModal = false }
        }
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.sessionDidResignActiveNotification:
            menu?.dismiss()
            sleepRecovery.cancel()
            audio.interruptSession()
        case NSWorkspace.willSleepNotification:
            menu?.dismiss()
            sleepRecovery.sleep()
        case NSWorkspace.didWakeNotification:
            sleepRecovery.wake()
        case NSWorkspace.screensDidSleepNotification:
            menu?.dismiss()
        default:
            // Locking only the screen does not interrupt playback. The session
            // health monitor continues checking capture and playback while locked.
            audio.refresh()
        }
    }
}

// Wake may arrive before the serial session queue acknowledges Stop. Whichever
// arrives last consumes the single restart request. Never retry a pending prompt.
@MainActor final class SleepRecovery {
    private let audio: AudioModel
    private var pending = false
    private var asleep = false

    init(audio: AudioModel) { self.audio = audio }

    func sleep() {
        guard !asleep else { return }
        asleep = true
        pending = audio.phase.running
        if audio.canStop { audio.stopThen { [weak self] in self?.resumeIfReady() } }
    }

    func cancel() { pending = false }

    func wake() {
        asleep = false
        audio.refresh()
        resumeIfReady()
    }

    private func resumeIfReady() {
        guard !asleep, pending, audio.phase != .stopping else { return }
        pending = false
        if audio.phase == .off { audio.start() }
    }
}

@MainActor enum LanguageRelaunch {
    // The pipe writer lives until process exit. The helper waits for EOF so two
    // sessions never overlap. LaunchServices can still list the old copy then,
    // and a plain open would only activate it, so ask for a new instance.
    private static let lifetime = Pipe()
    private static var scheduled = false

    static func begin(resume: Bool) throws {
        guard !scheduled else { return }
        var args = ["-startFiltering", resume ? "YES" : "NO"]
        #if SUKUT_PREVIEW
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "previewState") != nil || defaults.object(forKey: "previewMode") != nil {
            args = ["-previewState", resume ? "on" : "off", "-startFiltering", "NO"]
        }
        #endif
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "read -r ignored; exec /usr/bin/open -n -g \"$@\"",
                            "reopen", Bundle.main.bundlePath, "--args"] + args
        helper.standardInput = lifetime
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        scheduled = true
        NSApp.terminate(nil)
    }
}
