import AVFoundation
import SwiftUI

/// "Hear the difference": the engine itself filters a short recording of a voice with music and rain. First it
/// plays as it is, then with Music Filter, then with Strict, each at the moment the voice speaks of it.
/// It plays only when the person asks for it.
@MainActor @Observable final class Demo {
    enum Stage { case ready, telling, free }
    /// The second of the recording at which each part begins.
    static let filter = 2.15, strict = 9.85, end = 17.4

    private(set) var stage = Stage.ready
    private(set) var playing = false
    /// What is heard: a mode, or nothing for the sound as it was.
    private(set) var mode: PageFilter.Mode?
    /// The mode and level picked in the tour. They never touch the real ones.
    @ObservationIgnored var chosen = PageFilter.Mode.music
    @ObservationIgnored var background = -10
    private(set) var failed = false
    /// The engine really filters what is heard now.
    private(set) var filtering = false
    /// Play was pressed and the sound begins as soon as it is ready.
    private(set) var waiting = false
    @ObservationIgnored let video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path)
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var following: (clock: Any, rate: NSKeyValueObservation)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Opens the recording ahead, so the first tap plays at once.
    func prepare() {
        guard following == nil, !closed, let place = Bundle.main.url(forResource: "Example", withExtension: "m4a") else { return }
        video.onState = { [weak self] state in
            guard let self, !self.closed else { return }
            self.filtering = state == .filtering
            guard state == .failed else { return }
            self.failed = true
            self.pause()
            self.mode = nil  // nothing is removed now
        }
        let player = video.player
        player.actionAtItemEnd = .pause
        following = (player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.follow(time.seconds) }
        }, player.observe(\.timeControlStatus) { [weak self] _, _ in DispatchQueue.main.async { self?.changed() } })
        for name in [AVAudioSession.interruptionNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pause() } })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let lost = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if lost { self?.pause() } }
        })
        apply(nil)
        video.open(AVURLAsset(url: place, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])) { [weak self] error in
            guard let self, !self.closed else { return }
            self.ready = error == nil
            self.failed = error != nil
            if self.waiting { self.waiting = false; if self.ready { self.play() } }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        observers.forEach(NotificationCenter.default.removeObserver)
        if let following { video.player.removeTimeObserver(following.clock) }
        following = nil
        video.close()
    }

    private func apply(_ next: PageFilter.Mode?) {
        mode = next
        if let next {
            let levels = Sukut.levels(next, background: background)
            video.setLevels(voice: levels.voice, music: levels.music, background: levels.background)
        }
        if video.isOn != (next != nil) { video.isOn = next != nil }
    }

    /// The one button: the whole story from its first second, or a break.
    func press() {
        if runs || waiting { return pause() }
        stage = .telling
        apply(nil)
        play()
    }
    private func play() {
        guard ready else { waiting = !failed; return }
        video.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        video.player.play()
    }
    private func pause() {
        waiting = false
        video.player.pause()
    }
    /// `playing` follows a moment later, so taps ask the player itself.
    private var runs: Bool { video.player.timeControlStatus != .paused }
    private func changed() {
        let runs = runs
        guard playing != runs, !closed else { return }
        playing = runs
        // A story that is interrupted begins again from the start.
        if !runs, stage == .telling { stage = .ready; apply(nil) }
    }
    private func follow(_ now: Double) {
        guard stage == .telling, playing else { return }
        if now >= Self.end { stage = .free; apply(chosen); pause() }
        else if now >= Self.strict { if mode != .strict { apply(.strict) } }
        else if now >= Self.filter { if mode != .music { apply(.music) } }
    }

    /// After the story the person tries it alone: the original or a mode, at the same place.
    func hear(_ next: PageFilter.Mode?) {
        guard stage != .ready, ready, !failed else { return }
        stage = .free
        apply(next)
        if !runs { play() }
    }
    /// The tour's own mode or level was changed. While the recording plays, the change is heard at once.
    func choose(_ mode: PageFilter.Mode, background: Int) {
        let same = mode == chosen
        chosen = mode
        self.background = background
        if same { if self.mode == .custom { apply(.custom) } } else if stage == .free || playing { hear(mode) }
    }
}
