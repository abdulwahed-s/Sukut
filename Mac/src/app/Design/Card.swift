import SwiftUI

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutDifferentiate) private var differentiate
    @Environment(\.sukutReduceTransparency) private var solid
    @Environment(Preferences.self) private var preferences: Preferences?
    var tint: Color?
    var selected: Bool
    var padding: CGFloat
    @ViewBuilder var content: () -> Content

    init(tint: Color? = nil, selected: Bool = false, padding: CGFloat = 16,
         @ViewBuilder content: @escaping () -> Content) {
        self.tint = tint
        self.selected = selected
        self.padding = padding
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        let border = selected ? (differentiate ? Color.primary : tint ?? .accentColor) : Color.primary.opacity(contrast == .increased ? 0.52 : 0.10)
        content().padding(preferences?.compact == true ? min(12, padding) : padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(scheme == .light ? Color.white : Color(nsColor: .controlBackgroundColor))
                if !solid, let tint { shape.fill(tint.opacity(selected ? 0.085 : 0.05)) }
            }
            .overlay { shape.strokeBorder(border, lineWidth: selected ? (contrast == .increased || differentiate ? 3 : 1.6) : 0.8) }
            .clipShape(shape)
    }
}

struct PageColumn<Content: View>: View {
    @Environment(Preferences.self) private var preferences
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: preferences.compact ? 10 : Theme.gap, content: content)
                .frame(maxWidth: 840, alignment: .leading)
                .padding(preferences.compact ? 16 : Theme.margin)
                .frame(maxWidth: .infinity)
        }
        .transaction {
            if !preferences.animations || reduceMotion {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
    }
}

struct QuietButtonStyle: PrimitiveButtonStyle {
    var circular = false
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(SurfaceStyle(circular: circular))
            .keyboardControl(circular: circular) { configuration.trigger() }
    }
    private struct SurfaceStyle: ButtonStyle {
        let circular: Bool
        func makeBody(configuration: Configuration) -> some View {
            Surface(configuration: configuration, circular: circular)
        }
    }
    private struct Surface: View {
        var configuration: ButtonStyleConfiguration
        let circular: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: circular ? 500 : Theme.radius, style: .continuous)
            configuration.label
                .overlay { shape.fill(.primary.opacity(configuration.isPressed ? 0.105 : hover && enabled ? 0.045 : 0)) }
                .contentShape(shape)
                .onHover { hover = $0 }
        }
    }
}
