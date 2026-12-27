import SwiftUI

struct PowerCard: View {
    @Environment(AudioModel.self) private var audio
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @Environment(\.sukutReduceTransparency) private var solid
    @State private var choosingSource = false
    let compact: Bool

    var body: some View {
        let phase = audio.phase
        let active = phase.running || phase == .starting
        let action = phase == .sourceMissing ? L("Audio", "Choose Source") : audio.powerTitle
        let tint = audio.mode.color(scheme, power: true)
        let diameter: CGFloat = compact ? 86 : 114
        let motion = preferences.animations && !reduceMotion
        let settings = WaveSettings(audio: audio, scheme: scheme, contrast: contrast, motion: motion)
        Card(tint: tint, padding: 0) {
            ZStack {
                if !solid && contrast == .standard { WaveGrid(tint: tint) }
                VStack(spacing: compact ? 12 : 18) {
                    ZStack {
                        WaveView(settings: settings).allowsHitTesting(false).accessibilityHidden(true)
                        if !solid {
                            Circle().fill(RadialGradient(colors: [tint.opacity(0.20), tint.opacity(0)],
                                center: .center, startRadius: diameter * 0.42, endRadius: diameter * 0.88))
                                .frame(width: diameter * 1.8, height: diameter * 1.8)
                            Circle().fill(tint.opacity(0.08)).frame(width: diameter + 28, height: diameter + 28)
                            Circle().fill(tint.opacity(0.13)).frame(width: diameter + 13, height: diameter + 13)
                                .shadow(color: tint.opacity(0.28), radius: 14)
                        }
                        Button {
                            if phase == .sourceMissing { choosingSource = true }
                            else { audio.toggle() }
                        } label: {
                            ZStack {
                                Circle().fill(active ? tint : Color(nsColor: .controlBackgroundColor))
                                Circle().strokeBorder(tint, lineWidth: contrast == .increased ? 3 : 1.8)
                                if active {
                                    Pillars(settings: settings).frame(width: diameter * 0.52, height: diameter * 0.5)
                                } else {
                                    Image(systemName: phase == .sourceMissing ? "macwindow" : audio.canStop ? "stop.fill" : "power")
                                        .font(.system(size: diameter * 0.35, weight: .medium))
                                        .foregroundStyle(tint)
                                }
                            }.frame(width: diameter, height: diameter)
                        }
                        .buttonStyle(QuietButtonStyle(circular: true)).disabled(phase == .stopping)
                        .popover(isPresented: $choosingSource) { RoutePicker(kind: .source) }
                        .help(action)
                        .accessibilityLabel(action).accessibilityValue(phase.title)
                        .accessibilityHint(audio.mode.title)
                    }.frame(height: diameter)
                    Text(phase.title).font(.system(size: compact ? 15 : 17, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .frame(height: compact ? 166 : 222)
            .animation(motion ? .easeInOut(duration: 0.28) : nil, value: audio.mode)
        }
    }

}

struct WaveGrid: View {
    let tint: Color
    var body: some View {
        Canvas { context, size in
            var grid = Path()
            for x in stride(from: size.width.truncatingRemainder(dividingBy: 48)/2, to: size.width, by: 24) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: size.height.truncatingRemainder(dividingBy: 48)/2, to: size.height, by: 24) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(tint.opacity(0.065)), lineWidth: 0.55)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
