import SwiftUI

/// Sukut's colors and measures, the same as on Android.
enum Theme {
    static let radius: CGFloat = 28, small: CGFloat = 20, gap: CGFloat = 12, margin: CGFloat = 20

    static func rgb(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static func color(dark: Int, light: Int, strongDark: Int? = nil, strongLight: Int? = nil) -> UIColor {
        UIColor { traits in
            let strong = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark ? rgb(strong ? strongDark ?? dark : dark) : rgb(strong ? strongLight ?? light : light)
        }
    }
    static let page = color(dark: 0x000000, light: 0xFFFFFF)
    static let accent = color(dark: 0x80DCFF, light: 0x17649B, strongLight: 0x0C4A78)
}

extension Color {
    static let page = Color(uiColor: Theme.page)
    static let card = Color(uiColor: Theme.color(dark: 0x191919, light: 0xF5F5F5))
    static let inset = Color(uiColor: Theme.color(dark: 0x292929, light: 0xE6E6E6))
    static let line = Color(uiColor: Theme.color(dark: 0x383838, light: 0xDDDDDD, strongDark: 0x9A9A9A, strongLight: 0x6A6A6A))
    /// Secondary text. At least 4.5:1 on cards and on the page.
    static let detail = Color(uiColor: Theme.color(dark: 0xBEBEC4, light: 0x57575E, strongDark: 0xE4E4E8, strongLight: 0x2E2E33))
    /// Secondary text on a glass sheet, where a colorful video or page shines through.
    static let glassDetail = Color(uiColor: Theme.color(dark: 0xE4E4E8, light: 0x2E2E33))
    static let sukut = Color(uiColor: Theme.accent)
    /// Symbols and text on top of the accent and mode colors.
    static let ink = Color(uiColor: Theme.color(dark: 0x071923, light: 0xFFFFFF))
    static let caution = Color(uiColor: Theme.color(dark: 0xFFC76B, light: 0x7A4E00))
}

extension PageFilter.Mode {
    var uiColor: UIColor {
        switch self {
        case .music: Theme.accent
        case .custom: Theme.color(dark: 0x96E8C1, light: 0x116747, strongLight: 0x0A4A32)
        case .strict: Theme.color(dark: 0xC5ACFF, light: 0x5F4B9E, strongLight: 0x43307F)
        }
    }
    var color: Color { Color(uiColor: uiColor) }
}

/// A solid rounded card. Glass is only for controls that float above content.
struct Card<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color?
    var selected = false
    var radius = Theme.radius
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content.padding(padding)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.card)
                    .overlay { if selected, let tint { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint.opacity(0.17)) } }
            }
            .overlay {
                if selected || contrast == .increased {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(selected ? tint ?? .sukut : .line, lineWidth: selected ? (contrast == .increased ? 3 : 1.6) : 1)
                }
            }
            .contentShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

/// Small headings above groups, in capitals in English as on Android.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(arabic ? text : text.uppercased()).font(.footnote.weight(.semibold)).tracking(arabic ? 0 : 0.9)
            .foregroundStyle(Color.detail).padding(.horizontal, 8)
            .accessibilityLabel(text).accessibilityAddTraits(.isHeader)
    }
}

/// Dims and shrinks a little while pressed. Used for cards that are buttons.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !still ? 0.975 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// The main button of a page: full width in the accent color.
struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .foregroundStyle(enabled ? Color.ink : .detail).padding(.vertical, 16).padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 54)
            .background(enabled ? Color.sukut : .inset, in: .rect(cornerRadius: Theme.small, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// The faint grid behind Home.
struct HomeGrid: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if contrast != .increased {
            Canvas { context, size in
                var grid = Path()
                for x in stride(from: 14, to: size.width, by: 28) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
                for y in stride(from: 14, to: size.height, by: 28) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
                context.stroke(grid, with: .color(.primary.opacity(0.055)), lineWidth: 0.6)
            }
            .mask { LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom) }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

extension Color {
    /// The color for one appearance only. Glass turns light or dark with what lies under it, and would change
    /// the mark on a colored button without changing the button.
    func fixed(_ scheme: ColorScheme) -> Color {
        Color(uiColor: UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)))
    }
}
