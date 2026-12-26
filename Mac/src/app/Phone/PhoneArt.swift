import SwiftUI

struct PhoneHeroArt: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutReduceTransparency) private var solid
    @Environment(\.sukutContrast) private var contrast
    let small: Bool

    var body: some View {
        let blue = AudioMode.musicFilter.color(scheme)
        let green = AudioMode.customMix.color(scheme)
        let height: CGFloat = small ? 80 : 132
        ZStack {
            if !solid && contrast == .standard {
                ForEach([1.0, 0.78, 0.56], id: \.self) { scale in
                    Circle().fill(blue.opacity(0.055)).overlay { Circle().stroke(blue.opacity(0.18)) }
                        .frame(width: height * scale)
                }
            }
            HStack(spacing: 0) {
                bars(blue, height)
                Spacer()
                bars(green, height)
            }
            ZStack {
                RoundedRectangle(cornerRadius: height * 0.115, style: .continuous)
                    .fill(Color(nsColor: Theme.rgb(0x102338)))
                    .strokeBorder(Color(nsColor: Theme.rgb(0x70C5FD)), lineWidth: 2)
                Capsule().fill(Color(nsColor: Theme.rgb(0x75CCFA)))
                    .frame(width: height * 0.13, height: 2.5).offset(y: -height * 0.34)
                SeenMark(size: height * 0.32)
            }.frame(width: height * 0.47, height: height * 0.84)
                .rotationEffect(.degrees(12))
        }.frame(width: height * 1.64, height: height).accessibilityHidden(true)
    }

    private func bars(_ color: Color, _ height: CGFloat) -> some View {
        HStack(spacing: height * 0.031) {
            ForEach([0.07, 0.17, 0.29, 0.21, 0.10], id: \.self) { ratio in
                Capsule().fill(color).frame(width: height * 0.031, height: height * ratio)
            }
        }
    }
}

struct GuideArt: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(PhoneModel.self) private var phone
    let step: Int
    let small: Bool

    var body: some View {
        let tint = AudioMode.musicFilter.color(scheme)
        let shape = RoundedRectangle(cornerRadius: small ? 16 : 24, style: .continuous)
        VStack(spacing: small ? 9 : 15) {
            Capsule().fill(.secondary).frame(width: 24, height: 3)
            Spacer(minLength: 0)
            if step <= 2 {
                Image(systemName: step == 1 ? "gearshape" : "cable.connector")
                    .font(.system(size: small ? 20 : 30)).foregroundStyle(tint)
                Capsule().fill(.quaternary).frame(height: 5)
                HStack(spacing: 6) {
                    if !small {
                        Text(step == 1 ? L("Phone", "Build number") : L("Phone", "USB debugging"))
                            .font(.callout.weight(.medium))
                    }
                    if step == 1 {
                        Text(verbatim: isolated("7×")).font(.headline).foregroundStyle(tint)
                    } else {
                        Capsule().fill(tint).frame(width: 30, height: 18)
                            .overlay(alignment: .trailing) {
                                Circle().fill(scheme == .light ? .white : .black).padding(3)
                            }
                    }
                }
                Capsule().fill(.quaternary).frame(height: 5)
            } else {
                SeenMark(size: small ? 35 : 56)
                if !small { Text(L("Core", "Sukut")).font(.headline) }
                Image(systemName: step == 3 ? "arrow.down.circle" : phone.ready ? "checkmark.circle.fill" : "bolt.circle")
                    .font(.system(size: small ? 22 : 30)).foregroundStyle(AudioMode.customMix.color(scheme))
            }
            Spacer(minLength: 0)
            Capsule().fill(.tertiary).frame(width: 44, height: 3)
        }
        .padding(.vertical, small ? 9 : 13).padding(.horizontal, small ? 10 : 15)
        .frame(width: small ? 80 : 170, height: small ? 142 : 236)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.strokeBorder(contrast == .increased ? Color.primary : .secondary, lineWidth: 2))
        .accessibilityHidden(true)
    }
}
