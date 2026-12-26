import SwiftUI

struct Pillars: NSViewRepresentable {
    let settings: WaveSettings
    func makeNSView(context: Context) -> PillarLayerView { PillarLayerView() }
    func updateNSView(_ view: PillarLayerView, context: Context) { view.configure(settings) }
}

final class PillarLayerView: ArtworkView {
    private lazy var bars = (0..<5).map { _ in shape() }
    override func render(_ s: WaveSettings, tween: Bool) {
        let heights: [Double]
        switch s.mode {
        case .musicFilter: heights = [0.38, 0.70, 1, 0.70, 0.38]
        case .strict: heights = [0.16, 0.34, 1, 0.34, 0.16]
        case .customMix:
            let edge = 0.19 + 0.49 * s.mix
            heights = [edge, 1, 0.59, 1, edge]
        }
        let frames = animating && s.phase == .starting ? 24 : 0
        for (i, bar) in bars.enumerated() {
            bar.lineWidth = bounds.width * 0.112
            bar.strokeColor = (s.dark ? Theme.rgb(0x071923) : NSColor.white).cgColor
            let x = bounds.midX + Double(i - 2) * bounds.width * 0.211
            let paths = (0...frames).map { frame -> CGPath in
                let p = CGMutablePath()
                let phase = Double(frame) * .pi / 24 + Double(i) * 0.75
                let level = s.phase != .starting ? heights[i] : 0.30 + 0.70 * abs(sin(phase))
                let half = max(0.2, (bounds.height * level - bar.lineWidth) / 2)
                p.move(to: CGPoint(x: x, y: bounds.midY - half))
                p.addLine(to: CGPoint(x: x, y: bounds.midY + half))
                return p
            }
            animate(bar, paths: paths, duration: 0.9, tween: tween)
        }
    }
}
