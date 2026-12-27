import SwiftUI
import QuartzCore

/// The three bands describe the chosen gains. No audio samples cross this boundary.
struct WaveSettings: Equatable {
    let mode: AudioMode
    let phase: AudioPhase
    let levels: [Double]
    let dark: Bool
    let contrast: Bool
    let motion: Bool

    @MainActor init(audio: AudioModel, scheme: ColorScheme, contrast: ColorSchemeContrast, motion: Bool,
                    phase: AudioPhase? = nil) {
        mode = audio.mode
        self.phase = phase ?? audio.phase
        dark = scheme == .dark
        self.contrast = contrast == .increased
        self.motion = motion
        func unit(_ db: Int) -> Double { db <= -21 ? 0 : Double(db + 21) / 31 }
        switch audio.mode {
        case .musicFilter: levels = [1, 0.83, 0.68]
        case .strict: levels = [0.46, 0.34, 0.38]
        case .customMix:
            levels = audio.advanced ? [unit(audio.voice), unit(audio.music), unit(audio.ambience)]
                                    : [0.7, 0.4, unit(audio.background)]
        }
    }
    var mix: Double { 0.24 * levels[0] + 0.32 * levels[1] + 0.44 * levels[2] }
}

struct WaveView: NSViewRepresentable {
    let settings: WaveSettings
    func makeNSView(context: Context) -> WaveLayerView { WaveLayerView() }
    func updateNSView(_ view: WaveLayerView, context: Context) { view.configure(settings) }
}

/// Only build paths on layout, visibility or settings changes. Core Animation interpolates
/// equal-length paths in the render server, with no application display link or timers.
class ArtworkView: NSView {
    var settings: WaveSettings?
    private var drawing = false
    private(set) var animating = false
    private var preparedDark: Bool?
    private var lastSize = CGSize.zero
    private weak var observedClip: NSClipView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        if let window {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
                center.addObserver(self, selector: #selector(visibility(_:)), name: name, object: window)
            }
            observedClip = enclosingScrollView?.contentView
            if let clip = observedClip {
                clip.postsBoundsChangedNotifications = true
                center.addObserver(self, selector: #selector(visibility(_:)),
                                   name: NSView.boundsDidChangeNotification, object: clip)
            }
        } else { observedClip = nil }
        refresh()
    }

    @objc private func visibility(_ notification: Notification) {
        refresh(closing: notification.name == NSWindow.willCloseNotification)
    }
    override func viewDidHide() { super.viewDidHide(); refresh(closing: true) }
    override func viewDidUnhide() { super.viewDidUnhide(); refresh() }
    override func layout() { super.layout(); refresh() }
    func configure(_ next: WaveSettings) {
        guard settings != next else { return }
        let previous = settings
        settings = next
        refresh(changed: true, transition: previous != nil && previous?.motion == true)
    }
    private func refresh(changed: Bool = false, transition: Bool = false, closing: Bool = false) {
        let visible = !closing && window?.isVisible == true && window?.occlusionState.contains(.visible) == true &&
            window?.isMiniaturized == false && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
        guard changed || drawing != visible || lastSize != bounds.size else { return }
        let tween = drawing && transition && lastSize == bounds.size
        let resized = lastSize != bounds.size
        drawing = visible
        lastSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        animating = visible && settings?.motion == true
        if !visible { layer?.sublayers?.forEach { $0.removeAllAnimations() } }
        // Seed the backing store once for window snapshots before first exposure.
        guard let settings, !bounds.isEmpty, visible || resized || preparedDark != settings.dark else { return }
        preparedDark = settings.dark
        render(settings, tween: tween && animating)
    }
    func render(_ settings: WaveSettings, tween: Bool) {}

    func shape() -> CAShapeLayer {
        let item = CAShapeLayer()
        item.fillColor = nil
        item.lineCap = .round
        item.lineJoin = .round
        layer?.addSublayer(item)
        return item
    }

    func animate(_ layer: CAShapeLayer, paths: [CGPath], duration: Double, tween: Bool) {
        let old = layer.presentation()?.path ?? layer.path
        layer.removeAllAnimations()
        layer.path = paths[0]
        var delay = 0.0
        if tween, let old {
            let change = CABasicAnimation(keyPath: "path")
            change.fromValue = old
            change.toValue = paths[0]
            change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            delay = 0.28
            change.duration = delay
            layer.add(change, forKey: "transition")
        }
        guard paths.count > 1 else { return }
        let loop = CAKeyframeAnimation(keyPath: "path")
        loop.values = paths
        loop.duration = duration
        loop.repeatCount = .infinity
        loop.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        loop.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        layer.add(loop, forKey: "loop")
    }
}

final class WaveLayerView: ArtworkView {
    // Keep each fan on one layer. The render server moves six cached shapes
    // instead of interpolating thousands of vertices on every frame.
    private lazy var ribbons = (0..<3).map { _ in (threads: shape(), trace: shape()) }
    private let epoch = CACurrentMediaTime()

    override func render(_ s: WaveSettings, tween: Bool) {
        let active = s.phase == .on
        let density = s.mode == .strict ? 1.55 : s.mode == .customMix ? 1.12 + (1 - s.mix) * 0.24 : 1
        let mid = bounds.height * 0.5, radius = bounds.width * 0.5
        let drift = min(20, radius * 0.05)
        for (index, ribbon) in ribbons.enumerated() {
            let j = Double(index)
            let level = active ? s.levels[index] : 0
            let color = active ? Theme.rgb(s.mode.bands[index]) :
                NSColor(s.mode.color(s.dark ? .dark : .light, power: true))
            let target = s.contrast ? (s.dark ? NSColor.white : NSColor.black) : color
            let trace = CGMutablePath(), fan = CGMutablePath()
            // Keep path topology identical for every gain, density and phase.
            for n in 0...9 {
                let path = n == 0 ? trace : fan
                let v = Double(n) / 10
                for side in 0...1 {
                    let sign = side == 0 ? 1.0 : -1.0
                    for step in 0...96 {
                        let u = Double(step) / 96
                        let angle = u * density * (10.2 + 1.2 * j) + 2.18 * j
                            + Double(side) * 0.86 + v * (1.15 + 0.20 * j)
                        let envelope = pow(max(0, sin(.pi * u)), 1.4)
                        let displacement = sin(angle) * 0.83 + 0.17 * sin(angle * 1.64 + j)
                        let y = mid + sign * mid * 0.94 * level * (1 - v * 0.57) * envelope * displacement
                        let x = radius + sign * (radius + drift) * (u - 1)
                        let point = CGPoint(x: x, y: y)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
            }
            for band in [ribbon.threads, ribbon.trace] {
                let fine = band === ribbon.threads
                band.bounds = bounds.insetBy(dx: -drift - 1, dy: -1)
                band.position = CGPoint(x: bounds.midX, y: bounds.midY)
                band.shouldRasterize = active && animating
                band.rasterizationScale = window?.backingScaleFactor ?? 2
                let old = band.presentation()?.strokeColor ?? band.strokeColor
                band.strokeColor = target.cgColor
                band.lineWidth = fine ? 0.76 : (s.contrast ? 2.2 : 1.65 - j * 0.14)
                if fine {
                    band.opacity = active && !s.contrast && level > 0 ? (s.dark ? 0.14 : 0.18) : 0
                } else {
                    band.opacity = active ? (s.dark ? 0.93 : 0.89) : (index == 0 ? 0.40 : 0)
                }
                animate(band, paths: [fine ? fan : trace], duration: 0, tween: tween && active)
                if tween, let old, active {
                    let change = CABasicAnimation(keyPath: "strokeColor")
                    change.fromValue = old
                    change.duration = 0.28
                    band.add(change, forKey: "color")
                }
                guard active, animating, level > 0, band.opacity > 0 else { continue }
                let move = CABasicAnimation(keyPath: "transform.translation.x")
                move.fromValue = -drift
                move.toValue = drift
                move.duration = 4.8 - j * 0.65
                move.autoreverses = true
                move.repeatCount = .infinity
                move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                move.beginTime = band.convertTime(epoch - j * 2.5, from: nil)
                move.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
                band.add(move, forKey: "drift")
            }
        }
    }
}
