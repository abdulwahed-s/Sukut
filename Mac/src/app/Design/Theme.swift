import SwiftUI

enum Theme {
    static let radius: CGFloat = 15
    static let gap: CGFloat = 14
    static let margin: CGFloat = 24
    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension AudioMode {
    // Linux Style.cpp mode accents and HomePresentation.cs power control.
    func color(_ scheme: ColorScheme, power: Bool = false) -> Color {
        let dark = scheme == .dark
        let palette: [Int]
        if power {
            palette = dark ? [0x80DCFF, 0x96E8C1, 0xC5ACFF] : [0x155F89, 0x116747, 0x64439A]
        } else {
            palette = dark ? [0x81BDFF, 0x63DFB4, 0xC9A2FF] : [0x1464BA, 0x0B8062, 0x8446BF]
        }
        return Color(nsColor: Theme.rgb(palette[rawValue - 1]))
    }
    var bands: [Int] {
        switch self {
        case .musicFilter: [0x586FFF, 0x47DFFF, 0x55AAFF]
        case .customMix: [0x3485DC, 0x48DBAB, 0x23BDC1]
        case .strict: [0x766DFE, 0xE97FFF, 0x9983FF]
        }
    }
}

extension WindowBackground {
    // Bound every component, even for black, white and fully saturated picks.
    // Preblend in sRGB so the result is opaque regardless of the desktop.
    func surface(dark: Bool, contrast: ColorSchemeContrast) -> NSColor {
        guard tinted, contrast == .standard else { return .windowBackgroundColor }
        func channel(_ shift: Int) -> CGFloat {
            let unit = CGFloat((rgb >> shift) & 255) / 255
            return dark ? 0.075 + unit * 0.14 : 0.875 + unit * 0.125
        }
        return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }
}

// Exercise the same accessibility branches without changing macOS preferences.
extension EnvironmentValues {
    var sukutDifferentiate: Bool {
        #if SUKUT_PREVIEW
        if UserDefaults.standard.bool(forKey: "previewDifferentiate") { return true }
        #endif
        return accessibilityDifferentiateWithoutColor
    }
    var sukutContrast: ColorSchemeContrast {
        #if SUKUT_PREVIEW
        if UserDefaults.standard.bool(forKey: "previewContrast") { return .increased }
        #endif
        return colorSchemeContrast
    }
    var sukutReduceMotion: Bool {
        #if SUKUT_PREVIEW
        if UserDefaults.standard.bool(forKey: "previewReduceMotion") { return true }
        #endif
        return accessibilityReduceMotion
    }
    var sukutReduceTransparency: Bool {
        #if SUKUT_PREVIEW
        if UserDefaults.standard.bool(forKey: "previewSolid") { return true }
        #endif
        return accessibilityReduceTransparency
    }
}

#if SUKUT_PREVIEW
extension View {
    @ViewBuilder func previewTextSize() -> some View {
        if UserDefaults.standard.bool(forKey: "previewLargest") {
            self.dynamicTypeSize(.accessibility5).font(.system(size: 26))
        } else { self }
    }
}
#endif

// Opaque secondary text stays readable on both ends of the tint range.
// The stronger power palette also supplies foreground colors for mode text.
extension Color {
    static let detail = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return Theme.rgb(dark ? 0xC6C8CE : 0x50525A)
    })
}
