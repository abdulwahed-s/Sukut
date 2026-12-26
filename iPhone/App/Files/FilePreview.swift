import AVFoundation
import SwiftUI

/// Plays one file of the list as its copy will sound, or the original sound at the same place.
@MainActor @Observable final class FilePreview {
    let item: FileItem
    private(set) var ready = false
    /// Why it can't be played now, although the file may be fine.
    private(set) var problem: String?
    private(set) var playing = false
    /// The original sound plays instead of the filtered one.
    private(set) var original = false
    private(set) var position = 0.0
    private(set) var sound = SoundState.waiting

    @ObservationIgnored private let video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path)
    @ObservationIgnored private var asset: AVAsset?
    @ObservationIgnored private var following: (clock: Any, rate: NSKeyValueObservation)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private let fetch = Fetch()

    var player: AVPlayer { video.player }
    var work: Double { video.workPer20ms }
    var gaps: Int { Int(video.gaps) }

    init(_ item: FileItem) { self.item = item }

    func open() async {
        guard !ready, !closed, !item.unreadable, item.source != nil else { return }
        problem = nil
        item.choice.apply(to: video)
        if following == nil { follow() }
        do {
            let found = try await item.recording(fetch)
            guard !closed else { return }
            asset = found
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                video.open(found) { error in if let error { done.resume(throwing: FileProblem(error, saving: false)) } else { done.resume() } }
            }
            guard !closed else { return }
            guard video.state != .silent else { throw FileProblem.noSound }
            let length = (try? await found.load(.duration).seconds) ?? 0
            guard !closed else { return }
            guard length.isFinite, length > 0 else { throw FileProblem.unreadable }
            item.learn(length: length, picture: video.saveExtension == "mov")
            ready = true
            limit()
            seek(item.start)
        } catch {
            guard !closed else { return }
            let reason = (error as? FileProblem) ?? .unreadable
            problem = reason.text
            // Only a fault of the file itself belongs to the file. A finished copy stays, and one that is being made finds out by itself.
            if reason.isFinal, !item.busy, item.state != .saved { item.fail(reason) }
        }
        show()
    }

    private func follow() {
        video.onState = { [weak self] _ in self?.show() }
        player.actionAtItemEnd = .pause
        let clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.follow(time.seconds) }
        }
        let rate = player.observe(\.timeControlStatus) { [weak self] _, _ in DispatchQueue.main.async { self?.show() } }
        following = (clock, rate)
        pause(on: AVAudioSession.interruptionNotification) { $0[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue }
        pause(on: AVAudioSession.routeChangeNotification) { $0[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue }
        pause(on: UIApplication.didEnterBackgroundNotification) { _ in true }
    }

    func close() {
        guard !closed else { return }
        closed = true
        fetch.cancel()
        settling?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        if let following { player.removeTimeObserver(following.clock) }
        following = nil
        video.close()
    }

    private func pause(on name: Notification.Name, when: @escaping ([AnyHashable: Any]) -> Bool) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let stops = when(note.userInfo ?? [:])
            MainActor.assumeIsolated { if stops { self?.pause() } }
        })
    }

    private func show() {
        guard !closed else { return }
        let runs = player.timeControlStatus != .paused
        if playing != runs { playing = runs }
        let next: SoundState = !ready ? .waiting : video.state == .failed ? .unfiltered : !video.isOn ? .off : !runs ? .idle
            : player.timeControlStatus != .playing || video.state == .ready ? .waiting : SoundState(video.state)
        if sound != next { sound = next }
    }

    private func follow(_ time: Double) {
        guard ready, playing, !seeking, time.isFinite else { return }
        position = min(max(time, item.start), item.end)
    }

    func togglePlay() {
        guard ready else { return }
        guard player.timeControlStatus == .paused else { return pause() }  // `playing` follows a moment later
        if position < item.start || position >= item.end - 0.1 { seek(item.start) }
        player.play()
    }
    func pause() { player.pause() }

    func seek(_ time: Double) {
        guard ready, !closed else { return }
        position = min(max(time, item.start), item.end)
        // Dragging asks more often than the player can follow. Only the last place counts.
        wanted = position
        guard !seeking else { return }
        seeking = true
        step()
    }
    private func step() {
        guard let place = wanted, !closed else { seeking = false; return }
        wanted = nil
        player.seek(to: CMTime(place: place), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.step() }
        }
    }

    /// The original or the filtered sound, at the same place.
    func hear(original next: Bool) {
        guard ready, sound != .unfiltered, next != original else { return }
        original = next
        video.isOn = !next
        show()
    }

    /// A new choice for the file. Its preview follows at once.
    func choose(_ change: (inout FileChoice) -> Void) {
        var next = item.choice
        change(&next)
        guard next != item.choice, !item.busy else { return }
        let same = next.sounds(like: item.choice)
        item.choose(next)
        if !same { next.apply(to: video) }
        settle()
    }

    private func limit() {
        player.currentItem?.forwardPlaybackEndTime = item.whole ? .invalid : CMTime(place: item.end)
    }
    func trim(start: Double, end: Double) {
        let before = (item.start, item.end)
        item.trim(start: start, end: end)
        guard before != (item.start, item.end) else { return }
        limit()
        if item.start != before.0 { pause(); seek(item.start) } else if position > item.end { seek(item.end) }
        settle()
    }
    /// Shows the start that will really be used when the picture is kept.
    private func settle() {
        settling?.cancel()
        guard item.savesVideo, !item.whole, item.start > 0, let asset else { return }
        settling = Task {
            try? await Task.sleep(for: .milliseconds(300))  // while the slider moves
            guard !Task.isCancelled else { return }
            let start = await PictureCut.before(item.start, in: asset)
            guard !Task.isCancelled, !item.busy, start < item.start else { return }
            item.settle(start: start)
            seek(start)
        }
    }
    /// One step with VoiceOver. A step of a second could end at the same picture again, so the start
    /// moves at least to the next place where the picture can be cut.
    func stepStart(forward: Bool) {
        guard !item.busy, let asset else { return }
        let next = forward ? floor(item.start) + 1 : max(0, ceil(item.start) - 1), from = item.start
        guard item.savesVideo else {
            if next <= item.end - 1 { trim(start: next, end: item.end) }
            return
        }
        settling?.cancel()
        settling = Task {
            var place = await PictureCut.before(next, in: asset)
            if forward, place <= from + 0.01 { place = await PictureCut.after(from, in: asset) ?? from }
            guard !Task.isCancelled, item.start == from, place != from, place <= item.end - 1 else { return }
            trim(start: place, end: item.end)
        }
    }
}
