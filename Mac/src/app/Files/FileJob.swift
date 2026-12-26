import AVFoundation

enum FileProblem: Error {
    case unreadable, unsupported, protected, noSound, gone, replaced, engine, silentPart, noPicture, noSpace, saveFailed, original, changed, cancelled

    init(_ error: Error, saving: Bool) {
        // The engine passes on what the system said when the disk is full.
        var next: NSError? = error as NSError
        while let found = next {
            if found.domain == NSPOSIXErrorDomain && found.code == Int(ENOSPC) ||
                found.domain == NSCocoaErrorDomain && found.code == NSFileWriteOutOfSpaceError ||
                found.domain == AVFoundationErrorDomain && found.code == AVError.diskFull.rawValue {
                self = .noSpace
                return
            }
            next = found.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        switch (error as? SukutVideoError)?.code {
        case .protected: self = .protected
        case .engine: self = .engine
        case .noSound: self = saving ? .silentPart : .noSound
        case .sameFile: self = .original
        case .cancelled: self = .cancelled
        default: self = saving ? .saveFailed : .unreadable
        }
    }

    var text: String {
        switch self {
        case .unreadable: L("Files", "Sukut can’t open this file. Try an MP4, MOV, M4A or MP3 file.")
        case .unsupported: L("Files", "Sukut can’t open WebM or MKV files. Try an MP4 or MOV video.")
        case .protected: L("Files", "This file is protected, so it can’t be filtered.")
        case .noSound: L("Files", "This video has no sound to filter.")
        case .gone: L("Files", "This file can’t be found. It may have been moved, or its disk isn’t connected.")
        case .replaced: L("Files", "This file has changed since it was added. Check it, then filter it again.")
        case .silentPart: L("Files", "The chosen part has no sound to filter. Choose another part.")
        case .noPicture: L("Files", "The chosen part has no picture. Save it as sound only.")
        case .engine: L("Files", "The filter couldn’t start or stopped unexpectedly. Try again.")
        case .noSpace: L("Files", "There isn’t enough free space. Free some space and try again.")
        case .saveFailed: L("Files", "The copy couldn’t be saved there. Try another folder.")
        case .original: L("Files", "Choose another name. Sukut never replaces the original.")
        case .changed: L("Files", "Another file with this name appeared meanwhile. Try again.")
        case .cancelled: L("Files", "Saving cancelled.")
        }
    }
}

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

    // Pictures are found by their time in the file, which can differ from the time in the player.
    private static func cursor(at start: Double, in asset: AVAsset) async -> (AVSampleCursor, CMTimeMapping)? {
        let time = CMTime(place: start)
        guard let track = await track(in: asset),
              let map = try? await track.load(.segments).first(where: { !$0.isEmpty && $0.timeMapping.target.containsTime(time) })?.timeMapping,
              let cursor = track.makeSampleCursor(presentationTimeStamp: CMTimeMapTimeFromRangeToRange(time, fromRange: map.target, toRange: map.source))
        else { return nil }
        return (cursor, map)
    }

    private static func place(of cursor: AVSampleCursor, _ map: CMTimeMapping) -> Double {
        let found = max(cursor.presentationTimeStamp, map.source.start)
        let place = CMTimeMapTimeFromRangeToRange(found, fromRange: map.source, toRange: map.target)
        // Never a moment too early, or the pictures before this one come along.
        return place.isNumeric && place > .zero ? place.convertScale(48000, method: .roundTowardPositiveInfinity).seconds : 0
    }

    /// The last complete picture that isn't later than `start`.
    static func before(_ start: Double, in asset: AVAsset) async -> Double {
        guard start > 0, let (cursor, map) = await cursor(at: start, in: asset) else { return start }
        while !cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue {
            if cursor.stepInDecodeOrder(byCount: -1) == 0 { break }
        }
        return min(start, place(of: cursor, map))
    }

    /// The first complete picture after `start`.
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
        return segments.contains {
            let range = $0.timeMapping.target
            return !$0.isEmpty && range.start.seconds < end - 0.05 && range.end.seconds > start + 0.05
        }
    }
}

/// Makes one filtered copy with its own reader, so the player can move on to another file.
@MainActor final class FileJob {
    let item: FileItem
    private let video: SukutVideo
    private var stopped = false
    private var opening = false

    init(_ item: FileItem, engine: String) {
        self.item = item
        video = SukutVideo(engineFolder: engine)
        video.player.isMuted = true
    }

    func run(to place: FileItem.Place) async throws -> URL {
        let choice = item.choice
        let original = VideoFileStamp(item.url), mark = FileMark(item.url)
        guard mark != nil else { throw FileProblem.gone }
        // Another recording may have taken its place while it was waiting.
        if let seen = item.seen, seen != mark { throw FileProblem.replaced }
        let asset = AVURLAsset(url: item.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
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
        // A file from the last time may not have been read yet. Its trimmed part counts all the same.
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0 else { throw FileProblem.unreadable }
        item.learn(length: length, picture: video.saveExtension == "mov", from: mark)
        if item.savesVideo { item.settle(start: await PictureCut.before(item.start, in: asset)) }
        try check()
        let part = item.whole ? nil : (item.start, item.end)
        let sound = choice.audioOnly
        if let part {
            if item.savesVideo {
                guard await PictureCut.isShown(from: part.0, to: part.1, in: asset) else { throw FileProblem.noPicture }
            }
            try check()
        }
        let ending = sound ? "m4a" : video.saveExtension
        let target: URL, previous: VideoFileStamp?
        switch place {
        case .file(let file, let there): (target, previous) = (file, there)
        case .folder(let folder): (target, previous) = (CopyPlace.free(in: folder, for: item.url, ending: ending), nil)
        }
        func isOriginal() -> Bool {
            CopyPlace.same(target, item.url) || original != nil && original?.sameFile(as: VideoFileStamp(target)) == true
        }
        guard !isOriginal() else { throw FileProblem.original }
        // Publish only a completed file. Staging on the target's volume keeps that one step.
        let folder: URL
        do { folder = try CopyPlace.stage(for: target) } catch { throw FileProblem(error, saving: true) }
        defer { CopyPlace.discard(folder) }
        let staged = folder.appendingPathComponent("copy." + ending)
        do { try await save(to: staged, part: part, soundOnly: sound) } catch FileProblem.saveFailed {
            // Not every step of the engine passes on the reason.
            throw Self.full(folder) || Self.full(FileManager.default.temporaryDirectory) ? FileProblem.noSpace : .saveFailed
        }
        try check()
        guard !isOriginal() else { throw FileProblem.original }
        guard FileMark(item.url) == mark else { throw FileProblem.replaced }
        if case .folder(let place) = place {
            // Its name is free, or taken meanwhile by another program. Then the next number is used.
            for _ in 0..<20 {
                let free = CopyPlace.free(in: place, for: item.url, ending: ending)
                if CopyPlace.publish(staged, to: free, replacing: false) { return free }
                if VideoFileStamp(free) == nil { break }
            }
            throw FileProblem.saveFailed
        }
        guard VideoFileStamp(target) == previous else { throw FileProblem.changed }
        guard CopyPlace.publish(staged, to: target, replacing: previous != nil) else { throw FileProblem.saveFailed }
        return target
    }

    private func save(to staged: URL, part: (Double, Double)?, soundOnly: Bool) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            video.save(to: staged, start: part.map { CMTime(place: $0.0) } ?? .invalid,
                       end: part.map { CMTime(place: $0.1) } ?? .invalid,
                       soundOnly: soundOnly, progress: { [item] share in
                if item.state == .saving { item.progress = max(item.progress, share) }
            }) { error in
                if let error { done.resume(throwing: FileProblem(error, saving: true)) } else { done.resume() }
            }
        }
    }

    private static func full(_ folder: URL) -> Bool {
        let free = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)[.systemFreeSize] as? Int64
        return free.map { $0 < 32 << 20 } ?? false
    }

    private func check() throws { if stopped { throw FileProblem.cancelled } }

    func stop() {
        guard !stopped else { return }
        stopped = true
        video.cancelSave()
        if opening { video.close() }
    }
}
