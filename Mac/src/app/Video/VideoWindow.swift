import SwiftUI
import AVKit

struct VideoCommands: Commands {
    let video: VideoModel
    let files: FileModel
    let navigation: Navigation

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("Video", "Open Video…"), action: video.choose).keyboardShortcut("o")
                .disabled(video.saving)
            Button(L("Files", "Filter Files…"), action: files.chooseFiles)
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(navigation.setup || navigation.upgrade || navigation.performance || navigation.audioHelp)
            Menu(L("Video", "Open Recent")) {
                ForEach(video.recent, id: \.self) { file in
                    Button(file.lastPathComponent) { video.open(file) }
                }
                Divider()
                Button(L("Video", "Clear Menu"), action: video.clearRecent)
            }.disabled(video.recent.isEmpty || video.saving)
        }
        CommandGroup(replacing: .saveItem) {
            Button(L("Video", "Close")) {
                if navigation.setup, NSApp.keyWindow === navigation.window?.attachedSheet {
                    navigation.setupCloseRequests += 1
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }.keyboardShortcut("w")
            Divider()
            Button(L("Video", "Save Filtered Copy…"), action: video.save)
                .keyboardShortcut("s").disabled(!video.canSave)
        }
    }
}

final class VideoWindow: NSWindow {
    weak var model: VideoModel?
    private weak var tabbed: NSResponder?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { tabbed = nil }
        if event.type == .keyDown, event.keyCode == 48 {
            super.sendEvent(event)
            tabbed = firstResponder === self ? nil : firstResponder
            return
        }
        // A SwiftUI control's first responder can be an NSView, not an
        // NSControl. Let it receive Space and its own navigation keys.
        var view = firstResponder as? NSView
        while let current = view, !(current is AVPlayerView) { view = current.superview }
        let inPlayer = view is AVPlayerView
        if event.type == .keyDown, attachedSheet == nil, let model, model.loaded,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           !(firstResponder is NSTextView), !(firstResponder is NSTextField) {
            // Preserve the physical transport keys with the Arabic keyboard selected.
            let key: String
            switch event.keyCode {
            case 38: key = "j"
            case 40: key = "k"
            case 37: key = "l"
            case 3: key = "f"
            default: key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            }
            // AVKit gives one of its buttons the focus when the pointer is over
            // the video. Only a control reached with Tab keeps Space and arrows.
            let transport = (firstResponder === self || inPlayer) && firstResponder !== tabbed
            if transport || ["j", "k", "l", "f", "\u{1b}"].contains(key) {
                if handle(key, repeated: event.isARepeat) { return }
            }
        }
        super.sendEvent(event)
    }

    func handle(_ key: String, repeated: Bool = false) -> Bool {
        guard let model, let item = model.player.currentItem else { return false }
        let player = model.player
        switch key {
        case " ", "k":
            if repeated { return true }
            if player.rate != 0 { player.pause() }
            else {
                if player.currentTime() >= item.duration { player.seek(to: .zero) }
                player.play()
            }
        case "j", "l", "\u{f702}", "\u{f703}":
            let step: Double = key == "j" ? -10 : key == "l" ? 10 : key == "\u{f702}" ? -5 : 5
            let seconds = min(item.duration.seconds, max(0, player.currentTime().seconds + step))
            guard seconds.isFinite else { return false }
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        case "\u{f700}", "\u{f701}":
            // Change only the current player's gain. Never defeat the engine's mute
            // while it is waiting for the processing tap or flushing a seek.
            #if !SUKUT_PREVIEW
            if model.state == .filtering || model.state == .off {
                let delta: Float = key == "\u{f700}" ? 0.05 : -0.05
                player.volume = min(1, max(0, player.volume + delta))
            }
            #endif
        case "f":
            if !repeated { toggleFullScreen(nil) }
        case "\u{1b}" where styleMask.contains(.fullScreen):
            if !repeated { toggleFullScreen(nil) }
        default: return false
        }
        return true
    }
}

// For sound files, AVKit paints a gray band and a blurred icon behind its
// controls. Cover both. The controls stay white in a light window, so they
// keep a dark background there.
private final class PlayerCover: NSView {
    var color = NSColor.windowBackgroundColor { didSet { if color != oldValue { needsDisplay = true } } }
    override func draw(_ rect: NSRect) {
        color.setFill()
        bounds.fill() // The rect can reach past the view and hide the artwork.
    }
}

struct NativePlayer: NSViewRepresentable {
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    let player: AVPlayer
    let audioOnly: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = !audioOnly
        // PiP moves this player's picture. Its AVPlayerItem and audio tap stay in place.
        view.allowsPictureInPicturePlayback = !audioOnly
        view.showsSharingServiceButton = false
        view.updatesNowPlayingInfoCenter = false
        view.allowsVideoFrameAnalysis = false
        view.player = player
        view.setAccessibilityLabel(audioOnly ? L("Video", "Audio player") : L("Video", "Video player"))
        if audioOnly, let layer = view.contentOverlayView {
            let cover = PlayerCover(frame: layer.bounds)
            cover.autoresizingMask = [.width, .height]
            layer.addSubview(cover)
        }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        for case let cover as PlayerCover in view.contentOverlayView?.subviews ?? [] {
            cover.color = scheme == .dark ? preferences.background(dark: true).surface(dark: true, contrast: contrast) :
                NSColor(white: 0.26, alpha: 1)
        }
    }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
