import SwiftUI

/// The large round button. A power symbol when Sukut is off, the س with sound waves when it is on.
struct PowerButton: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var still
    @Bindable var sukut: Sukut
    var state: SoundState
    var size: CGFloat = 148

    var body: some View {
        let tint = state.staysMuted ? Color.caution : sukut.mode.color
        Button { sukut.isOn.toggle() } label: {
            ZStack {
                Circle().fill(sukut.isOn ? tint : tint.opacity(0.12))
                Circle().strokeBorder(tint, lineWidth: contrast == .increased ? 3 : 1.6)
                SukutGlyph(state: sukut.isOn ? state : .off, sukut: sukut, size: size, waves: true)
                    .foregroundStyle(sukut.isOn ? Color.ink : tint)
                    .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.7))).id(sukut.isOn)
            }
            .frame(width: size, height: size).contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .animation(still ? .easeInOut(duration: 0.15) : .snappy(duration: 0.26), value: sukut.isOn)
        .animation(.easeInOut(duration: 0.26), value: sukut.mode)
        .sensoryFeedback(.impact(weight: .medium), trigger: sukut.isOn)
        .accessibilityLabel(L("Sukut", "سُكوت"))
        .accessibilityValue(sukut.isOn ? L("On", "يعمل") : L("Off", "متوقّف"))
        .accessibilityHint(sukut.isOn ? L("Brings back the original sound", "يعيد الصوت الأصلي") : L("Removes music from pages and videos", "يزيل الموسيقى من الصفحات ومقاطع الفيديو"))
        .accessibilityAddTraits(.isToggle)
    }
}

/// The first card on Home.
struct PowerCard: View {
    @Bindable var sukut: Sukut
    /// On a short screen the button is smaller, so that the modes and websites stay in view.
    var short = false
    var body: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                PowerButton(sukut: sukut, state: sukut.isOn ? .idle : .off, size: short ? 112 : 144).padding(.bottom, short ? 12 : 16)
                Text(sukut.isOn ? SoundState.idle.title : SoundState.off.title).font(.title2.weight(.semibold))
                Text(sukut.isOn ? sukut.summary : Sukut.offSummary)
                    .font(.subheadline).foregroundStyle(Color.detail).padding(.top, 6).contentTransition(.opacity)
            }
            .multilineTextAlignment(.center).padding(.top, short ? 18 : 24).padding(.bottom, short ? 16 : 22).padding(.horizontal, 18).frame(maxWidth: .infinity)
            .animation(.easeInOut(duration: 0.2), value: sukut.isOn)
        }
    }
}

/// Music Filter, Custom Mix and Strict. Custom Mix opens its background slider below the cards.
struct ModePicker: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .subheadline) private var icon = 25
    @Binding var mode: PageFilter.Mode
    @Binding var background: Int
    /// Home has a heading with the same words, which VoiceOver would otherwise say twice.
    var named = true

    init(mode: Binding<PageFilter.Mode>, background: Binding<Int>, named: Bool = true) { _mode = mode; _background = background; self.named = named }
    init(sukut: Sukut, named: Bool = true) {
        self.init(mode: Binding { sukut.mode } set: { sukut.mode = $0 }, background: Binding { sukut.background } set: { sukut.background = $0 }, named: named)
    }

    var body: some View {
        VStack(spacing: Theme.gap) {
            let large = type.isAccessibilitySize
            let layout = large ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(PageFilter.Mode.allCases) { one in
                    let selected = one == mode
                    Button { mode = one } label: {
                        Card(tint: one.color, selected: selected, radius: Theme.small + 2, padding: 0) {
                            let inner = large ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 9))
                            inner {
                                ModeIcon(mode: one, size: min(icon, 44)).foregroundStyle(selected ? one.color : .detail)
                                Text(one.title).font(.subheadline.weight(.semibold)).foregroundStyle(selected ? one.color : .primary)
                                    .multilineTextAlignment(large ? .leading : .center).lineLimit(large ? 3 : 2).minimumScaleFactor(0.8)
                            }
                            .padding(.vertical, 15).padding(.horizontal, large ? 20 : 5)
                            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: large ? nil : .infinity, alignment: large ? .leading : .center)
                        }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(one.title).accessibilityHint(one.detail).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.fixedSize(horizontal: false, vertical: true)
            if mode == .custom { BackgroundLevel(background: $background).transition(.opacity) }
        }
        .animation(still ? nil : .snappy(duration: 0.25), value: mode)
        .sensoryFeedback(.selection, trigger: mode)
        .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: named ? L("Audio mode", "وضع الصوت") : ""))
    }
}

/// Custom Mix's background, from −20 to +10 dB.
struct BackgroundLevel: View {
    @Binding var background: Int
    var body: some View {
        Card(radius: Theme.small + 2, padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Background level", "مستوى الخلفية")).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 12)
                    Text(decibels(background)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(PageFilter.Mode.custom.color)
                        .contentTransition(.numericText(value: Double(background)))
                }.accessibilityHidden(true)
                Slider(value: Binding(get: { Double(background) }, set: { background = Int($0.rounded()) }), in: -20...10, step: 1) {
                    Text(L("Background level", "مستوى الخلفية"))
                } minimumValueLabel: {
                    Image(systemName: "speaker.wave.1").foregroundStyle(Color.detail)
                } maximumValueLabel: {
                    Image(systemName: "speaker.wave.3").foregroundStyle(Color.detail)
                }
                .tint(PageFilter.Mode.custom.color)
                .accessibilityValue(spokenDecibels(background))
                .sensoryFeedback(.selection, trigger: background == 0)
            }
        }
    }
}
