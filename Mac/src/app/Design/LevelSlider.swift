import SwiftUI

func levelText(_ value: Int) -> String {
    if value <= -21 { return L("Audio", "Mute") }
    return isolated(value == 0 ? L("Audio", "0 dB") : L("Audio", "%+d dB", value))
}

struct LevelSlider: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var tint: Color = .accentColor
    var resetValue = 0

    var body: some View {
        let reading = levelText(value)
        let spoken = value <= -21 ? L("Audio", "Mute") : abs(value) == 1 ?
            L("Audio", "%d decibel", value) : L("Audio", "%d decibels", value)
        let label = HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(enabled ? tint : .secondary).frame(width: 18).accessibilityHidden(true)
            Text(title).frame(minWidth: 78, alignment: .leading).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
        }
        let level = Binding(get: { Double(value) }, set: { if enabled { value = Int($0.rounded()) } })
        let slider = Slider(value: level, in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text(title) }
            .labelsHidden().tint(enabled ? tint : .secondary).frame(minWidth: 80)
            .opacity(enabled ? 1 : 0.5).accessibilityValue(spoken)
            .keyboardControl()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                guard enabled else { return .ignored }
                guard !KeyboardUse.shared.revealingFocus else { return .handled }
                let up = key.key == .upArrow || key.key == (isArabic ? .leftArrow : .rightArrow)
                value = min(range.upperBound, max(range.lowerBound, value + (up ? 1 : -1)))
                return .handled
            }
        let number = Text(levelText(-20)).hidden()
            .frame(minWidth: 66)
            .overlay(alignment: .trailing) { Text(reading).fixedSize() }
            .monospacedDigit().fontWeight(.medium).fixedSize().accessibilityHidden(true)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { label.fixedSize(); slider; number }
            VStack(spacing: 4) {
                HStack { label; Spacer(); number }
                slider
            }
        }
        .foregroundStyle(enabled ? Color.primary : Color(nsColor: .disabledControlTextColor))
        .contextMenu {
            if enabled {
                Button(L("Audio", "Reset Level")) { value = resetValue }
                if range.contains(-21) { Button(L("Audio", "Mute")) { value = -21 } }
            }
        }
    }
}

struct MixSliders: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.colorScheme) private var scheme
    var small = false

    var body: some View {
        @Bindable var audio = audio
        let tint = AudioMode.customMix.color(scheme)
        VStack(spacing: small ? 7 : 10) {
            if audio.advanced {
                LevelSlider(title: L("Audio", "Voice"), symbol: "mic", value: $audio.voice, range: -21...10, tint: .blue)
                LevelSlider(title: L("Audio", "Music"), symbol: "music.note", value: $audio.music, range: -21...10, tint: .purple, resetValue: -20)
                LevelSlider(title: L("Audio", "Background"), symbol: "wind", value: $audio.ambience, range: -21...10, tint: tint)
            } else {
                LevelSlider(title: small ? L("Audio", "Background") : L("Audio", "Background Level"),
                            symbol: "wind", value: $audio.background, range: -20...10, tint: tint)
            }
        }
    }
}
