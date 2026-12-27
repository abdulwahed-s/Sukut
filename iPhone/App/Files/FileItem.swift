import AVFoundation
import Photos
import SwiftUI

/// What one file's copy becomes. Every file in the list has its own.
struct FileChoice: Equatable {
    static let mostBoost = 20
    var mode: PageFilter.Mode
    var background: Int
    var louder = false
    var boost = 6
    var soundOnly = false

    @MainActor init(_ sukut: Sukut) { mode = sukut.mode; background = sukut.background }

    var amplification: Int { louder ? min(Self.mostBoost, max(1, boost)) : 0 }

    @MainActor func apply(to video: SukutVideo) {
        let levels = Sukut.levels(mode, background: background)
        video.setLevels(voice: levels.voice, music: levels.music, background: levels.background)
        video.boost = Int32(amplification)
    }
    /// The same sound, so the player needn't filter again.
    func sounds(like other: FileChoice) -> Bool {
        mode == other.mode && amplification == other.amplification && (mode != .custom || background == other.background)
    }
}

enum FileProblem: Error, Equatable {
    case unreadable, protected, noSound, gone, cloud, engine, silentPart, noPicture, noSpace, saveFailed, cancelled

    init(_ error: Error, saving: Bool) {
        // The engine passes on what the system said when the storage is full.
        var next: NSError? = error as NSError
        while let found = next {
            if found.domain == NSPOSIXErrorDomain && found.code == Int(ENOSPC) || found.domain == NSCocoaErrorDomain && found.code == NSFileWriteOutOfSpaceError
                || found.domain == AVFoundationErrorDomain && found.code == AVError.diskFull.rawValue { self = .noSpace; return }
            next = found.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        switch (error as? SukutVideoError)?.code {
        case .protected: self = .protected
        case .engine: self = .engine
        case .noSound: self = saving ? .silentPart : .noSound
        case .cancelled: self = .cancelled
        default: self = saving ? .saveFailed : .unreadable
        }
    }

    var text: String {
        switch self {
        case .unreadable: L("Sukut can’t open this file. Try an MP4, MOV, M4A or MP3 file.", "لا يستطيع سُكوت فتح هذا الملف. جرّب ملف \(isolated("MP4")) أو \(isolated("MOV")) أو \(isolated("M4A")) أو \(isolated("MP3")).")
        case .protected: L("This file is protected, so it can’t be filtered.", "هذا الملف محمي، فلا يمكن ترشيحه.")
        case .noSound: L("This video has no sound to filter.", "لا يوجد في هذا المقطع صوت لترشيحه.")
        case .gone: L("This file is no longer there. Add it again.", "لم يعد هذا الملف موجودًا. أضفه مرة أخرى.")
        case .cloud: L("Couldn’t load this video. If it’s in iCloud, check your connection and try again.", "تعذّر تحميل الفيديو. إذا كان في iCloud، فتحقّق من اتصالك وحاول مجددًا.")
        case .engine: L("The filter couldn’t start or stopped unexpectedly. Try again.", "تعذّر بدء الترشيح أو توقّف فجأة. حاول مرة أخرى.")
        case .silentPart: L("The chosen part has no sound to filter. Choose another part.", "لا يوجد صوت لترشيحه في الجزء المختار. اختر جزءًا آخر.")
        case .noPicture: L("The chosen part has no picture. Save it as sound only.", "لا توجد صورة في الجزء المختار. احفظه كصوت فقط.")
        case .noSpace: L("There isn’t enough free space. Free some space and try again.", "المساحة الفارغة لا تكفي. وفّر مساحة ثم حاول مرة أخرى.")
        case .saveFailed: L("The copy could not be made. Try again.", "تعذّر إعداد النسخة. حاول مرة أخرى.")
        case .cancelled: L("Saving cancelled.", "أُلغي الحفظ.")
        }
    }
    /// Another try can't help, because the file itself is the reason.
    var isFinal: Bool { [.unreadable, .protected, .noSound, .gone].contains(self) }
}

/// A video on its way from iCloud, so that whoever asked for it can also give it up.
@MainActor final class Fetch {
    private var request: PHImageRequestID?
    private var answer: CheckedContinuation<AVAsset?, Never>?
    func video(_ asset: PHAsset, _ options: PHVideoRequestOptions) async -> AVAsset? {
        cancel()
        return await withCheckedContinuation { go in
            answer = go
            request = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] found, _, _ in
                nonisolated(unsafe) let found = found
                DispatchQueue.main.async { self?.finish(found) }
            }
        }
    }
    /// Photos may stay silent after a cancelled request, so the answer comes from here, and only once.
    func cancel() {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        finish(nil)
    }
    private func finish(_ found: AVAsset?) {
        request = nil
        answer?.resume(returning: found)
        answer = nil
    }
}

/// One video or recording in the list of "Filter a file".
@MainActor @Observable final class FileItem: Identifiable {
    enum Source { case photos(PHAsset), file(URL) }
    enum State { case ready, waiting, saving, saved, failed }

    nonisolated let id = UUID()
    /// Nothing for a finished copy that was not shared before Sukut was closed.
    let source: Source?
    let name: String
    private(set) var choice: FileChoice
    private(set) var state = State.ready
    /// Why it can't be opened or saved.
    private(set) var problem = ""
    /// It can't be opened at all, so there is nothing to choose or save.
    private(set) var unreadable = false
    /// Between 0 and 1 while its copy is being made, or while it comes from iCloud.
    var progress = 0.0
    var fetching: Double?
    /// The finished copy, until the file leaves the list. A new one takes its place.
    private(set) var copy: URL?
    /// The person has passed the copy on.
    private(set) var shared = false
    var picture: UIImage?
    /// False until the length and the kind of file are certain.
    private(set) var known = false
    private(set) var length = 0.0
    private(set) var hasPicture = false
    private(set) var start = 0.0
    private(set) var end = 0.0
    @ObservationIgnored var looked = false
    @ObservationIgnored private var asset: AVAsset?
    /// What the finished copy was made with.
    @ObservationIgnored private var made: (choice: FileChoice, start: Double, end: Double)?

    init(_ source: Source, choice: FileChoice) {
        self.source = source
        self.choice = choice
        switch source {
        case .file(let url): name = url.lastPathComponent
        case .photos(let asset):
            name = PHAssetResource.assetResources(for: asset).first { $0.type == .video || $0.type == .fullSizeVideo }?.originalFilename ?? L("Video", "فيديو")
            length = asset.duration
            end = length
            hasPicture = true
        }
    }
    /// A finished copy from the last time.
    init(copy: URL) {
        source = nil
        self.copy = copy
        name = copy.lastPathComponent
        choice = FileChoice(.shared)
        state = .saved
        hasPicture = copy.pathExtension == "mov"
    }

    var busy: Bool { state == .waiting || state == .saving }
    var whole: Bool { start <= 0 && end >= length }
    var canTrim: Bool { known && length >= 2 }
    /// A copy can be made of it now.
    var open: Bool { source != nil && !unreadable && !busy && state != .saved }
    var savesVideo: Bool { hasPicture && !choice.soundOnly }

    func learn(length: Double, picture: Bool) {
        guard !known, length.isFinite, length > 0 else { return }
        known = true
        // Photos rounds a little, so the end is only final now.
        if end <= 0 || end >= self.length { end = length } else { end = min(end, length) }
        self.length = length
        hasPicture = picture
    }

    // A finished copy no longer matches after a change, so the file can be filtered again.
    // The copy stays until the next one is ready, and is offered again if the change is taken back.
    func choose(_ next: FileChoice) {
        guard next != choice, !busy, source != nil else { return }
        choice = next
        reopen()
    }
    func trim(start: Double, end: Double) {
        guard canTrim, !busy else { return }
        let from = min(max(0, start), length - 1), until = max(min(length, end), from + 1)
        guard from != self.start || until != self.end else { return }
        (self.start, self.end) = (from, until)
        reopen()
    }
    /// The start moved to a place where the picture can be cut. A copy that is being made uses it, too.
    func settle(start next: Double) {
        guard known, !whole, next >= 0, next < start else { return }
        start = next
    }
    private func reopen() {
        guard !unreadable else { return }
        state = copy != nil && made.map { $0 == (choice, start, end) } == true ? .saved : .ready
        problem = ""
    }

    func wait() { state = .waiting; problem = ""; progress = 0 }
    func begin() { state = .saving; progress = 0 }
    func stop() { if busy { fetching = nil; reopen() } }
    /// Only a complete copy gets its name and its place among the finished ones.
    func finish(_ made: URL) throws {
        let files = FileManager.default
        var place = CopyShelf.free(for: name, ending: made.pathExtension)
        do { try files.moveItem(at: made, to: place) } catch {
            try? files.removeItem(at: made)
            throw FileProblem(error, saving: true)
        }
        // The copy before it goes only now, and leaves its name to this one.
        if copy != nil {
            discardCopy()
            let better = CopyShelf.free(for: name, ending: made.pathExtension)
            if better.lastPathComponent.count < place.lastPathComponent.count, (try? files.moveItem(at: place, to: better)) != nil { place = better }
        }
        copy = place
        self.made = (choice, start, end)
        shared = false
        state = .saved
        fetching = nil
    }
    func fail(_ reason: FileProblem) {
        state = .failed
        problem = reason.text
        fetching = nil
        if reason.isFinal { unreadable = true }
    }
    /// The person saved the copy or passed it on. It can be shared again until Sukut is closed.
    func pass() {
        guard !shared, let old = copy else { return }
        shared = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), place = folder.appendingPathComponent(old.lastPathComponent)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? FileManager.default.moveItem(at: old, to: place)) != nil { copy = place }
    }
    func discardCopy() {
        if let copy { try? FileManager.default.removeItem(at: copy) }
        copy = nil
    }
    /// The copy and, for a file that was handed to Sukut, Sukut's own duplicate of it. Never the original.
    func discard() {
        discardCopy()
        asset = nil
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        if case .file(let url) = source, url.resolvingSymlinksInPath().path.hasPrefix(temp + "/") { try? FileManager.default.removeItem(at: url) }
    }

    /// Its recording. A video in iCloud is loaded first.
    func recording(_ fetch: Fetch) async throws -> AVAsset {
        if let asset { return asset }
        switch source {
        case nil: throw FileProblem.gone
        case .file(let url):
            guard FileManager.default.fileExists(atPath: url.path) else { throw FileProblem.gone }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            self.asset = asset
            return asset
        case .photos(let video):
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.progressHandler = { [weak self] part, _, _, _ in
                DispatchQueue.main.async { if let self, part < 1 { self.fetching = part } }
            }
            let found = await fetch.video(video, options)
            fetching = nil
            guard let found else { throw FileProblem.cloud }
            asset = found
            return found
        }
    }
}
