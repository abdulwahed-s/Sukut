import SwiftUI

struct SeenMark: View {
    static let marks = ["soft", "wave", "wordmark", "gold", "blue", "pulse"]
    static let colors = [0x000000, 0x2B2E33, 0x0E2238, 0x0F3B2E, 0x4A1420, 0x2E1A47, 0x0E9F8E, 0xE0662B, 0xC2185B]
    @Environment(Preferences.self) private var preferences
    var size: CGFloat = 26

    static func mark(_ index: Int) -> NSImage {
        guard let url = Bundle.main.url(forResource: marks[index], withExtension: "png", subdirectory: "marks"),
              let image = NSImage(contentsOf: url) else { return NSImage() }
        return image
    }
    static func icon(design: Int, shade: Int) -> NSImage {
        let artwork = mark(design)
        return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            Theme.rgb(colors[shade]).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 57.6, yRadius: 57.6).fill()
            let scale = 184 / max(1, max(artwork.size.width, artwork.size.height))
            let w = artwork.size.width * scale, h = artwork.size.height * scale
            artwork.draw(in: NSRect(x: 128 - w/2, y: 128 - h/2, width: w, height: h))
            return true
        }
    }
    var body: some View {
        Image(nsImage: Self.icon(design: preferences.design, shade: preferences.shade)).resizable().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// A still illustration, independent of the current audio session.
private extension WaveSettings {
    init(artwork scheme: ColorScheme, contrast: ColorSchemeContrast) {
        mode = .musicFilter
        phase = .on
        levels = [1, 0.83, 0.68]
        dark = scheme == .dark
        self.contrast = contrast == .increased
        motion = false
    }
}

struct WaveHero: View {
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutReduceTransparency) private var solid
    var small = false

    var body: some View {
        let compact = small || preferences.compact
        let tint = AudioMode.musicFilter.color(scheme)
        Card(tint: tint, padding: 0) {
            ZStack {
                if !solid && contrast == .standard { WaveGrid(tint: tint) }
                WaveView(settings: WaveSettings(artwork: scheme, contrast: contrast))
                SeenMark(size: compact ? 50 : 68)
            }.frame(height: compact ? 78 : 112)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
