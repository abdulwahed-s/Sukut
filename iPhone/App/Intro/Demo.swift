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
            let levels = Sukut.levels(next, background: Sukut.shared.background)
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
        if now >= Self.end { stage = .free; apply(Sukut.shared.mode); pause() }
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
    /// The mode was chosen below the demo.
    func follow(_ sukut: Sukut) { if stage == .free || playing { hear(sukut.mode) } }
    func level() { if mode == .custom { apply(.custom) } }
}

struct DemoCard: View {
    let demo: Demo
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let mode = demo.mode, tint = mode?.color ?? Color.detail
        Card(padding: 18) {
            VStack(spacing: 14) {
                ZStack {
                    Circle().fill(mode == nil ? Color.inset : tint)
                    if let mode { Pillars(mode: mode, background: Sukut.shared.background, state: !demo.playing ? .idle : demo.filtering ? .filtering : .waiting).frame(width: 54, height: 48).foregroundStyle(Color.ink) }
                    else { Image(systemName: "power").font(.system(size: 36, weight: .medium)).foregroundStyle(Color.detail) }
                }.frame(width: 100, height: 100).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(words.0).font(.title3.weight(.semibold)).accessibilityIdentifier("demo-words")
                    Text(words.1).font(.subheadline).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                }.multilineTextAlignment(.center).frame(minHeight: 66, alignment: .top).accessibilityElement(children: .combine)
                    .transaction { $0.animation = nil }  // two texts on top of each other can't be read
                let parts = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
                parts {
                    part(L("Voice", "الكلام"), "person.wave.2", true)
                    part(L("Music", "الموسيقى"), "music.note", mode == nil)
                    part(L("Background", "الخلفية"), "cloud.rain", mode != .strict)
                }
                Button(action: demo.press) {
                    Label(demo.playing || demo.waiting ? L("Pause", "إيقاف مؤقت") : demo.stage == .free ? L("Play again", "تشغيل مرة أخرى") : L("Play the demo", "شغّل العرض"), systemImage: demo.playing || demo.waiting ? "pause.fill" : "play.fill")
                }.buttonStyle(MainButtonStyle()).disabled(demo.failed).accessibilityIdentifier("demo-play")
                if demo.stage == .free {
                    Picker(L("Sound", "الصوت"), selection: Binding { demo.mode == nil } set: { demo.hear($0 ? nil : Sukut.shared.mode) }) {
                        Text(L("Without Sukut", "بدون سُكوت")).tag(true)
                        Text(L("With Sukut", "مع سُكوت")).tag(false)
                    }.pickerStyle(.segmented).disabled(demo.failed).accessibilityIdentifier("demo-compare")
                }
            }.frame(maxWidth: .infinity)
        }
        .animation(.easeInOut(duration: 0.25), value: mode).animation(.easeInOut(duration: 0.25), value: demo.stage)
        .onAppear { demo.prepare() }
    }

    private var words: (String, String) {
        if demo.failed { return (L("The demo can’t play now", "يتعذّر تشغيل العرض الآن"), L("Sukut couldn’t prepare the sound.", "تعذّر على سُكوت تجهيز الصوت.")) }
        if demo.stage == .ready { return (L("Turn your sound on", "ارفع الصوت قليلًا"), L("Hear a recording with Sukut and without it.", "اسمع تسجيلًا مع سُكوت وبدونه.")) }
        switch demo.mode {
        case nil: return (L("Without Sukut", "بدون سُكوت"), L("The music plays over the voice.", "الموسيقى تعلو على الكلام."))
        case .music: return (PageFilter.Mode.music.title, L("Removes the music. Keeps the voice and the background.", "يزيل الموسيقى، ويبقي الكلام والخلفية."))
        case .custom: return (PageFilter.Mode.custom.title, L("Choose how much of the background you hear.", "اختر مقدار ما تسمعه من الخلفية."))
        case .strict: return (PageFilter.Mode.strict.title, L("Removes the background too. Only the voice stays.", "يزيل الخلفية أيضًا، ويبقى الكلام وحده."))
        }
    }

    /// What is heard now. A part that Sukut removes is struck out.
    private func part(_ name: String, _ symbol: String, _ heard: Bool) -> some View {
        Label { Text(name).strikethrough(!heard).lineLimit(1).minimumScaleFactor(0.7) } icon: { Image(systemName: symbol) }
            .labelStyle(TightLabel()).font(.footnote.weight(.semibold)).foregroundStyle(heard ? Color.primary : .detail).opacity(heard ? 1 : 0.6)
            .padding(.vertical, 9).padding(.horizontal, 2).frame(maxWidth: .infinity).background(Color.inset, in: .rect(cornerRadius: 12, style: .continuous))
            .accessibilityElement().accessibilityLabel(heard ? name : L("\(name), removed", "\(name)، أُزيلت"))
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon; configuration.title } }
}
