import AVFoundation
import UIKit

extension CMTime {
    /// The nearest step of 1/48000 s. `CMTime(seconds:)` rounds down, which can end just before a picture.
    init(place seconds: Double) { self.init(value: CMTimeValue((seconds * 48000).rounded()), timescale: 48000) }
}

/// The picture of a copy is not encoded again, so it can only begin at a complete picture. A start in
/// between would keep the pictures before it in the file, unseen but still there.
enum PictureCut {
    /// The picture that players show, chosen like the engine does.
    private static func track(in asset: AVAsset) async -> AVAssetTrack? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .video) else { return nil }
        for track in tracks where (try? await track.load(.isEnabled)) == true { return track }
        return tracks.first
    }

    private static func cursor(at start: Double, in asset: AVAsset) async -> (AVSampleCursor, CMTimeMapping)? {
        let time = CMTime(place: start)
        // Slow-motion videos can be cut anywhere, because their picture is encoded again. Pictures are found by
        // their time in the file, which can differ from the time in the player.
        guard !(asset is AVComposition), let track = await track(in: asset),
              let map = try? await track.load(.segments).first(where: { !$0.isEmpty && $0.timeMapping.target.containsTime(time) })?.timeMapping,
              let cursor = track.makeSampleCursor(presentationTimeStamp: CMTimeMapTimeFromRangeToRange(time, fromRange: map.target, toRange: map.source))
        else { return nil }
        return (cursor, map)
    }
    private static func place(of cursor: AVSampleCursor, _ map: CMTimeMapping) -> Double {
        let place = CMTimeMapTimeFromRangeToRange(max(cursor.presentationTimeStamp, map.source.start), fromRange: map.source, toRange: map.target)
        // Never a moment too early, or the pictures before this one come along.
        return place.isNumeric && place > .zero ? place.convertScale(48000, method: .roundTowardPositiveInfinity).seconds : 0
    }

    /// The last complete picture that isn't later than `start`.
    static func before(_ start: Double, in asset: AVAsset) async -> Double {
        guard start > 0, let (cursor, map) = await cursor(at: start, in: asset) else { return start }
        while !cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue { if cursor.stepInDecodeOrder(byCount: -1) == 0 { break } }
        return min(start, place(of: cursor, map))
    }
    /// The next complete picture after `start`.
    static func after(_ start: Double, in asset: AVAsset) async -> Double? {
        guard let (cursor, map) = await cursor(at: start, in: asset) else { return nil }
        while cursor.stepInDecodeOrder(byCount: 1) == 1 {
            guard cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue else { continue }
            let found = place(of: cursor, map)
            if found > start + 0.01 { return found }
        }
        return nil
    }

    /// Whether the part has any picture. The engine checks the sound itself.
    static func isShown(from start: Double, to end: Double, in asset: AVAsset) async -> Bool {
        guard let track = await track(in: asset), let segments = try? await track.load(.segments) else { return false }
        return segments.contains { !$0.isEmpty && $0.timeMapping.target.start.seconds < end - 0.05 && $0.timeMapping.target.end.seconds > start + 0.05 }
    }
}

/// Where finished copies wait until the person shares them. They survive a restart and are never sent to iCloud's backup.
enum CopyShelf {
    static var folder: URL {
        var name = "Copies"
        #if DEBUG || SUKUT_CHECKS
        // Checks must never touch the person's own copies.
        if ProcessInfo.processInfo.arguments.contains(where: { ["-case", "-show"].contains($0) }) { name = "Copies of checks" }
        #endif
        var place = URL.applicationSupportDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        return place
    }
    static var kept: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    /// "Lecture.mp4" becomes "Lecture – Sukut.mov", then "Lecture – Sukut (2).mov".
    static func free(for name: String, ending: String) -> URL {
        let mark = " – " + L("Sukut", "سُكوت")
        var stem = (name as NSString).deletingPathExtension
        if stem.hasSuffix(mark) { stem.removeLast(mark.count) }
        while stem.utf8.count > 180 { stem.removeLast() }  // a file name has room for 255 bytes
        stem += mark
        let place = folder
        for number in 1... {
            let file = place.appendingPathComponent(stem + (number == 1 ? "" : " (\(number))") + "." + ending)
            if !FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return place
    }
}

/// Makes one filtered copy with its own reader, so the player stays free.
@MainActor final class FileJob {
    let item: FileItem
    private let video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path)
    private var stopped = false, opening = false
    private let fetch = Fetch()
    /// iOS can end a step of the export while another app is in front. Then one more try is fair.
    private(set) var leftMeanwhile = false
    private var watch: NSObjectProtocol?

    init(_ item: FileItem) {
        self.item = item
        video.player.isMuted = true
        watch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.leftMeanwhile = true }
        }
    }
    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }

    func run() async throws -> URL {
        let choice = item.choice
        let asset: AVAsset
        do { asset = try await item.recording(fetch) } catch { try check(); throw error }
        try check()
        choice.apply(to: video)
        opening = true
        defer { video.close() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            video.open(asset) { [weak self] error in
                self?.opening = false
                if let error { done.resume(throwing: FileProblem(error, saving: false)) } else { done.resume() }
            }
        }
        try check()
        guard video.state != .silent else { throw FileProblem.noSound }
        let length = (try? await asset.load(.duration).seconds) ?? 0
        guard length.isFinite, length > 0 else { throw FileProblem.unreadable }
        item.learn(length: length, picture: video.saveExtension == "mov")
        if item.savesVideo {
            let place = await PictureCut.before(item.start, in: asset)
            try check()  // after Stop the person may already have chosen another start
            item.settle(start: place)
        }
        let part = item.whole ? nil : (item.start, item.end), ending = choice.soundOnly ? "m4a" : video.saveExtension
        if let part, item.savesVideo {
            guard await PictureCut.isShown(from: part.0, to: part.1, in: asset) else { throw FileProblem.noPicture }
        }
        try check()
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("Copy-" + UUID().uuidString).appendingPathExtension(ending)
        do { try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            video.save(to: staged, start: part.map { CMTime(place: $0.0) } ?? .invalid, end: part.map { CMTime(place: $0.1) } ?? .invalid,
                       soundOnly: choice.soundOnly, progress: { [item] share in if item.state == .saving { item.progress = max(item.progress, share) } }) { error in
                if let error { done.resume(throwing: FileProblem(error, saving: true)) } else { done.resume() }
            }
        }
            try check()
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return staged
    }

    private func check() throws { if stopped { throw FileProblem.cancelled } }

    func stop() {
        guard !stopped else { return }
        stopped = true
        fetch.cancel()
        video.cancelSave()
        if opening { video.close() }
    }
}
