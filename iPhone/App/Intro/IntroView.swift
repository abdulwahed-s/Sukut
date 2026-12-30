import SwiftUI

/// What the person did in the tour. Nothing here changes Sukut itself before the tour ends.
@MainActor @Observable final class Tour {
    static let count = 6, standard: Set<String> = ["youtube", "instagram", "tiktok"]
    /// On the first visit the picked apps become Home. Later they are only added to it.
    let first: Bool
    var step: Int { didSet { world.step = step } }
    var on = false { didSet { world.on = on } }
    var musicGone = false { didSet { world.musicGone = musicGone } }
    var filmClean = false { didSet { world.filmClean = filmClean } }
    var popped: Set<Int> = []
    var picked: Set<String>
    /// Tried here only. The real mode stays.
    var mode = PageFilter.Mode.music { didSet { follow() } }
    var background = -10 { didSet { follow() } }
    var formed = false
    var leaving = false
    var demo = Demo()
    @ObservationIgnored let world = TourWorld()

    init(step: Int, first: Bool) {
        self.first = first
        self.step = step
        picked = first ? Self.standard : []
        world.step = step
        on = step > 0
        world.on = on
        world.lit = { [weak self] in MainActor.assumeIsolated { self?.light() } }
        world.formed = { [weak self] in MainActor.assumeIsolated { self?.formed = true } }
    }
    func has(_ app: Site) -> Bool { !first && Sites.shared.has(app) }
    private func follow() { demo.choose(mode, background: background); show() }
    /// The picture follows what is heard. While nothing plays it follows the choice.
    func show() { world.mode = demo.playing ? demo.mode : mode; world.background = background }

    // MARK: What the hands can do. None of it is needed to go on.

    @ObservationIgnored var space = TourSpace(size: CGSize(width: 393, height: 852), top: 59, bottom: 34)
    func light() {
        guard !on else { return }
        on = true
        world.ring(space.letter, TourWorld.blue, 1.4)
        world.burst(space.letter, TourWorld.blue, 46, 300)
    }
    func dropMusic() {
        guard !musicGone else { return }
        let from = space.source(.music)
        world.burst(CGPoint(x: from.x + world.musicPull.width, y: from.y + world.musicPull.height), TourWorld.pink, 34, 280)
        musicGone = true
        world.ring(space.orb, TourWorld.blue, 0.8)
    }
    static let adTones = [SIMD3<Double>(255, 199, 107), TourWorld.pink, TourWorld.blue, TourWorld.purple, TourWorld.green]
    func pop(_ i: Int) {
        guard popped.insert(i).inserted else { return }
        let tone = Self.adTones[i % 5]
        world.burst(space.ad(i), tone, 20, 240)
        world.ring(space.ad(i), tone, 0.28)
        if popped.count == TourSpace.ads.count { world.ring(space.orb, TourWorld.blue, 0.8) }
    }
    func arrived() { world.ring(space.orb, TourWorld.blue, 0.5); world.burst(space.orb, TourWorld.blue, 16, 170) }

    /// "Continue" plays what was not played yet, while the next page already appears. Nobody waits for it.
    func finishPage() {
        switch step {
        case 0: light()
        case 1: dropMusic()
        case 4: for i in TourSpace.ads.indices { pop(i) }
        case 5: if !filmClean { filmClean = true; world.burst(space.orb, TourWorld.pink, 30, 260) }
        default: break
        }
    }
    /// A page begins fresh when the person comes back to it.
    func begin(_ next: Int) {
        demo.close()
        demo = Demo()
        world.musicPull = .zero
        switch next {
        case 0: on = false
        case 1: musicGone = false
        case 2: mode = .music; background = -10
        case 4: popped = []
        case 5: filmClean = false
        default: break
        }
        if next > 0 { on = true }
        step = next
        show()
    }
    /// The standard apps go to Home also when the tour was skipped.
    func keep() { Sites.shared.pick(picked, first: first) }
}

/// The tour: six short pages, always dark. "Continue" is in the same place on each of them and always works.
/// Holding, throwing, popping and pulling are there to play with.
struct IntroView: View {
    let done: () -> Void
    @State private var tour: Tour
    @AccessibilityFocusState private var reading: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height

    init(step: Int = 0, first: Bool, done: @escaping () -> Void) {
        self.done = done
        _tour = State(initialValue: Tour(step: step, first: first))
    }

    var body: some View {
        GeometryReader { frame in
            let space = TourSpace(size: CGSize(width: frame.size.width, height: frame.size.height + frame.safeAreaInsets.top + frame.safeAreaInsets.bottom), top: frame.safeAreaInsets.top, bottom: frame.safeAreaInsets.bottom)
            // The largest texts and a phone held sideways get a page that scrolls, with the same words and choices.
            if type >= .xxxLarge || height == .compact { plain } else { stage(space).ignoresSafeArea() }
        }
        .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.sukut).environment(\.colorScheme, .dark)
        .onChange(of: tour.demo.mode) { tour.show() }.onChange(of: tour.demo.playing) { tour.show() }
        .onChange(of: tour.step, initial: true) { if tour.step == 2 { tour.demo.prepare() }; reading = true }
        .onDisappear { tour.demo.close() }
        .accessibilityAction(.escape) { if tour.step > 0 { back() } }
    }

    private func stage(_ space: TourSpace) -> some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(paused: still)) { time in
                Canvas { g, _ in tour.world.still = still; tour.world.draw(&g, space, time.date) }
            }
            // With Reduce Motion nothing runs, so every change draws the picture again.
            .id(still ? "\(tour.step) \(tour.on) \(tour.mode) \(tour.background) \(tour.musicGone) \(tour.filmClean) \(String(describing: tour.demo.mode))" : "")
            .accessibilityHidden(true).allowsHitTesting(false)
            Group {
                if tour.step > 0 { Circle().stroke(.white.opacity(0.22), lineWidth: 2.5).frame(width: 74, height: 74).position(space.orb).transition(.opacity).accessibilityHidden(true) }
                words.padding(.horizontal, 24).frame(width: space.size.width).offset(y: tour.step == 0 ? space.letter.y + 96 : space.title)
                scene(space).id(tour.step).transition(.opacity)
                header.padding(.top, space.top + 4).padding(.horizontal, 10)
                forward.padding(.horizontal, 24).frame(width: space.size.width).offset(y: space.button)
            }.opacity(tour.leaving ? 0 : 1)
        }
        .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
        .onChange(of: space.size, initial: true) { tour.space = space }
        .animation(still ? .easeInOut(duration: 0.15) : .smooth(duration: 0.35), value: tour.step)
        .sensoryFeedback(.impact(weight: .medium), trigger: tour.on) { $1 }
        .sensoryFeedback(.impact(weight: .light), trigger: tour.popped.count) { $1 > $0 }
    }

    /// The same tour as a list, without the moving picture.
    private var plain: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 10)
            ScrollView {
                VStack(spacing: 24) {
                    if !type.isAccessibilitySize, tour.step != 3 { Seen().frame(width: 72).foregroundStyle(tour.step == 2 ? tour.mode.color : .sukut).accessibilityHidden(true) }
                    words
                    if tour.step == 2 { modes }
                    if tour.step == 3 {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 130 : 84), spacing: 10, alignment: .top)], spacing: 20) {
                            ForEach(Self.apps) { app in AppPick(app: app, tour: tour, named: true) }
                        }
                    }
                }.padding(24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize).id(tour.step).transition(.asymmetric(insertion: .opacity, removal: .identity)).accessibilityIdentifier("intro-page")
            forward.padding(.horizontal, 24).padding(.vertical, 8)
        }
    }

    // MARK: The parts of every page

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: back) { Image(systemName: "chevron.backward").font(.system(size: 18, weight: .semibold)).frame(width: 48, height: 48).contentShape(.rect) }
                .buttonStyle(.plain).opacity(tour.step > 0 ? 1 : 0).disabled(tour.step == 0).accessibilityHidden(tour.step == 0).accessibilityLabel(L("Back", "رجوع")).accessibilityIdentifier("intro-back")
            HStack(spacing: 5) {
                ForEach(0..<Tour.count, id: \.self) { i in Capsule().fill(.white.opacity(i <= tour.step ? 1 : 0.25)).frame(height: 3) }
            }.accessibilityElement().accessibilityLabel(L("Page \(tour.step + 1) of \(Tour.count)", "الصفحة \(tour.step + 1) من \(Tour.count)"))
            Button(action: skip) { Text(L("Skip", "تخطّي")).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).frame(minWidth: 48, minHeight: 48).contentShape(.rect) }
                .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityIdentifier("intro-skip")
        }
    }
    private var forward: some View {
        Button(action: next) { Text(tour.step == Tour.count - 1 ? L("Start", "ابدأ") : L("Continue", "متابعة")) }
            .buttonStyle(MainButtonStyle()).frame(maxWidth: 520).accessibilityIdentifier("intro-next")
    }
    private var words: some View {
        let (title, text, cue) = said
        return VStack(spacing: 9) {
            Text(title).font(.title.bold()).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader).accessibilityFocused($reading).accessibilityIdentifier("intro-title")
            Text(text).font(.body).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            if let cue, !voiceOver, type < .xxxLarge, height != .compact {
                Label(cue.1, systemImage: cue.0).font(.footnote.weight(.semibold)).foregroundStyle(Color.sukut).padding(.top, 2).transition(.opacity).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 440).frame(maxWidth: .infinity)
        .id(title).transition(still ? .asymmetric(insertion: .opacity, removal: .identity) : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .identity))  // two texts on top of each other can't be read
        .animation(.easeInOut(duration: 0.3), value: title)
    }

    /// Title, text and what the hands can play with here.
    private var said: (String, String, (String, String)?) {
        switch tour.step {
        case 0: tour.on ? (L("Sukut is on", "سُكوت يعمل"), L("Silence the music. Keep the voices.", "يُسكت الموسيقى ويُبقي الكلام."), nil)
            : (L("Sukut", "سُكوت"), L("Silence the music. Keep the voices.", "يُسكت الموسيقى ويُبقي الكلام."), tour.formed ? ("hand.tap", L("Hold the letter to switch it on", "اضغط مطوّلًا على الحرف لتشغيله")) : nil)
        case 1: (L("Music goes, voices stay", "تذهب الموسيقى ويبقى الكلام"), L("Some instruments may still be heard.", "قد يظلّ صوت بعض الآلات مسموعًا."), tour.musicGone ? nil : ("hand.draw", L("Throw the music away", "ارمِ الموسيقى بعيدًا")))
        case 2: listened
        case 3: (L("Choose your apps", "اختر تطبيقاتك"), L("iPhone lets Sukut filter only what you open inside it.", "لا يسمح الـ iPhone لسُكوت بترشيح إلا ما تفتحه داخله."), ("hand.tap", L("Tap to add or remove", "اضغط للإضافة أو الإزالة")))
        case 4: (L("Fewer ads", "إعلانات أقل"), L("Sukut blocks many of them. Some may still appear.", "يحجب سُكوت كثيرًا منها. قد يظهر بعضها."), tour.popped.count == TourSpace.ads.count ? nil : ("hand.tap", L("Pop them", "فرقعها")))
        default: (tour.filmClean ? L("A copy without music", "نسخة بلا موسيقى") : L("Your own videos too", "ومقاطعك أيضًا"), L("Your original stays as it was. No sound leaves this iPhone.", "يبقى ملفك الأصلي كما هو، ولا يغادر الصوت هذا الـ iPhone."), tour.filmClean ? nil : ("hand.draw", L("Pull it down into the letter", "اسحبه إلى الحرف")))
        }
    }
    private var listened: (String, String, (String, String)?) {
        if tour.demo.failed { return (tour.mode.title, L("The recording can’t play now. You can go on.", "يتعذّر تشغيل التسجيل الآن. يمكنك المتابعة."), nil) }
        let mode = tour.demo.playing ? tour.demo.mode : tour.mode
        return switch mode {
        case nil: (L("Without Sukut", "بدون سُكوت"), L("The music plays over the voice.", "الموسيقى تعلو على الكلام."), nil)
        case .music: (PageFilter.Mode.music.title, L("Music goes. Voices, rain and laughter stay.", "تذهب الموسيقى، ويبقى الكلام والمطر والضحك."), nil)
        case .custom: (PageFilter.Mode.custom.title, L("Music goes. You set how loud the rest is.", "تذهب الموسيقى، وتضبط أنت مستوى الباقي."), nil)
        case .strict: (PageFilter.Mode.strict.title, L("Only voices stay.", "يبقى الكلام فقط."), nil)
        }
    }

    // MARK: The pages

    static let apps = Sites.known.filter { !$0.isGallery }

    @ViewBuilder private func scene(_ space: TourSpace) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            switch tour.step {
            case 0:
                Color.clear.frame(width: 270, height: 200).contentShape(.rect)
                    // Without motion the picture rests and can't fill up, so a touch is enough.
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if tour.on { return }; if still { tour.light() } else if tour.formed { tour.world.held = true } }.onEnded { _ in tour.world.held = false })
                    .accessibilityElement().accessibilityLabel(L("Turn Sukut on", "تشغيل سُكوت")).accessibilityAddTraits(.isButton).accessibilityAction { tour.light() }.accessibilityHidden(tour.on).accessibilityIdentifier("tour-letter")
                    .position(space.letter)
            case 1:
                source(L("Voices", "الكلام"), "mic", TourWorld.blue, 84).modifier(Bob(0)).position(space.source(.voice))
                source(L("Rain", "المطر"), "wind", TourWorld.green, 84).modifier(Bob(1)).position(space.source(.rain))
                if !tour.musicGone {
                    Throwable(home: space.source(.music), test: { hypot($1.width, $1.height) > 420 || hypot($0.width, $0.height) > 150 }, moved: { tour.world.musicPull = $0 }, act: { tour.dropMusic() }) {
                        source(L("Music", "الموسيقى"), "music.note", TourWorld.pink, min(118, space.stage.height * 0.36))
                    }
                    .modifier(Bob(2)).position(space.source(.music)).transition(still ? .opacity : .asymmetric(insertion: .opacity, removal: .scale(scale: 1.5).combined(with: .opacity)))
                    .accessibilityElement(children: .ignore).accessibilityLabel(L("Throw the music away", "ارمِ الموسيقى بعيدًا")).accessibilityAddTraits(.isButton).accessibilityAction { tour.dropMusic() }.accessibilityIdentifier("tour-music")
                }
            case 2:
                modes.padding(.horizontal, 18).frame(width: space.size.width)
                    .frame(height: space.orb.y - 48 - space.stage.minY, alignment: .bottom).offset(y: space.stage.minY)
            case 3:
                ForEach(Array(Self.apps.enumerated()), id: \.element.id) { i, app in
                    let home = space.app(i)
                    Throwable(home: home, to: space.orb, test: { move, speed in
                        hypot(home.x + move.width - space.orb.x, home.y + move.height - space.orb.y) < 120 || (speed.height > 420 && speed.height > abs(speed.width) * 0.8)
                    }, act: { add(app) }) { AppPick(app: app, tour: tour, named: false) }
                        .modifier(Bob(i)).position(home)
                }
            case 4:
                ForEach(TourSpace.ads.indices, id: \.self) { i in
                    if !tour.popped.contains(i) {
                        let tone = Tour.adTones[i % 5], side = 100 * TourSpace.ads[i].2 * (space.short ? 0.84 : 1)
                        Button { withAnimation(.easeOut(duration: 0.14)) { tour.pop(i) } } label: {
                            Text(L("Ad", "إعلان")).font(.system(size: 16 * TourSpace.ads[i].2, weight: .semibold)).frame(width: side, height: side)
                                .background { Circle().fill(RadialGradient(colors: [.white.opacity(0.04), Color(tone).opacity(0.24)], center: .center, startRadius: side * 0.24, endRadius: side * 0.52)) }
                                .overlay { Circle().strokeBorder(Color(tone).opacity(0.75), lineWidth: 1.6) }.contentShape(.circle)
                        }
                        .buttonStyle(.plain).modifier(Bob(i)).position(space.ad(i)).transition(still ? .opacity : .asymmetric(insertion: .opacity, removal: .scale(scale: 1.35).combined(with: .opacity)))
                        .accessibilityLabel(L("Pop the ad", "فرقع الإعلان")).accessibilityIdentifier("tour-ad-\(i)")
                    }
                }
            default:
                Throwable(home: space.film, to: space.orb, test: { move, speed in move.height > 120 || (speed.height > 420 && speed.height > abs(speed.width) * 0.8) }, act: clean) {
                    Film(clean: tour.filmClean).frame(width: space.filmSize.width, height: space.filmSize.height)
                }
                .allowsHitTesting(!tour.filmClean).modifier(Bob(1)).position(space.film)
                .accessibilityElement(children: .ignore).accessibilityLabel(L("Filter this video", "ترشيح هذا المقطع")).accessibilityAddTraits(.isButton).accessibilityAction { clean() }.accessibilityIdentifier("tour-film")
            }
        }
    }

    private func source(_ name: String, _ symbol: String, _ tone: SIMD3<Double>, _ side: CGFloat) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: side * 0.25, weight: .medium)).foregroundStyle(Color(tone))
            Text(name).font(.system(size: max(12, side * 0.13), weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
        }
        .frame(width: side, height: side).background { Circle().fill(.black).overlay { Circle().fill(Color(tone).opacity(0.2)) } }
        .overlay { Circle().strokeBorder(Color(tone).opacity(0.7), lineWidth: 1.5) }.contentShape(.circle)
    }

    private var modes: some View {
        VStack(spacing: 12) {
            Button { tour.demo.press() } label: {
                let runs = tour.demo.playing || tour.demo.waiting
                Label(runs ? L("Stop", "إيقاف") : tour.demo.stage == .free ? L("Hear it again", "اسمعه مرة أخرى") : L("Hear the difference", "اسمع الفرق"), systemImage: runs ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 46).contentShape(.capsule)
            }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).disabled(tour.demo.failed).opacity(tour.demo.failed ? 0.4 : 1).accessibilityIdentifier("demo-play")
            ModePicker(heard: Binding { tour.demo.playing ? tour.demo.mode : tour.mode } set: { if let new = $0 { tour.mode = new } }, background: Binding { tour.background } set: { tour.background = $0 })
        }
    }

    // MARK: Doing and going on

    private func add(_ app: Site) {
        guard let name = app.known, !tour.has(app) else { return }
        withAnimation(.snappy) { _ = tour.picked.insert(name) }
        tour.arrived()
    }
    private func clean() {
        guard !tour.filmClean else { return }
        tour.world.burst(tour.space.orb, TourWorld.pink, 40, 260)
        tour.arrived()
        withAnimation(.snappy) { tour.filmClean = true }
    }
    private func next() {
        guard !tour.leaving else { return }
        tour.finishPage()
        if tour.step == Tour.count - 1 { return finish(flying: true) }
        withAnimation(still ? .easeInOut(duration: 0.15) : .smooth(duration: 0.35)) { tour.begin(tour.step + 1) }
    }
    private func back() {
        guard tour.step > 0, !tour.leaving else { return }
        withAnimation(still ? .easeInOut(duration: 0.15) : .smooth(duration: 0.35)) { tour.begin(tour.step - 1) }
    }
    private func skip() { if !tour.leaving { finish(flying: false) } }
    private func finish(flying: Bool) {
        tour.demo.close()
        tour.keep()
        guard flying, !still, type < .xxxLarge, height != .compact else { tour.leaving = true; return done() }
        // Through the letter, into Home.
        tour.world.ring(tour.space.orb, TourWorld.blue, 1.6)
        tour.world.flying = true
        withAnimation(.easeOut(duration: 0.2)) { tour.leaving = true }
        Task { try? await Task.sleep(for: .milliseconds(320)); done() }
    }
}

private extension Color {
    init(_ tone: SIMD3<Double>) { self.init(red: tone.x / 255, green: tone.y / 255, blue: tone.z / 255) }
}

/// An app that can be picked with a tap. A check mark says that it will be on Home.
private struct AppPick: View {
    let app: Site, tour: Tour
    let named: Bool
    var body: some View {
        let name = app.known ?? "", there = tour.has(app), picked = there || tour.picked.contains(name)
        Button { withAnimation(.snappy) { if picked { tour.picked.remove(name) } else { tour.picked.insert(name) } } } label: {
            VStack(spacing: 8) {
                AppLogo(site: app, side: 72).saturation(picked ? 1 : 0.55).opacity(picked ? 1 : 0.6)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: picked ? "checkmark.circle.fill" : "plus.circle.fill").font(.system(size: 25)).symbolRenderingMode(.palette)
                            .foregroundStyle(picked ? Color.ink : .white, picked ? Color.sukut : Color(white: 0.28)).contentTransition(.symbolEffect(.replace)).offset(x: 8, y: 8)
                    }
                if named { Text(app.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.center) }
            }.contentShape(.rect)
        }
        .buttonStyle(PressStyle()).disabled(there).sensoryFeedback(.selection, trigger: picked)
        .accessibilityElement(children: .ignore).accessibilityLabel(app.name).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(there ? L("On Home already", "موجود في الرئيسية") : "").accessibilityIdentifier("tour-app-" + name)
    }
}

/// A made-up video of a laughing child.
private struct Film: View {
    let clean: Bool
    var body: some View {
        GeometryReader { space in
            let w = space.size.width, h = space.size.height
            ZStack {
                LinearGradient(colors: [Color(uiColor: Theme.rgb(0xFFD9C2)), Color(uiColor: Theme.rgb(0xF5A08A))], startPoint: .top, endPoint: .bottom)
                UnevenRoundedRectangle(topLeadingRadius: w * 0.37, topTrailingRadius: w * 0.37).fill(Color(uiColor: Theme.rgb(0x4D8FAB))).frame(width: w * 0.76, height: h * 0.32).position(x: w / 2, y: h * 0.84)
                Circle().fill(Color(uiColor: Theme.rgb(0xA8684A))).frame(width: w * 0.42).position(x: w / 2, y: h * 0.47)
                Path { path in path.addArc(center: CGPoint(x: w / 2, y: h * 0.45), radius: w * 0.215, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false); path.closeSubpath() }.fill(Color(uiColor: Theme.rgb(0x2B1B16)))
                ForEach([-1.0, 1.0], id: \.self) { side in Circle().fill(.black.opacity(0.8)).frame(width: w * 0.045).position(x: w / 2 + side * w * 0.085, y: h * 0.485) }
                Path { path in path.addArc(center: CGPoint(x: w / 2, y: h * 0.52), radius: w * 0.085, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false); path.closeSubpath() }.fill(.white)
            }
        }
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay(alignment: .topTrailing) { if clean { Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).symbolRenderingMode(.palette).foregroundStyle(Color.ink, Color.sukut).padding(10).transition(.scale) } }
        .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
    }
}

/// A thing the finger can throw. With a target it flies there and comes back changed.
private struct Throwable<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let home: CGPoint
    var to: CGPoint?
    let test: (CGSize, CGSize) -> Bool
    var moved: (CGSize) -> Void = { _ in }
    let act: () -> Void
    @ViewBuilder var content: Content
    @State private var pull = CGSize.zero
    @State private var small = false

    var body: some View {
        content.scaleEffect(small ? 0.12 : 1).offset(pull)
            .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { pull = $0.translation; moved(pull) }
                .onEnded { move in
                    guard test(move.translation, move.velocity) else { return back() }
                    guard let to, !still else { act(); if to != nil { back() }; return }
                    withAnimation(.easeIn(duration: 0.26)) { pull = CGSize(width: to.x - home.x, height: to.y - home.y); small = true } completion: { act(); back() }
                })
            .simultaneousGesture(TapGesture().onEnded { if to == nil { act() } })
    }
    private func back() { withAnimation(still ? nil : .thrown) { pull = .zero; small = false }; moved(.zero) }
}

/// Things that wait to be touched float a little.
private struct Bob: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let place: Int
    init(_ place: Int) { self.place = place }
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { time in
            content.offset(y: still ? 0 : sin(time.date.timeIntervalSinceReferenceDate * 1.5 + Double(place) * 1.3) * 5)
        }
    }
}
