#if SUKUT_PREVIEW
import AVFoundation
import AVKit
import AppKit

// Run by scripts/test-video.sh. Only phase names and pass/fail are printed, never URLs or samples.
@MainActor struct VideoFlowTest {
    private final class FocusButton: NSButton {
        weak var destination: NSButton?
        var keys = [UInt16]()

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 48 { window?.makeFirstResponder(destination) }
            else { keys.append(event.keyCode) }
        }
    }

    let model: VideoModel
    let audio: AudioModel
    let folder: URL

    struct Failure: Error { let line: Int }

    private func check(_ result: Bool, line: Int = #line) throws {
        if !result { throw Failure(line: line) }
    }

    private func wait(seconds: Double = 12, line: Int = #line, until ready: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready() {
            try check(Date() < deadline, line: line)
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    // A command-line harness can exercise the same muted player without
    // Launch Services, menus, windows or keyboard events.
    func run(headless: Bool = false) async {
        var failures = 0
        let defaults = UserDefaults.standard
        let previous = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["mode"]
        defer { defaults.set(previous, forKey: "mode") }
        let clips = [("portrait", "phone.mov"), ("surround", "surround.mp4"), ("multiple tracks", "two-sounds.mov"),
                     ("silent", "no-sound.mp4"), ("tones", "steady.mp4"), ("landscape", "landscape.mp4"),
                     ("MP3", "Interview.mp3"), ("M4A", "Interview.m4a"), ("WAV", "Interview.wav"),
                     ("broken", "broken.mov"), ("WebM", "test.webm"), ("MKV", "test.mkv")]
        for (kind, name) in clips {
            do {
                try await exercise(kind, file: folder.appendingPathComponent(name), headless: headless)
                print("PASS", kind)
            } catch let error as Failure {
                print("FAIL", kind, "at line", error.line)
                failures += 1
            } catch {
                print("FAIL", kind, "AVFoundation or fixture I/O")
                failures += 1
            }
            fflush(stdout)
            model.close()
        }
        if failures == 0 { print(headless ? "PASS headless video checks" : "PASS all video checks") }
        fflush(stdout)
    }

    private func exercise(_ kind: String, file: URL, headless: Bool) async throws {
        audio.select(.musicFilter)
        if kind == "portrait" && !headless {
            // Launch Services delivers the first document through the Dock/Finder path.
            try await wait { model.url?.standardizedFileURL == file.standardizedFileURL }
        } else {
            model.open(file)
        }
        try await wait { !model.opening }
        if ["broken", "WebM", "MKV"].contains(kind) {
            try check(model.problem != nil && !model.canSave && model.player.currentItem == nil)
            return
        }
        let player = model.player
        try check(model.loaded && player.volume == 0 && player.isMuted)
        try await wait { player.currentTime().seconds > 0.1 && player.timeControlStatus == .playing }
        let duration = player.currentItem?.duration.seconds ?? 0
        try check(duration.isFinite && duration > 2)
        let silent = kind == "silent"
        if !silent {
            try await wait { model.state == .filtering && model.didFilter }
            try check(!player.allowsExternalPlayback && player.currentItem?.audioMix?.inputParameters.first?.audioTapProcessor != nil)
        }
        if headless { player.pause() } else { try key("k", code: 40) }
        try check(player.rate == 0)
        if kind == "portrait" && !headless {
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            let fileMenu = menus.first { $0.item(withTitle: L("Video", "Open Video…")) != nil }
            fileMenu?.update()
            try check(fileMenu?.item(withTitle: L("Video", "Open Video…"))?.keyEquivalent == "o")
            try check(fileMenu?.item(withTitle: L("Video", "Open Recent"))?.submenu != nil)
            try check(fileMenu?.item(withTitle: L("Video", "Save Filtered Copy…"))?.keyEquivalent == "s")
            for (name, code, time) in [("l", 37, 10.0), ("\u{f702}", 123, 5.0), ("\u{f703}", 124, 10.0), ("j", 38, 0.0)] {
                try key(name, code: UInt16(code))
                try await wait { abs(player.currentTime().seconds - time) < 0.6 }
            }
            // With the pointer over the video, AVKit focuses one of its buttons.
            func playerView(_ view: NSView?) -> AVPlayerView? {
                view as? AVPlayerView ?? view?.subviews.lazy.compactMap { playerView($0) }.first
            }
            let button = FocusButton()
            let next = FocusButton()
            button.destination = next
            let window = model.testWindow
            let overlay = playerView(window?.contentView)?.contentOverlayView
            overlay?.addSubview(button)
            overlay?.addSubview(next)
            defer {
                button.removeFromSuperview()
                next.removeFromSuperview()
                window?.makeFirstResponder(nil)
            }
            try check(window?.makeFirstResponder(button) == true && window?.firstResponder === button)
            for (name, code, time) in [("l", 37, 10.0), ("\u{f702}", 123, 5.0), ("j", 38, 0.0)] {
                try key(name, code: UInt16(code))
                try await wait { abs(player.currentTime().seconds - time) < 0.6 }
            }
            try key("\t", code: 48)
            try check(window?.firstResponder === next)
            // Space and arrows belong to the control, the letters to the player.
            try key(" ", code: 49)
            try key("\u{f703}", code: 124)
            try check(next.keys == [49, 124] && player.rate == 0)
            try key("k", code: 40)
            try await wait { player.rate != 0 }
            try key("k", code: 40)
            try check(next.keys == [49, 124] && player.rate == 0)
            try check(window?.makeFirstResponder(button) == true)
            try key(" ", code: 49)
            try await wait { player.rate != 0 }
            player.pause()
        }
        let middle = CMTime(seconds: duration / 2, preferredTimescale: 600)
        let sought = await player.seek(to: middle, toleranceBefore: .zero, toleranceAfter: .zero)
        try check(sought && abs(player.currentTime().seconds - middle.seconds) < 0.1)
        if headless { player.play() } else { try key(" ", code: 49) }
        try await wait { player.rate != 0 }
        audio.select(.customMix)
        try check(audio.mode == .customMix)
        audio.select(.strict)
        try check(audio.mode == .strict)
        if silent {
            try check(model.state == .silent && !model.canSave)
            return
        }
        model.filter(false)
        try check(model.state == .off && !model.enabled)
        model.filter(true)
        try await wait { model.state == .filtering && player.currentTime().seconds > middle.seconds + 0.1 }
        try check(model.canSave && player.volume == 0 && player.isMuted)
        let audioOnly = ["MP3", "M4A", "WAV"].contains(kind)
        try check(model.audioOnly == audioOnly)
        let original = try Data(contentsOf: file)
        let output = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(audioOnly ? "m4a" : "mov")
        if kind == "portrait" {
            model.export(to: file)
            try check(!model.saving && model.exportMessage != nil)
            let link = folder.appendingPathComponent("linked.mov")
            try FileManager.default.linkItem(at: file, to: link)
            model.export(to: link)
            try check(!model.saving && model.exportMessage != nil)
            let alias = folder.appendingPathComponent("alias.mov")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
            model.export(to: alias)
            try check(!model.saving && model.exportMessage != nil)
            model.export(to: output)
            try check(model.saving)
            model.cancelSave()
            try await wait { !model.saving }
            try check(model.exportMessage == L("Video", "Saving cancelled.") && !FileManager.default.fileExists(atPath: output.path))
            // Another save can claim this name while Sukut is still encoding.
            let other = Data("newer copy".utf8)
            model.export(to: output)
            try check(model.saving)
            try other.write(to: output, options: .withoutOverwriting)
            if !headless { model.requestExit(.close) }
            try await wait(seconds: 60) { !model.saving }
            try check(try Data(contentsOf: output) == other)
            try check(model.loaded && model.exportMessage != nil && model.testConfirmation == nil)
            model.export(to: output)
            try check(model.saving)
            try original.write(to: output, options: .atomic)
            try await wait(seconds: 60) { !model.saving }
            try check(try Data(contentsOf: output) == original && model.exportMessage != nil)
        }
        let snapshot = model.mix
        if kind == "M4A" { audio.select(.musicFilter) } // While the save panel is open.
        model.export(to: output, mix: snapshot)
        if kind == "M4A" {
            try check(model.mix?.mode == .musicFilter)
            audio.select(.customMix) // Playback changes again while writing.
        }
        try check(model.saving && model.copyMix == AudioMode.strict.title)
        try await wait(seconds: 60) { !model.saving }
        if let message = model.exportMessage { print("NOTE", kind, message) }
        try check(model.saved == output && model.exportMessage == nil)
        let copy = AVURLAsset(url: output)
        let playable = try await copy.load(.isPlayable)
        let copiedDuration = try await copy.load(.duration)
        let tracks = try await copy.loadTracks(withMediaType: .audio)
        let picture = try await copy.loadTracks(withMediaType: .video)
        try check(playable && abs(copiedDuration.seconds - duration) < 0.25)
        try check(tracks.count == 1 && picture.count == (audioOnly ? 0 : 1))
        if let track = picture.first {
            let size = try await track.load(.naturalSize)
            try check(kind == "landscape" ? size.width > size.height : size.height > size.width)
        }
        if kind == "M4A" {
            let before = try energy(file)
            let after = try energy(output)
            // The voice starts at 1.5 s. Strict should attenuate the background
            // before speech starts and retain substantial sound during speech.
            try check(before.intro > 0 && after.intro < before.intro * 0.5)
            try check(before.speech > 0 && after.speech > before.speech * 0.2)
        }
        if kind == "portrait" && !headless {
            guard let window = model.testWindow else { throw Failure(line: #line) }
            // Close and Quit arriving together share one prompt. Keep cancels both.
            let existing = try Data(contentsOf: output)
            model.export(to: output)
            try check(!model.windowShouldClose(window))
            guard let sheet = model.testConfirmation else { throw Failure(line: #line) }
            model.requestExit(.quit)
            try check(model.testConfirmation === sheet && sheet.buttons.count == 2)
            window.endSheet(sheet.window, returnCode: .alertFirstButtonReturn)
            try await wait { model.testConfirmation == nil }
            try check(model.saving && !model.cancelling)
            model.cancelSave()
            try await wait { !model.saving }
            try check(try Data(contentsOf: output) == existing)
            model.export(to: output)
            try check(!model.windowShouldClose(window))
            guard let stop = model.testConfirmation else { throw Failure(line: #line) }
            window.endSheet(stop.window, returnCode: .alertSecondButtonReturn)
            try await wait { !model.saving && model.testWindow == nil }
            try check(try Data(contentsOf: output) == existing)
            try check(try !FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".sukut-") })
        }
        let unchanged = try Data(contentsOf: file)
        try check(original == unchanged)
    }

    private func key(_ text: String, code: UInt16) throws {
        guard let window = model.testWindow,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        else { throw Failure(line: #line) }
        window.sendEvent(event)
    }

    private func energy(_ file: URL) throws -> (intro: Double, speech: Double) {
        let input = try AVAudioFile(forReading: file)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096),
              let channel = buffer.floatChannelData?[0] else { throw Failure(line: #line) }
        var intro = 0.0, speech = 0.0
        let rate = input.processingFormat.sampleRate
        while input.framePosition < input.length {
            let start = Double(input.framePosition) / rate
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            let energy = (0..<Int(buffer.frameLength)).reduce(0.0) { $0 + Double(channel[$1] * channel[$1]) }
            if start < 1.2 { intro += energy }
            if start > 1.5 { speech += energy }
        }
        return (intro, speech)
    }
}
#endif
