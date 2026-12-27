import SwiftUI
import AVKit
import UniformTypeIdentifiers

// Values come from ModeGains, including the engine's mute detent.
struct VideoMix {
    let mode: AudioMode
    let advanced: Bool
    let levels: SKLevels

    var title: String {
        guard mode == .customMix else { return mode.title }
        let background = L("Audio", "Background") + " " + levelText(Int(levels.background))
        guard advanced else { return mode.title + " · " + background }
        return [mode.title, L("Audio", "Voice") + " " + levelText(Int(levels.voice)),
                L("Audio", "Music") + " " + levelText(Int(levels.music)), background].joined(separator: " · ")
    }

    func sameLevels(as other: VideoMix?) -> Bool {
        levels.voice == other?.levels.voice && levels.music == other?.levels.music &&
            levels.background == other?.levels.background
    }

    @MainActor func apply(to video: SukutVideo) {
        video.setLevels(voice: levels.voice, music: levels.music, background: levels.background)
    }
}

@MainActor @Observable final class VideoModel: NSObject, NSWindowDelegate {
    private let video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path)
    @ObservationIgnored weak var audio: AudioModel?
    @ObservationIgnored private weak var preferences: Preferences?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var openedFile: VideoFileStamp?
    @ObservationIgnored private var window: VideoWindow?
    @ObservationIgnored private(set) var mix: VideoMix?
    @ObservationIgnored private var pendingExit: Exit?
    @ObservationIgnored private var confirmation: NSAlert?
    private(set) var copyMix = ""
    private(set) var url: URL?
    @ObservationIgnored private var announcedFiltering = false
    private(set) var state = SukutVideoState.empty {
        didSet {
            guard state != oldValue else { return }
            // A seek can change ready/waiting/filtering several times.
            switch state {
            case .filtering where !announcedFiltering:
                announcedFiltering = true
                announce(status)
            case .off, .silent, .failed:
                announcedFiltering = false
                announce(status)
            case .empty: announcedFiltering = false
            default: break
            }
        }
    }
    private(set) var opening = false
    private(set) var problem: String? {
        didSet { if let problem, problem != oldValue { announce(problem) } }
    }
    private(set) var audioOnly = false
    private(set) var progress: Double?
    private(set) var cancelling = false
    private(set) var saved: URL?
    private(set) var exportMessage: String?
    private(set) var recent = [URL]()
    private(set) var pendingFiles = [URL]()
    var player: AVPlayer { video.player }
    var saving: Bool { progress != nil }
    var loaded: Bool { !opening && state != .empty }
    var hasSound: Bool { loaded && state != .silent }
    var canSave: Bool { hasSound && state != .failed && !saving }
    var enabled: Bool { hasSound && state != .off && state != .failed }

    override init() {
        super.init()
        #if SUKUT_PREVIEW
        player.volume = 0
        player.isMuted = true
        #endif
        video.onState = { [weak self] state in self?.state = state }
    }

    func connect(_ audio: AudioModel, preferences: Preferences) {
        self.audio = audio
        self.preferences = preferences
        recent = NSDocumentController.shared.recentDocumentURLs
    }

    func clearRecent() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        recent = []
    }

    func setMix(_ next: VideoMix) {
        // Reapplying equal levels discards buffered playback.
        if !next.sameLevels(as: mix) { next.apply(to: video) }
        mix = next
    }

    var status: String {
        switch state {
        case .ready: L("Video", "Ready to filter.")
        case .waiting, .empty: L("Video", "Preparing the sound…")
        case .filtering: L("Video", "Filtering audio.")
        case .off: L("Video", "Off · Original sound")
        case .silent: L("Video", "This video has no sound.")
        case .failed: L("Video", "Sukut can't filter this sound, so it stays muted.")
        @unknown default: L("Video", "Sukut couldn’t process this file.")
        }
    }

    func filter(_ on: Bool) {
        guard hasSound, state != .failed else { return }
        video.isOn = on
        state = video.state
    }

    func show() {
        if window == nil, let audio, let preferences {
            let view = VideoPage(model: self)
                #if SUKUT_PREVIEW
                .previewTextSize()
                #endif
                .buttonStyle(KeyButtonStyle(.automatic))
                .environment(audio).environment(preferences)
                .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
                .environment(\.locale, Locale(identifier: isArabic ? "ar" : "en"))
            let panel = VideoWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 570),
                                    styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                    backing: .buffered, defer: false)
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
            panel.delegate = self
            panel.model = self
            panel.minSize = NSSize(width: 640, height: 480)
            panel.collectionBehavior = .fullScreenPrimary
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.title = L("Video", "Sukut Player")
            #if SUKUT_PREVIEW
            if UserDefaults.standard.string(forKey: "previewSize") == "640x480" {
                panel.setFrame(NSRect(origin: .zero, size: panel.minSize), display: false)
            } else if UserDefaults.standard.string(forKey: "previewSize") == "1080x760" {
                panel.setFrame(NSRect(x: 0, y: 0, width: 1080, height: 760), display: false)
            }
            #endif
            panel.center()
            window = panel
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func choose() {
        show()
        guard let window, window.attachedSheet == nil, !saving else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio] + ["webm", "mkv"].compactMap { UTType(filenameExtension: $0) }
        panel.message = L("Video", "Choose a video or sound file. It stays on this Mac.")
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK, let file = panel.url { self?.open(file) }
        }
    }

    // There is one player. Keep additional Finder and drop requests available
    // without interrupting a load, dismissing a save panel or starting a playlist.
    @discardableResult func openFiles(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard let first = files.first else { return false }
        if NSApp.isHidden { NSApp.unhide(nil) }
        for file in files where !pendingFiles.contains(file) { pendingFiles.append(file) }
        if opening || window?.attachedSheet != nil { show() }
        else { open(first) }
        return true
    }

    func open(_ file: URL) {
        guard file.isFileURL else { return }
        show()
        guard !saving else {
            requestExit(.open(file))
            return
        }
        pendingFiles.removeAll { $0 == file }
        if file == url, loaded, state != .failed { return }
        close()
        let current = revision
        url = file
        openedFile = VideoFileStamp(file)
        window?.title = file.lastPathComponent
        window?.representedURL = file
        if ["webm", "mkv"].contains(file.pathExtension.lowercased()) {
            problem = L("Video", "Sukut can’t open WebM or MKV files. Try an MP4 or MOV video.")
            return
        }
        opening = true
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        video.open(asset) { [weak self] error in
            guard let self, current == revision else { return }
            opening = false
            if let error { problem = reason(error); return }
            state = video.state
            audioOnly = video.saveExtension == "m4a"
            #if SUKUT_PREVIEW
            player.volume = 0
            player.isMuted = true
            #endif
            player.play()
            #if SUKUT_PREVIEW
            if Self.previewing { return }
            #endif
            NSDocumentController.shared.noteNewRecentDocumentURL(file)
            recent = NSDocumentController.shared.recentDocumentURLs
        }
    }

    func save() {
        guard let window, let url, let mix, canSave, window.attachedSheet == nil else { return }
        show()
        let current = revision
        let panel = NSSavePanel()
        panel.allowedContentTypes = [audioOnly ? .mpeg4Audio : .quickTimeMovie]
        panel.nameFieldStringValue = CopyPlace.name(for: url) + "." + video.saveExtension
        panel.directoryURL = url.deletingLastPathComponent()
        panel.message = L("Video", "Save a copy using %@. The original stays unchanged.", mix.title)
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard let self, current == revision, answer == .OK, let target = panel.url else { return }
            export(to: target, mix: mix)
        }
    }

    private func isOriginal(_ target: URL, _ url: URL) -> Bool {
        if url.resolvingSymlinksInPath().standardizedFileURL == target.resolvingSymlinksInPath().standardizedFileURL {
            return true
        }
        // Also protect hard links and the opened file if it has since moved.
        guard let destination = VideoFileStamp(target) else { return false }
        return destination.sameFile(as: openedFile) || destination.sameFile(as: VideoFileStamp(url))
    }

    func export(to target: URL, mix snapshot: VideoMix? = nil) {
        guard let url, let mix, canSave, target.isFileURL else { return }
        dismissResult()
        let previous = VideoFileStamp(target)
        guard !isOriginal(target, url) else {
            exportMessage = L("Video", "Choose another name. Sukut never replaces the original.")
            return
        }
        let selected = snapshot ?? mix
        // Publish only a completed file, even if Stop arrives during the engine's
        // final move. Keep staging on the target volume so rename is atomic.
        let folder: URL
        do { folder = try CopyPlace.stage(for: target) } catch {
            exportMessage = reason(error, saving: true)
            return
        }
        let staged = folder.appendingPathComponent("copy." + video.saveExtension)
        copyMix = selected.title
        progress = 0
        // SukutVideo copies levels synchronously in saveTo:. Restore the current
        // playback mix immediately if it changed while the panel was open.
        let changed = !selected.sameLevels(as: mix)
        if changed { selected.apply(to: video) }
        defer { if changed { mix.apply(to: video) } }
        video.save(to: staged, progress: { [weak self] part in
            guard let self, saving, !cancelling else { return }
            progress = part
        }) { [weak self] error in
            guard let self else { CopyPlace.discard(folder); return }
            if cancelling { exportMessage = L("Video", "Saving cancelled.") }
            else if let error { exportMessage = reason(error, saving: true) }
            else if isOriginal(target, url) {
                exportMessage = L("Video", "Choose another name. Sukut never replaces the original.")
            } else if VideoFileStamp(target) != previous {
                exportMessage = L("Video", "The destination changed while saving. Choose another name and try again.")
            } else if CopyPlace.publish(staged, to: target, replacing: previous != nil) {
                saved = target
            } else {
                exportMessage = L("Video", "Couldn’t save the copy. Check the available space or choose another folder.")
            }
            CopyPlace.discard(folder)
            progress = nil
            // A pending Close, Open or Quit must not swallow a save failure.
            if !cancelling && saved == nil { pendingExit = nil }
            cancelling = false
            finishExit()
        }
    }

    func cancelSave() {
        guard saving, !cancelling else { return }
        #if SUKUT_PREVIEW
        if UserDefaults.standard.string(forKey: "videoPreview") == "saving" {
            progress = nil
            finishExit()
            return
        }
        #endif
        cancelling = true
        video.cancelSave()
    }

    func dismissResult() { saved = nil; exportMessage = nil }

    private func reason(_ error: Error, saving: Bool = false) -> String {
        switch (error as? SukutVideoError)?.code {
        case .unreadable where !saving:
            return L("Video", "Sukut can't open this file. Try an MP4, MOV, M4A or MP3 file.")
        case .protected: return L("Video", "This file is copy-protected, so Sukut can't filter it.")
        case .engine: return L("Video", "The audio filter couldn’t start or stopped unexpectedly. Try opening the file again.")
        case .noSound: return L("Video", "This video has no sound.")
        case .sameFile: return L("Video", "Choose another name. Sukut never replaces the original.")
        case .cancelled: return saving ? L("Video", "Saving cancelled.") : L("Video", "Opening cancelled.")
        default: return saving ? L("Video", "Couldn’t save the copy. Check the available space or choose another folder.")
                               : L("Video", "Sukut couldn’t process this file.")
        }
    }

    enum Exit { case close, open(URL), quit }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard saving else { return true }
        requestExit(.close)
        return false
    }

    func requestExit(_ action: Exit) {
        guard saving, let window else { return }
        if case .quit = action { pendingExit = .quit }
        else if pendingExit == nil { pendingExit = action }
        guard confirmation == nil, !cancelling else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        show()
        let alert = NSAlert()
        confirmation = alert
        alert.messageText = L("Video", "Stop saving the filtered copy?")
        alert.informativeText = L("Video", "Stopping deletes the unfinished copy. The original stays unchanged.")
        alert.addButton(withTitle: L("Video", "Keep Saving")).keyEquivalent = "\r"
        alert.addButton(withTitle: L("Video", "Stop and Delete Unfinished Copy")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self, weak alert] response in
            guard let self, let alert, confirmation === alert else { return }
            confirmation = nil
            if response == .alertSecondButtonReturn { cancelSave() }
            else { pendingExit = nil }
        }
    }

    private func finishExit() {
        // The save can finish naturally while the sheet is still visible.
        if let sheet = confirmation?.window {
            confirmation = nil
            window?.endSheet(sheet, returnCode: .abort)
        }
        let action = pendingExit
        pendingExit = nil
        switch action {
        case .close: window?.close()
        case .open(let file): open(file)
        case .quit: NSApp.terminate(nil)
        case nil: break
        }
    }

    func windowWillClose(_ notification: Notification) {
        close()
        pendingFiles = []
        window = nil
    }

    func close() {
        guard !saving else { return }
        revision += 1
        window?.representedURL = nil
        window?.title = L("Video", "Sukut Player")
        url = nil
        openedFile = nil
        opening = false
        problem = nil
        dismissResult()
        video.close()
        video.isOn = true
        state = .empty
    }

    #if SUKUT_PREVIEW
    var testWindow: VideoWindow? { window }
    var testConfirmation: NSAlert? { confirmation }
    var didFilter: Bool { video.workPer20ms > 0 }

    static var previewing: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: "previewState") != nil || d.object(forKey: "videoPreview") != nil || d.object(forKey: "videoTest") != nil
    }

    func simulate(_ kind: String) {
        switch kind {
        case "waiting", "failed":
            player.pause()
            video.onState = nil
            state = kind == "waiting" ? .waiting : .failed
        case "off": filter(false)
        case "saving": copyMix = mix?.title ?? ""; progress = 0.43
        case "saved": saved = url
        default: break
        }
    }
    #endif
}
