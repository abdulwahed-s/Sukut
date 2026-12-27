#if SUKUT_PREVIEW
import AVFoundation
import AppKit

// -filesTest <clips> -filesOut <empty folder> [-filesSmall <folder on a nearly full disk>]
// Saves real copies with the bundled engine. Only names of checks are printed, never places or samples.
@MainActor struct FilesFlowTest {
    let model: FileModel
    let audio: AudioModel
    let navigation: Navigation
    let clips: URL, out: URL
    var small: URL?

    struct Failure: Error { let line: Int }

    static func start(_ model: FileModel, _ audio: AudioModel, _ navigation: Navigation) -> Bool {
        let d = UserDefaults.standard
        guard let clips = d.string(forKey: "filesTest"), let out = d.string(forKey: "filesOut") else { return false }
        Task {
            await FilesFlowTest(model: model, audio: audio, navigation: navigation, clips: URL(fileURLWithPath: clips),
                                out: URL(fileURLWithPath: out), small: d.string(forKey: "filesSmall").map { URL(fileURLWithPath: $0) }).run()
            NSApp.terminate(nil)
        }
        return true
    }

    private func check(_ result: Bool, line: Int = #line) throws { if !result { throw Failure(line: line) } }

    private func wait(seconds: Double = 40, line: Int = #line, until ready: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready() {
            try check(Date() < deadline, line: line)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func clip(_ name: String) -> URL { clips.appendingPathComponent(name) }
    private func made(_ name: String) -> URL { out.appendingPathComponent(name) }
    private func item(_ name: String) throws -> FileItem {
        guard let item = model.items.first(where: { $0.name == name }) else { throw Failure(line: #line) }
        return item
    }
    private func leftovers() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []).filter { $0.hasPrefix(".sukut-") }
    }
    private func facts(_ url: URL?) async throws -> (length: Double, picture: Bool, sounds: Int) {
        guard let url else { throw Failure(line: #line) }
        let (length, tracks) = try await AVURLAsset(url: url).load(.duration, .tracks)
        return (length.seconds, tracks.contains { $0.mediaType == .video }, tracks.filter { $0.mediaType == .audio }.count)
    }

    func run() async {
        let before = UserDefaults.standard.data(forKey: "files")
        defer { UserDefaults.standard.set(before, forKey: "files") }
        // The page may have read the list of an earlier preview by now.
        model.clear()
        model.folder = nil
        UserDefaults.standard.removeObject(forKey: "files")
        var failures = 0
        for (name, step) in [("adding and reading", adding), ("choices", choices), ("playing a part", playing), ("saving a list", saving),
                             ("names that exist", names), ("cutting the picture", cutting), ("cancelling", cancelling), ("originals are safe", originals),
                             ("folders that refuse", refusing), ("the list is kept", keeping), ("quitting while saving", quitting),
                             ("changes meanwhile", changing), ("files that come back", returning), ("parts without sound or picture", empty),
                             ("an engine that is missing", broken), ("leftovers of a crash", crashed),
                             ("one file alone", alone), ("a folder with 400 files", many)] as [(String, () async throws -> Void)] {
            do { try await step(); print("PASS", name) } catch {
                print("FAIL", name, (error as? Failure).map { "at line \($0.line)" } ?? "with a system error")
                failures += 1
                // Reasons only, no names.
                print("     states:", model.items.map { "\($0.state)" + ($0.problem.isEmpty ? "" : " (" + $0.problem + ")") }.joined(separator: ", "))
                let free = (try? FileManager.default.attributesOfFileSystem(forPath: out.path)[.systemFreeSize]) as? Int64 ?? 0
                print("     free space:", free >> 20, "MB")
            }
            fflush(stdout)
        }
        print(failures == 0 ? "PASS all file checks" : "\(failures) failed")
        fflush(stdout)
    }

    private func adding() async throws {
        audio.select(.strict)
        try check(!model.add([]))
        try check(model.add([clip("phone.mov"), clip("surround.mp4"), clip("phone.mov")]))
        try check(model.items.count == 2 && model.current === model.items[0])
        let begun = Date()
        try await wait { model.ready }
        print("NOTE ready to play after", String(format: "%.2f s", Date().timeIntervalSince(begun)))
        try check(model.items.allSatisfy { $0.choice.mode == .strict && !$0.choice.louder && $0.choice.boost == 6 })
        try check(model.add([clip("steady.mp4"), clip("no-sound.mp4"), clip("make-clips.sh")]))
        try await wait { model.ready && model.items.allSatisfy { $0.known || $0.unreadable } }
        try check(item("no-sound.mp4").problem == FileProblem.noSound.text && item("make-clips.sh").problem == FileProblem.unreadable.text)
        try check(abs(item("phone.mov").length - 20) < 0.1 && item("phone.mov").hasPicture && abs(item("steady.mp4").length - 30) < 0.1)
        try await wait { model.items.filter { !$0.unreadable }.allSatisfy { $0.picture != nil } }
        model.select(try item("no-sound.mp4"))
        try check(model.current?.name == "phone.mov")
        model.remove(try item("no-sound.mp4"))
        model.remove(try item("make-clips.sh"))
        try check(model.items.count == 3 && model.open.count == 3)
    }

    private func choices() async throws {
        model.choose { $0.louder = true; $0.boost = 9 }
        try check(item("phone.mov").choice.amplification == 9 && item("surround.mp4").choice.amplification == 0)
        model.useForAll()
        try check(model.items.allSatisfy { $0.choice.amplification == 9 && $0.choice.mode == .strict })
        model.trim(start: 19.8, end: 20)
        try check(abs(model.current!.start - 19) < 0.1 && model.current!.end - model.current!.start > 0.99)
        model.trim(start: 2, end: 6)
        try check(model.current!.start == 2 && model.current!.end == 6 && !model.current!.whole)
        audio.select(.musicFilter)
        try check(item("phone.mov").choice.mode == .strict)
    }

    private func playing() async throws {
        try await wait { abs(model.player.currentTime().seconds - 2) < 0.05 }
        model.play()
        try await wait { model.playing && model.soundState == .filtering && model.position > 2.4 }
        model.hear(original: true)
        try check(model.original && model.soundState == .off)
        let place = model.position
        try await Task.sleep(for: .milliseconds(500))
        try check(model.position > place && model.position < place + 1.5)
        model.hear(original: false)
        model.seek(5)
        try await wait(seconds: 8) { !model.playing }
        try check(abs(model.player.currentTime().seconds - 6) < 0.1 && model.position <= 6)
        model.play()
        try await wait { model.playing && model.position > 2 && model.position < 4 }
        model.pause()
        try await wait { !model.playing }
        for place in stride(from: 2.0, through: 5.0, by: 0.05) { model.seek(place) }
        try await wait { abs(model.player.currentTime().seconds - 5) < 0.03 }
    }

    private func saving() async throws {
        let film = try item("phone.mov"), sound = try item("surround.mp4"), mixed = try item("steady.mp4")
        model.select(sound)
        try await wait { model.ready }
        model.choose { $0.audioOnly = true }
        model.select(mixed)
        try await wait { model.ready }
        model.choose { $0.mode = .customMix; $0.background = -12; $0.louder = false }
        model.line(up: model.open, in: .folder(out))
        try check(model.saving && film.state == .saving && sound.state == .waiting && mixed.state == .waiting)
        try check(model.lined == 3 && model.through == 0)
        // Everything stays usable meanwhile, but a file in line keeps its choices.
        model.choose { $0.background = 5 }
        model.trim(start: 3, end: 9)
        try check(mixed.choice.background == -12 && mixed.whole)
        model.select(film)
        try await wait { model.ready }
        model.play()
        try await wait { model.playing && model.position > 2.3 }
        try await wait(seconds: 90) { !model.saving }
        model.pause()
        try check([film, sound, mixed].allSatisfy { $0.state == .saved && $0.progress > 0.5 } && leftovers().isEmpty)
        let ending = " – " + L("Core", "Sukut")
        try check([film, sound, mixed].map { $0.saved!.lastPathComponent } == ["phone\(ending).mov", "surround\(ending).m4a", "steady\(ending).mov"])
        var found = try await facts(film.saved)
        try check(abs(found.length - 4) < 0.1 && found.picture && found.sounds == 1)
        found = try await facts(sound.saved)
        try check(abs(found.length - 20) < 0.1 && !found.picture && found.sounds == 1)
        found = try await facts(mixed.saved)
        try check(abs(found.length - 30) < 0.1 && found.picture && found.sounds == 1)
        try check(model.open.isEmpty && model.through == 3 && model.share == 1)
    }

    private func names() async throws {
        let film = try item("phone.mov"), first = film.saved!
        model.trim(start: 2, end: 4)
        try check(film.state == .ready && FileManager.default.fileExists(atPath: first.path))
        let before = VideoFileStamp(first)
        model.line(up: [film], in: .folder(out))
        try await wait { !model.saving }
        try check(film.state == .saved && film.saved != first && film.saved!.lastPathComponent.contains("(2)") && VideoFileStamp(first) == before)
        let part = try await facts(film.saved)
        try check(abs(part.length - 2) < 0.1)
    }

    private func cutting() async throws {
        // The clips have a complete picture every two seconds.
        let film = try item("phone.mov")
        model.select(film)
        try await wait { model.ready }
        for (start, picture) in [(3.0, 2.0), (4.0, 4.0), (5.97, 4.0), (1.0, 0.0)] {
            model.trim(start: start, end: 8)
            try await wait { abs(film.start - picture) < 0.001 && abs(model.player.currentTime().seconds - picture) < 0.05 }
            model.line(up: [film], in: .folder(out))
            try await wait { !model.saving }
            try await unseen(film.saved, length: 8 - picture)
        }
        // Without waiting for the page, and with sound only, where any place will do.
        model.trim(start: 3, end: 8)
        model.line(up: [film], in: .folder(out))
        try await wait { !model.saving }
        try check(abs(film.start - 2) < 0.001)
        try await unseen(film.saved, length: 6)
        model.choose { $0.audioOnly = true }
        model.trim(start: 3, end: 8)
        try await Task.sleep(for: .milliseconds(500))
        try check(film.start == 3)
        model.line(up: [film], in: .folder(out))
        try await wait { !model.saving }
        let sound = try await facts(film.saved)
        try check(abs(sound.length - 5) < 0.1 && !sound.picture)
        model.choose { $0.audioOnly = false }
        try await wait { abs(film.start - 2) < 0.001 }
        // Other speeds, where times are no whole steps, and a beginning that the original hides.
        // Where that beginning is kept, the picture is encoded again, so nothing hidden comes along.
        for (name, start, place) in [("rate.mov", 3.0, 2.002), ("rate.mov", 7.0, 6.006), ("hidden-start.mov", 2.5, 1.0),
                                     ("hidden-start.mov", 0.0, 0.0), ("hidden-start.mov", 0.5, 0.0)] {
            guard FileManager.default.fileExists(atPath: clip(name).path) else { print("SKIP needs ffmpeg"); break }
            model.add([clip(name)])
            let odd = try item(name)
            model.select(odd)
            try await wait { model.ready && odd.known }
            model.choose { $0.audioOnly = false }
            model.trim(start: start, end: 9)
            try await wait { abs(odd.start - place) < 0.001 }
            model.keep()
            try await Task.sleep(for: .milliseconds(400))
            try check(abs(odd.start - place) < 0.001)
            model.line(up: [odd], in: .folder(out))
            try await wait { !model.saving }
            try check(abs(odd.start - place) < 0.001)
            try await unseen(odd.saved, length: 9 - place)
            model.remove(odd)
        }
        model.select(film)
        try await wait { model.ready }
        // Steps with the keyboard always get further, and the very end can be left and reached.
        model.stepStart(forward: true)
        try await wait { abs(film.start - 4) < 0.001 }
        model.stepStart(forward: false)
        try await wait { abs(film.start - 2) < 0.001 }
        model.stepStart(forward: false)
        try await wait { film.start == 0 }
        try check(fileTime(10.8, exact: true) == "0:10.8" && fileTime(10, exact: true) == "0:10" && fileTime(3661.04, exact: true) == "1:01:01")
    }

    // Nothing from before the chosen start may stay in the file.
    private func unseen(_ url: URL?, length: Double, line: Int = #line) async throws {
        guard let url, let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else { throw Failure(line: line) }
        let segments = try await track.load(.segments).filter { !$0.isEmpty }
        try check(segments.count == 1 && segments[0].timeMapping.source.start.seconds < 0.1, line: line)
        try check(abs(segments[0].timeMapping.target.duration.seconds - length) < 0.05, line: line)
        var pictures = 0
        if let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() {
            repeat { pictures += 1 } while cursor.stepInDecodeOrder(byCount: 1) == 1
        }
        try check(abs(pictures - Int((length * 30).rounded())) <= 4, line: line)
    }

    private func cancelling() async throws {
        for item in model.items { item.reopen() }
        let count = try FileManager.default.contentsOfDirectory(atPath: out.path).count
        let long = try item("steady.mp4"), film = try item("phone.mov"), sound = try item("surround.mp4")
        model.line(up: [long, sound], in: .folder(out))
        // List order decides, so the surround clip is first.
        try await wait { sound.state == .saving && sound.progress > 0 }
        model.cancel(long)
        try check(long.state == .ready && model.lined == 1)
        model.line(up: [film], in: .folder(out))
        model.cancel(sound)
        try await wait { sound.state == .ready && film.state == .saving }
        try check(model.lined == 1 && model.through == 0)
        model.cancelAll()
        try await wait { !model.saving }
        try check(film.state == .ready && film.problem.isEmpty && leftovers().isEmpty)
        try check(FileManager.default.contentsOfDirectory(atPath: out.path).count == count)
        // Taking a file out of the list stops its copy too.
        model.line(up: [long], in: .folder(out))
        try await wait { long.progress > 0 }
        model.remove(long)
        try await wait { !model.saving }
        try check(model.items.count == 2 && leftovers().isEmpty)
        try check(FileManager.default.contentsOfDirectory(atPath: out.path).count == count)
    }

    private func originals() async throws {
        let copy = made("own.mov"), link = made("link.mov"), symbolic = made("symbolic.mov")
        try FileManager.default.copyItem(at: clip("phone.mov"), to: copy)
        try FileManager.default.linkItem(at: copy, to: link)
        try FileManager.default.createSymbolicLink(at: symbolic, withDestinationURL: copy)
        let before = VideoFileStamp(copy)
        try check(model.add([copy]))
        let own = try item("own.mov")
        try check(model.add([link]) && model.items.count == 3)
        for target in [copy, link, symbolic] {
            own.reopen()
            model.line(up: [own], in: .file(target, VideoFileStamp(target)))
            try await wait { !model.saving }
            try check(own.state == .failed && own.problem == FileProblem.original.text && !own.unreadable)
        }
        try check(VideoFileStamp(copy) == before && leftovers().isEmpty)
        // A file that appears after the name was chosen stays.
        own.reopen()
        let late = made("late.mov")
        try Data("late".utf8).write(to: late)
        model.line(up: [own], in: .file(late, nil))
        try await wait { !model.saving }
        try check(own.state == .failed && own.problem == FileProblem.changed.text)
        try check(String(contentsOf: late, encoding: .utf8) == "late")
        // Saving beside it is fine, and a chosen name replaces only what was agreed to.
        own.reopen()
        let target = made("chosen.mov")
        try Data("old".utf8).write(to: target)
        model.line(up: [own], in: .file(target, VideoFileStamp(target)))
        try await wait { !model.saving }
        try check(own.state == .saved && own.saved == target)
        let replaced = try await facts(target)
        try check(replaced.picture)
        own.reopen()
        model.line(up: [own], in: .file(target, VideoFileStamp(target)))
        try await wait { own.progress > 0 }
        try FileManager.default.removeItem(at: target)
        try Data("another program".utf8).write(to: target)
        try await wait { !model.saving }
        try check(own.state == .failed && own.problem == FileProblem.changed.text)
        try check(String(contentsOf: target, encoding: .utf8) == "another program" && leftovers().isEmpty)
        model.remove(own)
    }

    private func refusing() async throws {
        let film = try item("phone.mov")
        let locked = made("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        model.line(up: [film], in: .folder(locked))
        try await wait { !model.saving }
        try check(film.state == .failed && film.problem == FileProblem.saveFailed.text && !film.unreadable && film.open)
        model.line(up: [film], in: .folder(made("missing")))
        try await wait { !model.saving }
        try check(film.state == .failed && film.problem == FileProblem.saveFailed.text)
        guard let small else { print("SKIP a full disk"); return }
        model.trim(start: 0, end: 20)
        model.line(up: [film], in: .folder(small))
        try await wait { !model.saving }
        try check(film.state == .failed && film.problem == FileProblem.noSpace.text)
        try check(FileManager.default.contentsOfDirectory(atPath: small.path).allSatisfy { !$0.hasPrefix(".sukut-") && !$0.contains("phone") })
    }

    private func keeping() async throws {
        let film = try item("phone.mov"), sound = try item("surround.mp4")
        model.select(film)
        try await wait { model.ready }
        model.trim(start: 4, end: 7)
        model.choose { $0.louder = true; $0.boost = 14; $0.mode = .musicFilter }
        model.line(up: [film], in: .folder(out))
        try await wait { !model.saving }
        try check(film.state == .saved)
        model.keep()
        let next = FileModel()
        next.connect(audio, navigation: navigation)
        next.appear()
        try await wait { next.ready && next.items.allSatisfy(\.known) }
        try check(next.items.map(\.url.path) == model.items.map(\.url.path) && next.current?.name == "phone.mov")
        let kept = next.items[model.items.firstIndex { $0 === film }!]
        try check(kept.choice == film.choice && kept.start == 4 && kept.end == 7 && kept.state == .saved && kept.saved == film.saved)
        try check(next.items.contains { $0.choice == sound.choice && $0.whole })
        next.close()
        // A copy that is asked for before the file was read again keeps its part.
        film.reopen()
        model.keep()
        let early = FileModel()
        early.connect(audio, navigation: navigation)
        early.appear()
        let again = early.items[model.items.firstIndex { $0 === film }!]
        try check(!again.known && again.open)
        early.line(up: [again], in: .folder(out))
        try await wait { !early.saving }
        let part = try await facts(again.saved)
        try check(again.state == .saved && abs(part.length - 3) < 0.1)
        early.close()
        model.keep()
    }

    private func quitting() async throws {
        let film = try item("phone.mov")
        film.reopen()
        model.trim(start: 0, end: 20)
        var left = 0
        model.requestExit { left += 1 }
        try check(left == 1)
        for stop in [false, true] {
            model.line(up: [film], in: .folder(out))
            try await wait { film.progress > 0 }
            model.requestExit { left += 1 }
            try await wait { navigation.window?.attachedSheet != nil }
            try check(left == 1 && model.saving)
            guard let sheet = navigation.window?.attachedSheet else { throw Failure(line: #line) }
            navigation.window?.endSheet(sheet, returnCode: stop ? .alertSecondButtonReturn : .alertFirstButtonReturn)
            if stop {
                try await wait { left == 2 }
                try check(!model.saving && film.state == .ready && leftovers().isEmpty)
            } else {
                try await wait { !model.saving }
                try check(left == 1 && film.state == .saved)
                film.reopen()
            }
        }
    }

    private func changing() async throws {
        // A recording that is replaced while it waits is never filtered unseen.
        let place = made("swap.mov")
        try FileManager.default.copyItem(at: clip("phone.mov"), to: place)
        model.add([place])
        let swap = try item("swap.mov")
        model.select(swap)
        try await wait { model.ready && swap.known }
        model.trim(start: 4, end: 8)
        let first = model.items.first { $0 !== swap && $0.open }!
        model.line(up: [first], in: .folder(out))
        model.line(up: [swap], in: .folder(out))
        try check(first.busy && swap.state == .waiting)
        try FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: clip("steady.mp4"), to: place)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: place.path)
        try await wait { !model.saving }
        try check(first.state == .saved && swap.state == .failed && swap.problem == FileProblem.replaced.text && swap.saved == nil)
        try await wait { model.ready && swap.known }
        try check(model.current === swap && abs(swap.length - 30) < 0.1 && swap.whole)
        model.line(up: [swap], in: .folder(out))
        try await wait { !model.saving }
        try check(swap.state == .saved)
        // A copy that was deleted or changed isn't called ready any more. Tags don't matter.
        let copy = swap.saved!
        try check(setxattr(copy.path, "io.github.altarafiya.test", "x", 1, 0, 0) == 0)
        model.refresh()
        try check(swap.state == .saved && swap.copyIsThere)
        try Data("other".utf8).write(to: copy)
        model.refresh()
        try check(swap.state == .ready)
        try FileManager.default.removeItem(at: first.saved!)
        model.refresh()
        try check(first.state == .ready)
        // Moved away, and back again.
        model.select(first)
        try FileManager.default.moveItem(at: place, to: made("elsewhere.mov"))
        model.select(swap)
        try check(swap.unreadable && swap.problem == FileProblem.gone.text && model.current !== swap)
        try FileManager.default.moveItem(at: made("elsewhere.mov"), to: place)
        model.refresh()
        try check(!swap.unreadable && swap.open)
        model.remove(swap)
        // A disk that isn't connected keeps its files and their settings in the list.
        model.keep()
        let before = UserDefaults.standard.data(forKey: "files")!
        let far = "/Volumes/\(UUID().uuidString)/film.mov"
        var kept = try JSONSerialization.jsonObject(with: before) as! [String: Any]
        var entries = kept["files"] as! [[String: Any]]
        var entry = entries[0]
        entry["path"] = far
        (entry["start"], entry["end"]) = (3, 9)
        entries.insert(entry, at: 0)
        kept["files"] = entries
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: kept), forKey: "files")
        for _ in 0..<2 {
            let next = FileModel()
            next.connect(audio, navigation: navigation)
            next.appear()
            try check(next.items.count == entries.count && next.items[0].unreadable && next.items[0].problem == FileProblem.gone.text)
            try await wait { next.ready }
            try check(next.current !== next.items[0])
            next.close()
            let again = try JSONSerialization.jsonObject(with: UserDefaults.standard.data(forKey: "files")!) as! [String: Any]
            let same = (again["files"] as! [[String: Any]])[0]
            try check(same["path"] as? String == far && same["start"] as? Double == 3 && same["end"] as? Double == 9)
        }
        model.keep()
    }

    private func returning() async throws {
        let files = FileManager.default
        func put(_ source: String, _ place: URL, bytes: Int? = nil) throws {
            try? files.removeItem(at: place)
            if let bytes { try Data(contentsOf: clip(source)).prefix(bytes).write(to: place) }
            else { try files.copyItem(at: clip(source), to: place) }
        }
        let busy = try item("phone.mov")
        // Replaced before it was ever read, with the same size and date.
        let place = made("early.mov"), date = Date(timeIntervalSince1970: 1_700_000_000)
        try put("steady.mp4", place)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: place.path)
        busy.reopen()
        model.line(up: [busy], in: .folder(out))
        model.add([place])
        let early = try item("early.mov")
        model.line(up: [early], in: .folder(out))
        try check(early.state == .waiting && !early.known)
        try files.removeItem(at: place)
        var data = try Data(contentsOf: clip("steady.mp4"))
        data[data.count / 2] ^= 1
        try data.write(to: place)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: place.path)
        try await wait { !model.saving }
        try check(early.state == .failed && early.problem == FileProblem.replaced.text && early.saved == nil)
        // A file that another program is still writing keeps its settings and works once it is complete.
        model.select(early)
        try await wait { model.ready && early.known }
        model.choose { $0.mode = .strict; $0.louder = true; $0.boost = 11 }
        try put("phone.mov", place, bytes: 60_000)
        model.line(up: [early], in: .folder(out))
        try await wait { !model.saving && early.unreadable }
        try check(model.items.contains { $0 === early } && early.choice.boost == 11)
        model.keep()
        try check(String(data: UserDefaults.standard.data(forKey: "files")!, encoding: .utf8)!.contains("early.mov"))
        try put("phone.mov", place)
        model.refresh()
        try await wait { early.known }
        try check(!early.unreadable && early.open && early.choice.boost == 11 && abs(early.length - 20) < 0.1)
        // Cancelled after it could not be found while it was waiting.
        model.remove(early)
        try files.moveItem(at: place, to: made("aside.mov"))
        busy.reopen()
        model.line(up: [busy], in: .folder(out))
        model.add([place])
        let late = try item("early.mov")
        model.line(up: [late], in: .folder(out))
        try await wait { late.looked }
        try files.moveItem(at: made("aside.mov"), to: place)
        model.cancel(late)
        try await wait { late.known || late.unreadable }
        model.refresh()
        try await wait { late.known && late.open }
        try await wait { !model.saving }
        model.remove(late)
        // Without the engine nothing is lost from the list.
        busy.reopen()
        model.keep()
        let before = UserDefaults.standard.data(forKey: "files")!
        let next = FileModel(engine: "/nowhere")
        next.connect(audio, navigation: navigation)
        next.appear()
        try await wait { next.items.contains { $0.problem == FileProblem.engine.text } }
        try check(next.current == nil && next.items.count == model.items.count && next.open.count == model.open.count)
        next.close()
        let after = UserDefaults.standard.data(forKey: "files")!
        func names(_ data: Data) throws -> [String] {
            ((try JSONSerialization.jsonObject(with: data) as! [String: Any])["files"] as! [[String: Any]]).map { $0["path"] as! String }
        }
        try check(names(before) == names(after))
        // The finished copy of a file on a disconnected disk isn't forgotten.
        model.line(up: [busy], in: .folder(out))
        try await wait { !model.saving }
        try check(busy.state == .saved)
        model.keep()
        var kept = try JSONSerialization.jsonObject(with: UserDefaults.standard.data(forKey: "files")!) as! [String: Any]
        var entries = kept["files"] as! [[String: Any]]
        let index = entries.firstIndex { ($0["path"] as! String).hasSuffix("phone.mov") }!
        entries[index]["path"] = "/Volumes/\(UUID().uuidString)/phone.mov"
        kept["files"] = entries
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: kept), forKey: "files")
        let away = FileModel()
        away.connect(audio, navigation: navigation)
        away.appear()
        try check(away.items[index].unreadable)
        away.close()
        entries = (try JSONSerialization.jsonObject(with: UserDefaults.standard.data(forKey: "files")!) as! [String: Any])["files"] as! [[String: Any]]
        try check(entries[index]["saved"] as? String == busy.saved!.path)
        model.keep()
    }

    private func empty() async throws {
        guard FileManager.default.fileExists(atPath: clip("short-sound.mov").path) else { print("SKIP needs ffmpeg"); return }
        model.add([clip("short-sound.mov"), clip("short-picture.mov"), clip("second-picture.mov"), clip("late-sound.mov")])
        func save(_ name: String, _ start: Double, _ end: Double, soundOnly: Bool) async throws -> FileItem {
            let film = try item(name)
            model.select(film)
            try await wait { model.ready && film.known }
            model.choose { $0.audioOnly = soundOnly }
            model.trim(start: start, end: end)
            model.line(up: [film], in: .folder(out))
            try await wait { !model.saving }
            return film
        }
        // The sound ends after two seconds.
        var film = try await save("short-sound.mov", 6, 10, soundOnly: true)
        try check(film.state == .failed && film.problem == FileProblem.silentPart.text)
        film = try await save("short-sound.mov", 0, 6, soundOnly: true)
        var found = try await facts(film.saved)
        try check(film.state == .saved && abs(found.length - 6) < 0.1)
        // The picture ends after two seconds.
        film = try await save("short-picture.mov", 6, 10, soundOnly: false)
        try check(film.state == .failed && film.problem == FileProblem.noPicture.text)
        film = try await save("short-picture.mov", 6, 10, soundOnly: true)
        try check(film.state == .saved)
        // The first picture is short and switched off. Players show the second.
        film = try await save("second-picture.mov", 6, 10, soundOnly: false)
        found = try await facts(film.saved)
        try check(film.state == .saved && found.picture && abs(found.length - 4) < 0.1)
        // The sound that plays begins after twelve seconds. Another one is switched off.
        film = try await save("late-sound.mov", 4, 9, soundOnly: true)
        try check(film.state == .failed && film.problem == FileProblem.silentPart.text)
        film = try await save("late-sound.mov", 10, 16, soundOnly: true)
        try check(film.state == .saved)
        for name in ["short-sound.mov", "short-picture.mov", "second-picture.mov", "late-sound.mov"] { model.remove(try item(name)) }
    }

    private func broken() async throws {
        let film = try item("phone.mov")
        // Without the engine there is an answer, and Stop still works.
        for stop in [false, true] {
            let job = FileJob(film, engine: "/nowhere")
            let begun = Date()
            if stop { Task { job.stop() } }
            do {
                _ = try await job.run(to: .folder(out))
                throw Failure(line: #line)
            } catch let problem as FileProblem {
                try check((stop ? [.engine, .cancelled] : [.engine]).contains(problem) && Date().timeIntervalSince(begun) < 3)
            }
        }
        // Opening the next file from inside the answer isn't cancelled by the first.
        let video = SukutVideo(engineFolder: "/nowhere")
        var answers = [Int]()
        video.open(AVURLAsset(url: film.url)) { error in
            answers.append((error as NSError?)?.code ?? 0)
            video.open(AVURLAsset(url: film.url)) { answers.append(($0 as NSError?)?.code ?? 0) }
        }
        try await wait(seconds: 5) { answers.count == 2 }
        let engine = SukutVideoError.engine.rawValue
        try check(answers.allSatisfy { $0 == Int(engine) })
    }

    private func crashed() async throws {
        func left(_ names: [String]) throws -> URL {
            let folder = made(".sukut-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for name in names { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
            return folder
        }
        let ours = try left(["copy.mov"]), others = try left(["copy.m4a", "copy.notes", "holiday.mov"]), plain = made("plain")
        // Another folder that has the name of ours by now.
        let taken = try left(["copy.mov"])
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: false)
        try Data("x".utf8).write(to: plain.appendingPathComponent("copy.mov"))
        let link = made(".sukut-" + UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: plain)
        var noted = [String: String]()
        for folder in [ours, others, plain, link] { noted[folder.path] = String(VideoFileStamp(folder)!.inode) }
        noted[taken.path] = String(VideoFileStamp(ours)!.inode)
        UserDefaults.standard.set(noted, forKey: "unfinishedCopies")
        CopyPlace.cleanUp()
        let files = FileManager.default
        try check(!files.fileExists(atPath: ours.path) && files.contentsOfDirectory(atPath: others.path).sorted() == ["copy.notes", "holiday.mov"])
        try check(files.fileExists(atPath: taken.appendingPathComponent("copy.mov").path))
        try check(UserDefaults.standard.object(forKey: "unfinishedCopies") == nil)
        try files.removeItem(at: taken)
        try check(files.fileExists(atPath: plain.appendingPathComponent("copy.mov").path))
        try files.removeItem(at: others)
        try files.removeItem(at: link)
        try check(leftovers().isEmpty)
    }

    private func alone() async throws {
        model.clear()
        try check(model.items.isEmpty && model.current == nil && model.player.currentItem == nil)
        model.add([clip("no-sound.mp4")])
        try await wait { model.items.isEmpty }
        try check(model.problem == FileProblem.noSound.text)
        model.add([clips])
        try check(model.problem.isEmpty && model.items.count >= 5)
        model.clear()
    }

    private func many() async throws {
        let folder = made("many")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for number in 1...400 { // Clones take no space.
            try FileManager.default.copyItem(at: clip("phone.mov"), to: folder.appendingPathComponent("clip \(number).mov"))
        }
        var begun = Date(), longest = 0.0, last = Date()
        let clock = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            MainActor.assumeIsolated { longest = max(longest, Date().timeIntervalSince(last)); last = Date() }
        }
        defer { clock.invalidate() }
        try check(model.add([folder]))
        let adding = Date().timeIntervalSince(begun)
        try await wait { model.items.count == 400 && model.ready }
        try check(model.items[1].name == "clip 2.mov" && model.items[9].name == "clip 10.mov")
        let ready = Date().timeIntervalSince(begun)
        try await wait(seconds: 120) { model.items.allSatisfy(\.known) }
        print("NOTE 400 files:", String(format: "added in %.2f s, first ready %.2f s, all read %.1f s, longest pause %.2f s", adding, ready, Date().timeIntervalSince(begun), longest))
        begun = Date()
        try check(model.add([folder]) && model.items.count == 400)
        print("NOTE added again in", String(format: "%.2f s", Date().timeIntervalSince(begun)))
        model.clear()
    }
}
#endif
