import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// "Filter a file": a list of videos and recordings. Each has its own settings and can be heard
/// before and after filtering. Copies are made one after the other in the background, while the
/// page stays usable. Originals are only read.
@MainActor @Observable final class FileModel {
    private(set) var items = [FileItem]()
    private(set) var current: FileItem?
    /// The open file is being prepared for playing.
    private(set) var opening = false
    private(set) var playing = false
    /// Playback plays the original sound instead of the filtered one.
    private(set) var original = false
    private(set) var position = 0.0
    private(set) var soundState = SukutVideoState.empty
    /// Why the last file or folder couldn't be used. Files in a list keep their own reason.
    private(set) var problem = ""
    var folder: URL?

    @ObservationIgnored private weak var audio: AudioModel?
    @ObservationIgnored private weak var navigation: Navigation?
    @ObservationIgnored private lazy var video = makeVideo()
    @ObservationIgnored private let engine: String
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var recalled = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var keeping: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    private var job: FileJob?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var following: (Any, NSKeyValueObservation)?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var confirmation: NSAlert?
    @ObservationIgnored private var afterSaving: (() -> Void)?

    static let types: [UTType] = [.movie, .audio]

    var player: AVPlayer { video.player }
    /// The player shows the file in `current`.
    var ready: Bool { current != nil && !opening && soundState != .empty }
    var saving: Bool { job != nil || items.contains(where: \.busy) }
    /// The files a copy can be made of now.
    var open: [FileItem] { items.filter(\.open) }
    /// The files that were put in line since saving began, and how many of them are through.
    var lined = 0
    var through = 0
    var share: Double {
        let part = items.first { $0.state == .saving }?.progress ?? 0
        return min(1, (Double(through) + part) / Double(max(1, lined)))
    }

    init(engine: String = Bundle.main.resourceURL!.appendingPathComponent("engine").path) { self.engine = engine }

    func connect(_ audio: AudioModel, navigation: Navigation) {
        self.audio = audio
        self.navigation = navigation
    }

    // The list

    /// Read the kept list only when it is needed. Files can be in folders that macOS asks about.
    func appear() {
        guard !recalled else { return }
        recalled = true
        #if SUKUT_PREVIEW
        if let paths = FilePreview.paths {
            FilePreview.load(paths, into: self)
            return
        }
        #endif
        recall()
    }

    /// Several files, or a folder of them, belong in the list. One file opens in the player.
    static func wants(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        return files.count > 1 || files.contains { $0.hasDirectoryPath }
    }

    @discardableResult func add(_ urls: [URL]) -> Bool {
        appear()
        let files = urls.filter(\.isFileURL).flatMap(Self.contents)
        guard !files.isEmpty, let audio else { return false }
        problem = ""
        var first: FileItem?
        let choice = FileChoice(audio)
        var places = Set(items.flatMap { CopyPlace.identities($0.url) })
        var added = [FileItem]()
        for url in files {
            let identities = CopyPlace.identities(url)
            guard places.isDisjoint(with: identities) else { continue }
            places.formUnion(identities)
            let item = FileItem(url, choice: choice)
            added.append(item)
            first = first ?? item
        }
        items += added
        if let first {
            if current == nil { select(first) }
            read()
            keepSoon()
        } else if let same = files.first.flatMap({ url in items.first { CopyPlace.same($0.url, url) } }), !same.unreadable {
            select(same)
        }
        return true
    }

    // A dropped folder stands for the videos and recordings directly inside it.
    private static func contents(_ url: URL) -> [URL] {
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [url] }
        let inside = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentTypeKey],
                                                                  options: .skipsHiddenFiles)
        return (inside ?? []).filter { file in
            guard let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
            return types.contains { type.conforms(to: $0) }
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func remove(_ item: FileItem) {
        guard let place = items.firstIndex(where: { $0 === item }) else { return }
        cancel(item)
        items.remove(at: place)
        keepSoon()
        guard item === current else { return }
        release()
        if let next = next(from: place) { select(next) }
    }

    func clear() {
        items.forEach(cancel)
        release()
        items = []
        problem = ""
        keepSoon()
    }

    private func next(from place: Int) -> FileItem? {
        (items.dropFirst(place) + items.prefix(place)).first { !$0.unreadable }
    }

    /// Finds the length and a small picture of the other files, one at a time.
    private func read() {
        guard reading == nil else { return }
        reading = Task {
            while let item = items.first(where: { !$0.looked && !$0.unreadable }) {
                item.looked = true
                let mark = FileMark(item.url), attempt = item.attempt
                do {
                    guard mark != nil else { throw FileProblem.gone }
                    let facts = try await Self.facts(item.url)
                    guard attempt == item.attempt else { continue }
                    item.learn(length: facts.length, picture: facts.picture, from: mark)
                    if facts.picture {
                        let picture = await Self.picture(item.url)
                        if attempt == item.attempt { item.picture = picture }
                    }
                } catch {
                    guard attempt == item.attempt else { continue }
                    failed(item, (error as? FileProblem) ?? .unreadable)
                }
            }
            reading = nil
        }
    }

    private static func facts(_ url: URL) async throws -> (length: Double, picture: Bool) {
        if ["webm", "mkv"].contains(url.pathExtension.lowercased()) { throw FileProblem.unsupported }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let (length, tracks, locked, playable) = try await asset.load(.duration, .tracks, .hasProtectedContent, .isPlayable)
        if locked { throw FileProblem.protected }
        guard playable, length.isNumeric, length.seconds > 0 else { throw FileProblem.unreadable }
        guard tracks.contains(where: { $0.mediaType == .audio }) else { throw FileProblem.noSound }
        return (length.seconds, tracks.contains { $0.mediaType == .video })
    }

    private static func picture(_ url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let length = try? await asset.load(.duration) else { return nil }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 400, height: 400)
        // The first picture is often black.
        let place = CMTime(seconds: min(3, length.seconds / 10), preferredTimescale: 600)
        guard let made = try? await maker.image(at: place).image else { return nil }
        return NSImage(cgImage: made, size: .zero)
    }

    // One file alone goes back to the start with the reason. In a longer list
    // the file keeps its place and says why.
    private func failed(_ item: FileItem, _ reason: FileProblem) {
        guard !item.unreadable, let place = items.firstIndex(where: { $0 === item }) else { return }
        let shown = item === current
        if shown { release() }
        if item.busy {
            // The copy that is being made of it, or waits for its turn, finds out by itself.
            if shown, let next = next(from: place), next !== item { select(next) }
            return
        }
        if reason == .engine {
            // That says nothing about the file.
            item.fail(reason.text)
        } else if items.count == 1 && !item.proven {
            items = []
            problem = reason.text
        } else {
            item.fail(reason.text, unreadable: true)
            if shown, let next = next(from: place) { select(next) }
        }
        announce(item.name + ". " + reason.text)
        keepSoon()
    }

    // The player

    private func makeVideo() -> SukutVideo {
        let video = SukutVideo(engineFolder: engine)
        #if SUKUT_PREVIEW
        video.player.volume = 0
        video.player.isMuted = true
        #endif
        video.onState = { [weak self] state in self?.soundState = state }
        let player = video.player
        player.actionAtItemEnd = .pause
        let clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.follow(time.seconds) }
        }
        let rate = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.playing != playing { self?.playing = playing } } }
        }
        following = (clock, rate)
        return video
    }

    private func follow(_ time: Double) {
        guard ready, playing, !seeking, let current, time.isFinite else { return }
        position = min(max(time, current.start), current.end)
    }

    func select(_ item: FileItem) {
        guard item !== current, !item.unreadable, items.contains(where: { $0 === item }) else { return }
        release()
        current = item
        opening = true
        original = false
        problem = ""
        let turn = revision
        item.choice.apply(to: video)
        video.isOn = true
        let mark = FileMark(item.url)
        guard mark != nil else { failed(item, .gone); return }
        if ["webm", "mkv"].contains(item.url.pathExtension.lowercased()) { failed(item, .unsupported); return }
        if !item.busy, item.seen != mark {
            item.reopen()
            item.forget()
            read()
        }
        let asset = AVURLAsset(url: item.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        video.open(asset) { [weak self] error in
            guard let self, turn == revision else { return }
            if let error { failed(item, FileProblem(error, saving: false)); return }
            guard video.state != .silent else { failed(item, .noSound); return }
            Task {
                let length = (try? await asset.load(.duration).seconds) ?? 0
                guard turn == self.revision else { return }
                guard length.isFinite, length > 0 else { self.failed(item, .unreadable); return }
                item.learn(length: length, picture: self.video.saveExtension == "mov", from: mark)
                self.opening = false
                self.soundState = self.video.state
                self.limit()
                self.seek(item.start)
            }
        }
    }

    private func release() {
        revision += 1
        settling?.cancel()
        current = nil
        opening = false
        seeking = false
        wanted = nil
        position = 0
        soundState = .empty
        video.close()
        keepSoon()
    }

    func togglePlay() { playing ? pause() : play() }

    func play() {
        guard ready, let current else { return }
        if position < current.start || position >= current.end - 0.1 { seek(current.start) }
        player.play()
    }

    /// Leaving the page pauses it. Copies that are being saved continue.
    func pause() { if current != nil { player.pause() } }

    func seek(_ time: Double) {
        guard ready, let current else { return }
        position = min(max(time, current.start), current.end)
        // Dragging asks more often than the player can follow. Only the last place counts.
        wanted = position
        guard !seeking else { return }
        seeking = true
        follow(revision)
    }

    private func follow(_ turn: Int) {
        guard let place = wanted else { seeking = false; return }
        wanted = nil
        player.seek(to: CMTime(place: place), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, turn == self.revision else { return }
                self.follow(turn)
            }
        }
    }

    /// The original or the filtered sound, at the same place.
    func hear(original next: Bool) {
        guard ready, soundState != .failed, next != original else { return }
        original = next
        video.isOn = !next
    }

    private func limit() {
        guard let current else { return }
        player.currentItem?.forwardPlaybackEndTime = current.whole ? .invalid : CMTime(place: current.end)
    }

    // Choices

    /// A new choice for the open file. Its preview follows at once.
    func choose(_ change: (inout FileChoice) -> Void) {
        guard let current, !current.busy else { return }
        var next = current.choice
        change(&next)
        guard next != current.choice else { return }
        let sameSound = next.mix.sameLevels(as: current.choice.mix) && next.amplification == current.choice.amplification
        current.choose(next)
        if !sameSound { next.apply(to: video) }
        settle()
        keepSoon()
    }

    func useForAll() {
        guard let current else { return }
        for item in items where !item.unreadable { item.choose(current.choice) }
        keepSoon()
    }

    func trim(start: Double, end: Double) {
        guard let current else { return }
        let before = (current.start, current.end)
        current.trim(start: start, end: end)
        guard before != (current.start, current.end) else { return }
        limit()
        if current.start != before.0 { player.pause(); seek(current.start) }
        else if position > current.end { seek(current.end) }
        settle()
        keepSoon()
    }

    /// Shows the start that will really be used when the picture is kept.
    private func settle() {
        settling?.cancel()
        guard let item = current, item.savesVideo, !item.whole, item.start > 0 else { return }
        settling = Task {
            try? await Task.sleep(for: .milliseconds(300)) // While the slider moves.
            guard !Task.isCancelled else { return }
            let start = await PictureCut.before(item.start, in: AVURLAsset(url: item.url))
            guard !Task.isCancelled, item === current, !item.busy, start < item.start else { return }
            item.settle(start: start)
            seek(start)
            keepSoon()
        }
    }

    /// One step with the keyboard or VoiceOver. A step of a second could end at the same picture
    /// again, so the picture moves at least to the next place where it can be cut.
    func stepStart(forward: Bool) {
        guard let item = current, !item.busy else { return }
        let next = forward ? floor(item.start) + 1 : max(0, ceil(item.start) - 1)
        guard item.savesVideo else {
            if next <= item.end - 1 { trim(start: next, end: item.end) }
            return
        }
        settling?.cancel()
        let asset = AVURLAsset(url: item.url), from = item.start
        settling = Task {
            var place = await PictureCut.before(next, in: asset)
            if forward, place <= from + 0.01 { place = await PictureCut.after(from, in: asset) ?? from }
            guard !Task.isCancelled, item === current, item.start == from, place != from, place <= item.end - 1 else { return }
            trim(start: place, end: item.end)
        }
    }

    // Choosing files and saving copies

    private var window: NSWindow? {
        guard let window = navigation?.window, window.attachedSheet == nil else { return nil }
        return window
    }

    func chooseFiles() {
        navigation?.show(.files)
        guard let window else { return }
        pause()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.types + ["webm", "mkv"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.message = L("Files", "Choose videos or recordings. They stay on this Mac.")
        panel.prompt = L("Files", "Add")
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK { self?.add(panel.urls) }
        }
    }

    func chooseFolder(then next: (() -> Void)? = nil) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder ?? items.first?.url.deletingLastPathComponent()
        panel.message = L("Files", "Choose a folder for the filtered copies.")
        panel.prompt = L("Files", "Choose")
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .OK, let chosen = panel.url else { return }
            folder = chosen
            keepSoon()
            next?()
        }
    }

    /// Puts files in line. One file alone gets a name and a place. In a list, the folder is
    /// asked for once and each copy gets its own name there.
    func filter(_ chosen: [FileItem]) {
        let chosen = chosen.filter(\.open)
        guard !chosen.isEmpty else { return }
        pause()
        if items.count == 1, let item = chosen.first {
            guard let window else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [item.savesVideo ? .quickTimeMovie : .mpeg4Audio]
            panel.nameFieldStringValue = CopyPlace.name(for: item.url) + "." + item.ending
            panel.directoryURL = folder ?? item.url.deletingLastPathComponent()
            panel.message = L("Files", "Your original stays as it is.")
            panel.beginSheetModal(for: window) { [weak self] answer in
                if answer == .OK, let target = panel.url { self?.line(up: [item], in: .file(target, VideoFileStamp(target))) }
            }
            return
        }
        var isFolder: ObjCBool = false
        if let folder, FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue {
            line(up: chosen, in: .folder(folder))
        } else {
            chooseFolder { [weak self] in
                guard let self, let folder else { return }
                line(up: chosen, in: .folder(folder))
            }
        }
    }

    func line(up chosen: [FileItem], in place: FileItem.Place) {
        problem = ""
        if !saving { (lined, through) = (0, 0) }
        for item in chosen where item.open && items.contains(where: { $0 === item }) {
            lined += 1
            item.state = .waiting
            item.problem = ""
            item.progress = 0
            item.place = place
        }
        work()
    }

    /// Makes the copies one after the other. More files can join the line meanwhile.
    private func work() {
        guard job == nil else { return }
        guard let item = items.first(where: { $0.state == .waiting }), let place = item.place else {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            finishExit()
            return
        }
        // Keep working at full speed when the window is hidden, and don't let the Mac fall asleep.
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Saving filtered copies") }
        item.state = .saving
        let job = FileJob(item, engine: engine)
        self.job = job
        Task {
            var reason: FileProblem?
            var copy: URL?
            do { copy = try await job.run(to: place) } catch { reason = error as? FileProblem ?? .saveFailed }
            self.job = nil
            item.place = nil
            switch reason {
            case nil:
                if let copy { item.finish(copy) }
                announce(item.name + ". " + L("Files", "Your copy is ready."))
            case .cancelled:
                item.state = .ready
                lined -= 1
                readAgain(item)
            case let reason?:
                item.fail(reason.text)
                if reason == .replaced {
                    item.forget()
                    if item === current { release(); select(item) }
                    read()
                }
                announce(item.name + ". " + reason.text)
                // A pending Quit must not swallow a failure.
                afterSaving = nil
            }
            if reason != .cancelled { through += 1 }
            keepSoon()
            work()
        }
    }

    func cancel(_ item: FileItem) {
        if item.state == .waiting {
            item.state = .ready
            lined -= 1
            readAgain(item)
        }
        else if job?.item === item { job?.stop() }
    }

    // It may have failed to be read while it was in line.
    private func readAgain(_ item: FileItem) {
        guard !item.known, item.looked else { return }
        item.looked = false
        read()
    }

    func cancelAll() { items.forEach(cancel) }

    /// Asks before unfinished copies are stopped. `then` runs once nothing is being saved.
    func requestExit(then: @escaping () -> Void) {
        #if SUKUT_PREVIEW
        if FilePreview.paths != nil && job == nil { cancelAll() }
        #endif
        guard saving else { then(); return }
        navigation?.show(.files)
        guard confirmation == nil else { return }
        afterSaving = then
        ask()
    }

    private func ask(_ tries: Int = 30) {
        guard afterSaving != nil, confirmation == nil else { return }
        guard let window = navigation?.window, window.isVisible else {
            // The window was closed and is still opening.
            guard tries > 0 else { afterSaving = nil; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                MainActor.assumeIsolated { self?.ask(tries - 1) }
            }
            return
        }
        let alert = NSAlert()
        confirmation = alert
        alert.messageText = L("Files", "Stop saving?")
        alert.informativeText = L("Files", "The unfinished copy will be removed. Your original stays as it is.")
        alert.addButton(withTitle: L("Files", "Keep Saving")).keyEquivalent = "\r"
        alert.addButton(withTitle: L("Files", "Stop")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self, weak alert] response in
            guard let self, let alert, confirmation === alert else { return }
            confirmation = nil
            if response == .alertSecondButtonReturn { cancelAll(); if !saving { finishExit() } }
            else { afterSaving = nil }
        }
    }

    private func finishExit() {
        // Everything can finish while the question is still on screen.
        if let alert = confirmation {
            confirmation = nil
            navigation?.window?.endSheet(alert.window, returnCode: .abort)
        }
        let next = afterSaving
        afterSaving = nil
        next?()
    }

    // The list is still there the next time. Only places and settings are written down.

    private struct Kept: Codable {
        var folder: String?
        var files: [FileItem.Kept]
    }

    private func keepSoon() {
        keeping?.cancel()
        keeping = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { keep() }
        }
    }

    func keep() {
        #if SUKUT_PREVIEW
        if FilePreview.paths != nil { return }
        #endif
        guard recalled else { return }
        let files = items.filter { !$0.unreadable || $0.proven }.map { $0.kept(current: $0 === current) }
        guard !files.isEmpty || folder != nil else {
            UserDefaults.standard.removeObject(forKey: "files")
            return
        }
        if let data = try? JSONEncoder().encode(Kept(folder: folder?.path, files: files)) {
            UserDefaults.standard.set(data, forKey: "files")
        }
    }

    private func recall() {
        guard let data = UserDefaults.standard.data(forKey: "files"),
              let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return }
        if let path = kept.folder { folder = URL(fileURLWithPath: path) }
        // Files that were moved or deleted meanwhile are left out. Those on a disk that isn't
        // connected keep their place and settings.
        var shown: FileItem?
        for file in kept.files {
            let item = FileItem(file)
            if FileMark(item.url) != nil {
                if file.current { shown = item }
            } else if FileItem.away(item.url) {
                item.fail(FileProblem.gone.text, unreadable: true)
            } else { continue }
            items.append(item)
        }
        if let first = shown ?? items.first(where: { !$0.unreadable }) { select(first) }
        read()
    }

    /// Things can change in Finder: disks come back, and copies are moved, changed or deleted.
    func refresh() {
        #if SUKUT_PREVIEW
        if FilePreview.paths != nil { return }
        #endif
        guard recalled else { return }
        for item in items {
            item.comeBack()
            item.checkCopy()
        }
        if current == nil, let first = items.first(where: { !$0.unreadable }) { select(first) }
        read()
        keepSoon()
    }

    func close() {
        keep()
        keeping?.cancel()
        release()
        keeping?.cancel()
    }
}
