import AVFoundation
import SwiftUI

extension AudioMode: Codable {}

/// What one file's copy becomes. Every file in the list has its own.
struct FileChoice: Codable, Equatable {
    static let mostBoost = 20
    var mode = AudioMode.musicFilter
    var background = 0
    var advanced = false
    var voice = 0, music = -20, ambience = 0
    var audioOnly = false
    var louder = false
    var boost = 6

    @MainActor init(_ audio: AudioModel) {
        mode = audio.mode
        background = audio.background
        advanced = audio.advanced
        voice = audio.voice
        music = audio.music
        ambience = audio.ambience
    }

    var mix: VideoMix {
        VideoMix(mode: mode, advanced: advanced,
                 levels: SukutAudio.levels(mode: mode.rawValue, background: background, advanced: advanced,
                                           voice: voice, music: music, ambience: ambience))
    }

    var amplification: Int { louder ? min(Self.mostBoost, max(0, boost)) : 0 }

    /// What was written down may have been changed by hand.
    var valid: FileChoice {
        func within(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(range.upperBound, max(range.lowerBound, value)) }
        var next = self
        next.background = within(background, -20...10)
        next.voice = within(voice, -21...10)
        next.music = within(music, -21...10)
        next.ambience = within(ambience, -21...10)
        next.boost = within(boost, 1...Self.mostBoost)
        return next
    }

    @MainActor func apply(to video: SukutVideo) {
        mix.apply(to: video)
        video.boost = Int32(amplification)
    }
}

/// One recording in the list of "Filter a file".
@MainActor @Observable final class FileItem: Identifiable {
    enum State { case ready, waiting, saving, saved, failed }
    enum Place {
        /// A chosen name, with the file that was there when the person agreed to replace it.
        case file(URL, VideoFileStamp?)
        case folder(URL)
    }

    nonisolated let id = UUID()
    let url: URL
    private(set) var choice: FileChoice
    var state = State.ready
    /// Why it can't be opened or saved.
    var problem = ""
    /// It can't be opened at all, so there is nothing to choose or save.
    private(set) var unreadable = false
    var progress = 0.0
    var saved: URL?
    /// The small picture in the list. Sound files have none.
    var picture: NSImage?
    /// False until the length and the kind of file were read.
    private(set) var known = false
    private(set) var length = 0.0
    private(set) var hasPicture = false
    private(set) var start = 0.0
    private(set) var end = 0.0
    @ObservationIgnored var place: Place?
    @ObservationIgnored var looked = false { didSet { if !looked { attempt += 1 } } }
    /// A reading that began before this went up is out of date.
    @ObservationIgnored private(set) var attempt = 0
    /// The content that was read, and the finished copy as it was saved.
    @ObservationIgnored private(set) var seen: FileMark?
    @ObservationIgnored private var savedMark: FileMark?
    /// The finished copy was made with the present choices.
    @ObservationIgnored private var matching = false
    /// It could be read before, so a failure can pass. It keeps its place and settings.
    @ObservationIgnored private(set) var proven = false
    @ObservationIgnored private var keptPart: (start: Double, end: Double)?

    init(_ url: URL, choice: FileChoice) {
        self.url = url
        self.choice = choice
        seen = FileMark(url)
    }

    var name: String { url.lastPathComponent }
    var busy: Bool { state == .waiting || state == .saving }
    var whole: Bool { start <= 0 && end >= length }
    var canTrim: Bool { known && length >= 2 }
    /// A copy can be made of it now.
    var open: Bool { !unreadable && !busy && state != .saved }
    var savesVideo: Bool { hasPicture && !choice.audioOnly }
    var ending: String { savesVideo ? "mov" : "m4a" }

    func learn(length: Double, picture: Bool, from mark: FileMark?) {
        // A file in line stays what it was when it was added. Its job notices the difference.
        guard !known, !busy || mark == seen else { return }
        known = true
        proven = true
        seen = mark
        self.length = length
        end = length
        hasPicture = picture
        // The trimmed part from the last time, if it still fits.
        if let keptPart, keptPart.start >= 0, keptPart.end - keptPart.start >= 1, keptPart.end <= length {
            (start, end) = keptPart
        }
        keptPart = nil
    }

    /// Another recording took its place, so its length and the trimmed part mean nothing any more.
    func forget() {
        known = false
        looked = false
        matching = false
        keptPart = nil
        seen = FileMark(url)
        picture = nil
        hasPicture = false
        (length, start, end) = (0, 0, 0)
    }

    func finish(_ copy: URL) {
        saved = copy
        savedMark = FileMark(copy)
        matching = true
        state = .saved
    }

    /// Looks whether the finished copy is still there, or there again.
    func checkCopy() {
        guard matching, !busy, !unreadable, let saved else { return }
        if copyIsThere { state = .saved }
        else if Self.away(saved) { state = .ready }
        else { reopen() }
    }

    /// The finished copy is still there and nothing else took its place.
    var copyIsThere: Bool { saved.map { savedMark != nil && FileMark($0) == savedMark } ?? false }

    /// The file is on a disk that isn't connected now.
    nonisolated static func away(_ url: URL) -> Bool {
        let parts = url.pathComponents
        return parts.count > 3 && parts[1] == "Volumes" && FileMark(URL(fileURLWithPath: "/Volumes/" + parts[2])) == nil
    }

    /// Tries a file again that could not be read. Its disk is back, or it has changed since.
    func comeBack() {
        guard unreadable, let now = FileMark(url), now != seen || problem == FileProblem.gone.text else { return }
        if now.sameContent(as: seen) { seen = now } else { forget() }
        unreadable = false
        looked = false
        state = .ready
        problem = ""
        checkCopy()
    }

    // A finished copy no longer matches after a change, so the file can be
    // filtered again. The copy itself stays.
    func choose(_ next: FileChoice) {
        guard next != choice, !busy else { return }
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

    func reopen() {
        guard !busy, !unreadable else { return }
        matching = false
        state = .ready
        problem = ""
    }

    func fail(_ reason: String, unreadable: Bool = false) {
        state = .failed
        problem = reason
        self.unreadable = unreadable
    }

    // What is written down, so the list is still there the next time.
    struct Kept: Codable {
        var path: String
        var choice: FileChoice
        var start, end: Double
        var source: FileMark?
        var saved: String?
        var mark: FileMark?
        var current: Bool
    }

    func kept(current: Bool) -> Kept {
        Kept(path: url.path, choice: choice, start: keptPart?.start ?? start, end: keptPart?.end ?? end,
             source: seen, saved: matching ? saved?.path : nil, mark: matching ? savedMark : nil, current: current)
    }

    init(_ kept: Kept) {
        url = URL(fileURLWithPath: kept.path)
        choice = kept.choice.valid
        proven = true
        let now = FileMark(url)
        seen = now ?? kept.source
        // Another recording with the same name keeps the mode, but not the trimmed part or the copy.
        if let now, let source = kept.source, !now.sameContent(as: source) { return }
        if kept.end > 0 { keptPart = (kept.start, kept.end) }
        if let path = kept.saved, let mark = kept.mark {
            let copy = URL(fileURLWithPath: path), there = FileMark(copy)
            saved = copy
            savedMark = mark.sameContent(as: there) ? there : mark
            matching = true
            checkCopy()
        }
    }
}
