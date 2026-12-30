import SwiftUI

/// Where everything in the tour is, for the drawing and for the things that can be touched.
struct TourSpace {
    let size: CGSize, top: CGFloat, bottom: CGFloat
    /// "Continue" keeps this place on every page.
    var button: CGFloat { size.height - max(bottom + 4, 18) - 54 }
    var orb: CGPoint { CGPoint(x: size.width / 2, y: button - 54) }
    var short: Bool { size.height < 720 }
    var title: CGFloat { top + (short ? 54 : 76) }
    /// The free area between the words and the letter.
    var stage: CGRect { let y = title + (short ? 112 : 126); return CGRect(x: 0, y: y, width: size.width, height: max(120, orb.y - 52 - y)) }
    var letter: CGPoint { CGPoint(x: size.width / 2, y: size.height * (short ? 0.35 : 0.4)) }
    func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size.width * x, y: stage.minY + stage.height * y) }

    enum Source: Int, CaseIterable { case voice, rain, music }
    func source(_ one: Source) -> CGPoint { one == .voice ? place(0.18, 0.36) : one == .rain ? place(0.82, 0.36) : place(0.5, 0.2) }
    static let apps: [(Double, Double)] = [(0.23, 0.16), (0.52, 0.09), (0.79, 0.2), (0.18, 0.52), (0.47, 0.46), (0.77, 0.6), (0.48, 0.83)]
    func app(_ i: Int) -> CGPoint { place(Self.apps[i].0, Self.apps[i].1) }
    static let ads: [(Double, Double, Double)] = [(0.21, 0.14, 1), (0.53, 0.09, 0.8), (0.81, 0.2, 1.1), (0.32, 0.47, 1.12), (0.68, 0.53, 0.92), (0.17, 0.84, 0.8), (0.83, 0.82, 0.85)]
    func ad(_ i: Int) -> CGPoint { place(Self.ads[i].0, Self.ads[i].1) }
    var film: CGPoint { place(0.5, 0.47) }
    var filmSize: CGSize { let h = min(228, stage.height * 0.72); return CGSize(width: h * 0.78, height: h) }
}

/// The moving picture behind the tour: sound becomes the letter س, ribbons of sound run into it, and what is thrown bursts.
final class TourWorld {
    typealias Tone = SIMD3<Double>
    static let blue = Tone(128, 220, 255), green = Tone(150, 232, 193), purple = Tone(197, 172, 255), pink = Tone(255, 122, 154), gray = Tone(150, 152, 160)
    static func tone(_ mode: PageFilter.Mode) -> Tone { mode == .music ? blue : mode == .custom ? green : purple }

    // What the pages tell it.
    var step = 0 { didSet { if step != oldValue { life = 0 } } }
    var on = false
    var holding = 0.0, held = false
    var mode: PageFilter.Mode? = .music
    var background = -10
    var musicGone = false, filmClean = false
    var musicPull = CGSize.zero
    var still = false
    var flying = false
    /// The letter has come together, and the hold is complete.
    var formed: () -> Void = {}, lit: () -> Void = {}

    private var last: Date?, time = 0.0, life = 0.0, born = 0.0, form = 0.0, solid = 0.0, cut = 1.0, told = false
    private var at: CGPoint?, width = 210.0, color = TourWorld.gray
    private var music = 1.0, rain = 0.7, tunes = 1.0
    /// Custom Mix needs room for its level below the picture.
    private var tall = 0.74

    private struct Dot { let a, b, u, k, d: Double, line: Int }
    /// Points inside the letter, sorted so that the lines pour into it in order.
    private lazy var dots: [Dot] = {
        let box = CGRect(x: 0, y: 0, width: 214, height: 105), shape = Seen.shape.path(in: box)
        var found: [CGPoint] = []
        while found.count < 820 {
            let p = CGPoint(x: .random(in: 0...214), y: .random(in: 0...105))
            if shape.contains(p) { found.append(p) }
        }
        return found.sorted { $0.x < $1.x }.enumerated().map { i, p in
            Dot(a: p.x / 214 - 0.5, b: (p.y - 52.5) / 214, u: (Double(i) + .random(in: 0...30)) / 850, k: .random(in: 0...1), d: .random(in: -1...1), line: i % 5)
        }
    }()
    private struct Bit { var p: CGPoint, v: CGVector, t = 0.0; let z: Double, tone: Tone }
    private struct Ring { let p: CGPoint, tone: Tone, z: Double; var t = 0.0 }
    private var bits: [Bit] = [], rings: [Ring] = []
    private var drops: [(x: Double, y: Double, v: Double, k: Double)] = (0..<90).map { _ in (.random(in: 0...1), .random(in: 0...1), .random(in: 0.95...1.45), .random(in: 0...1)) }
    private let notes: [(k: Double, d: Double)] = (0..<9).map { (.random(in: 0...1), $0 % 2 == 0 ? -1 : 1) }

    func burst(_ p: CGPoint, _ tone: Tone, _ count: Int = 26, _ speed: Double = 230) {
        guard !still else { return }
        for _ in 0..<count {
            let a = Double.random(in: 0...(2 * .pi)), s = speed * .random(in: 0.3...1.3)
            bits.append(Bit(p: p, v: CGVector(dx: cos(a) * s, dy: sin(a) * s), z: .random(in: 1.2...3.6), tone: tone))
        }
    }
    func ring(_ p: CGPoint, _ tone: Tone, _ z: Double = 1) { if !still { rings.append(Ring(p: p, tone: tone, z: z)) } }

    // MARK: Drawing

    private func shade(_ tone: Tone, _ a: Double) -> GraphicsContext.Shading { .color(red: tone.x / 255, green: tone.y / 255, blue: tone.z / 255, opacity: max(0, min(1, a))) }
    private func soft(_ x: Double) -> Double { let x = max(0, min(1, x)); return x * x * (3 - 2 * x) }
    private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

    func draw(_ g: inout GraphicsContext, _ space: TourSpace, _ now: Date) {
        let dt = min(0.05, max(0, last.map { now.timeIntervalSince($0) } ?? 0.016)), k = still ? 1 : 1 - exp(-dt * 6)
        last = now
        if !still { time += dt }
        life += dt
        born += dt
        if step == 0 {
            if life > 0.9 || still || on { form = still ? 1 : min(1, form + dt / (on ? 0.35 : 1.5)) }
            if form >= 1, !told { told = true; DispatchQueue.main.async { self.formed() } }
            let before = holding
            holding = held ? min(1, holding + dt / 0.9) : max(0, holding - dt * 2.4)
            if held, holding >= 1, before < 1 { held = false; DispatchQueue.main.async { self.lit() } }
        } else { form = still ? 1 : min(1, form + dt / 0.35); holding = 0 }
        solid = still ? 1 : max(0, min(1, solid + (form >= 1 ? dt * 2.6 : -dt * 4)))
        let goal = step == 0 ? space.letter : space.orb, wide = step == 0 ? 210 * (1 + holding * 0.1) : 46
        var p = at ?? goal
        if flying { width *= 1 + dt * 6 } else {
            p.x = mix(p.x, goal.x, k); p.y = mix(p.y, goal.y, k)
            width = mix(width, wide, k)
        }
        at = p
        cut = mix(cut, on ? 0 : 1 - holding, k)
        let own = step == 2 ? mode.map(Self.tone) ?? Self.gray : Self.blue
        color += ((on ? own : Self.gray + (Self.blue - Self.gray) * holding) - color) * k
        music = mix(music, step == 1 && musicGone ? 0 : 1, k * 0.8)
        tall = mix(tall, mode == .custom ? 0.5 : 0.74, k)
        rain = mix(rain, mode == nil || mode == .music ? 0.72 : mode == .custom ? Double(background + 20) / 30 : 0, k)
        tunes = mix(tunes, (step == 2 ? mode == nil || (life < 0.9 && !still) : step == 5 ? !filmClean : true) ? 1 : 0, k * 0.8)

        // A soft light behind the letter or the person.
        let size = space.size, light = step == 0 ? space.letter : step == 2 ? space.place(0.5, 0.35) : space.orb
        g.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(colors: [Color(red: color.x / 255, green: color.y / 255, blue: color.z / 255, opacity: on ? 0.2 : 0.07 + holding * 0.14), .clear]), center: light, startRadius: 0, endRadius: step == 2 ? 330 : 300))
        if !flying {
            var world = g
            world.opacity = min(1, life * 2.4)
            switch step {
            case 1:
                ribbon(world, space, space.source(.voice), Self.blue, 1, 0, 1)
                ribbon(world, space, space.source(.rain), Self.green, 1, 1, 1)
                let m = space.source(.music)
                ribbon(world, space, CGPoint(x: m.x + musicPull.width, y: m.y + musicPull.height), Self.pink, music, 2, min(1, music * 1.4))
            case 2: listening(world, space, dt)
            case 3:
                for i in 0..<4 {
                    let f = (time * 0.22 + Double(i) / 4).truncatingRemainder(dividingBy: 1), r = 44 + (1 - f) * 330
                    world.stroke(circle(space.orb, r), with: shade(Self.blue, f * 0.17), lineWidth: 1.5)
                }
            case 5 where tunes > 0.02:
                for (i, note) in notes.enumerated() {
                    let a = Double(i) * 0.7 + time * 0.7, r = space.filmSize.height * 0.6 + sin(time * 2 + Double(i)) * 12
                    glyph(world, CGPoint(x: space.film.x + cos(a) * r, y: space.film.y + sin(a) * r * 1.05), 1.1 + note.k * 0.6, Self.pink, tunes * 0.95, sin(time * 2 + Double(i)) * 0.3)
                }
            default: break
            }
        }
        if step == 0, holding > 0 {
            var arc = Path()
            arc.addArc(center: p, radius: 132, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * holding), clockwise: false)
            g.stroke(arc, with: shade(Self.blue, 0.95), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        letter(g, space, p)
        bits = bits.compactMap { bit in
            var bit = bit
            bit.t += dt
            guard bit.t < 0.9 else { return nil }
            bit.v.dy += 260 * dt; bit.v.dx *= 0.985
            bit.p.x += bit.v.dx * dt; bit.p.y += bit.v.dy * dt
            return bit
        }
        for bit in bits { g.fill(circle(bit.p, bit.z), with: shade(bit.tone, 1 - bit.t / 0.9)) }
        rings = rings.compactMap { ring in var ring = ring; ring.t += dt; return ring.t < 0.95 ? ring : nil }
        for ring in rings {
            let f = 1 - pow(1 - ring.t / 0.95, 3)
            g.stroke(circle(ring.p, 40 + f * 260 * ring.z), with: shade(ring.tone, (1 - f) * 0.8), lineWidth: 3 * (1 - f) + 0.6)
        }
    }
    private func circle(_ p: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }

    /// Five lines of sound that pour into the letter. Off, it is gray and crossed out.
    private func letter(_ g: GraphicsContext, _ space: TourSpace, _ p: CGPoint) {
        let tones = [Self.blue, Self.green, Self.purple]
        if solid < 1 {
            for dot in dots {
                let q = soft(form * 1.7 - dot.u * 0.7), l = Double(dot.line), u = dot.u
                let wave = (sin(u * 9 + time * (1.6 + l * 0.35) + l * 1.3) * 34 + sin(u * 21 - time * (2.3 + l * 0.2) + l) * 15 + sin(u * 47 + time * 3.1 + l * 2) * 6) * sin(.pi * max(0, min(1, u))) * (0.7 + 0.5 * sin(time * 1.1 + l))
                let x = mix((u * 1.16 - 0.08) * space.size.width, p.x + dot.a * width, q), y = mix(space.letter.y + wave + (l - 2) * 7, p.y + dot.b * width, q) + sin(q * .pi) * dot.d * 70
                let alpha = (1 - solid) * (0.45 + 0.55 * dot.k) * min(1, born / 0.9), z = 1.3 + dot.k * 1.3, from = tones[dot.line % 3]
                if alpha > 0.02 { g.fill(Path(CGRect(x: x - z / 2, y: y - z / 2, width: z, height: z)), with: shade(from + (color - from) * q, alpha)) }
            }
        }
        guard solid > 0.01 else { return }
        g.drawLayer { layer in
            let box = CGRect(x: p.x - width / 2, y: p.y - width * 0.245, width: width, height: width * 0.49)
            layer.opacity = flying ? max(0, 1 - (width - 46) / 2400) : 1
            layer.fill(Seen.shape.path(in: box), with: shade(color, solid))
            guard cut > 0.01 else { return }
            let l = width * 0.56 * cut
            var line = Path()
            line.move(to: CGPoint(x: p.x - l * cos(0.56), y: p.y + l * sin(0.56)))
            line.addLine(to: CGPoint(x: p.x + l * cos(0.56), y: p.y - l * sin(0.56)))
            var gap = layer
            gap.blendMode = .destinationOut
            gap.stroke(line, with: .color(.black.opacity(solid)), style: StrokeStyle(lineWidth: width * 0.075, lineCap: .round))
            layer.stroke(line, with: shade(color, solid), style: StrokeStyle(lineWidth: width * 0.028, lineCap: .round))
        }
    }

    /// A ribbon of sound from its source down into the letter.
    private func ribbon(_ g: GraphicsContext, _ space: TourSpace, _ from: CGPoint, _ tone: Tone, _ amp: Double, _ kind: Int, _ alpha: Double) {
        guard alpha > 0.02 else { return }
        let to = CGPoint(x: space.orb.x, y: space.orb.y - 44)
        for r in 0..<3 {
            var path = Path()
            let R = Double(r)
            for i in 0...70 {
                let t = Double(i) / 70, s = 1 - t
                let bx = s * s * from.x + 2 * s * t * (from.x * 0.75 + to.x * 0.25) + t * t * to.x, by = s * s * from.y + 2 * s * t * (from.y * 0.35 + to.y * 0.65) + t * t * to.y
                let q = pow(max(0, sin(.pi * t)), 0.8)
                let o: Double = switch kind {
                case 2: (sin(t * 34 - time * 9 + R) + sin(t * 71 - time * 13) * 0.7) * 15
                case 1: sin(t * 90 - time * 5 + R * 2) * sin(t * 23 + time * 2) * 9
                default: sin(t * 26 - time * 6) * max(0.12, sin(t * 7 - time * 2.4 + R * 0.2)) * 17
                }
                let point = CGPoint(x: bx + o * amp * q + (R - 1) * 3, y: by + (kind == 2 ? cos(t * 30 - time * 8) * 5 * amp * q : 0))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            g.stroke(path, with: shade(tone, alpha * (r == 1 ? 0.95 : 0.3)), style: StrokeStyle(lineWidth: r == 1 ? 2.4 : 1.4, lineCap: .round, lineJoin: .round))
        }
    }

    /// A person speaks in the rain, and music plays over it, as far as the mode lets each of them through.
    private func listening(_ g: GraphicsContext, _ space: TourSpace, _ dt: Double) {
        let stage = space.stage, high = stage.height * tall, w = space.size.width
        for i in drops.indices {
            if !still { drops[i].y += drops[i].v * dt }
            if drops[i].y > 1 { drops[i].y = 0; drops[i].x = .random(in: 0...1) }
            let drop = drops[i], a = min(1, drop.y * 6, (1 - drop.y) * 5) * (drop.k < rain ? 0.62 : 0)
            guard a > 0 else { continue }
            var line = Path()
            line.move(to: CGPoint(x: drop.x * w, y: stage.minY + drop.y * high))
            line.addLine(to: CGPoint(x: drop.x * w - 3, y: stage.minY + drop.y * high + 15))
            g.stroke(line, with: shade(Self.green, a), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        for (i, note) in notes.enumerated() {
            let a = tunes * (1 - note.k * 0.4)
            guard a > 0.02 else { continue }
            let x = (Double(i) + 0.6) / 9.2 * w + sin(time * 1.3 + note.k * 9) * 12, y = stage.minY + high * (0.12 + 0.62 * Double((i * 7) % 5) / 5) + sin(time * 2 + note.k * 7) * 9 + (1 - tunes) * 190
            glyph(g, CGPoint(x: x, y: y), 1.15 + note.k * 0.6, Self.pink, a, (1 - tunes) * 2 * note.d)
        }
        let c = CGPoint(x: w / 2, y: stage.minY + high * 0.5), z = min(1.05, high / 210), tone = mode.map(Self.tone) ?? Self.gray
        var body = Path()
        body.move(to: CGPoint(x: -58, y: 62))
        body.addCurve(to: CGPoint(x: 0, y: 6), control1: CGPoint(x: -58, y: 16), control2: CGPoint(x: -30, y: 6))
        body.addCurve(to: CGPoint(x: 58, y: 62), control1: CGPoint(x: 30, y: 6), control2: CGPoint(x: 58, y: 16))
        body.closeSubpath()
        let mouth = 3 + 4 * abs(sin(time * 6) * sin(time * 2.3))
        for path in [circle(CGPoint(x: 0, y: -30), 27), body, Path(ellipseIn: CGRect(x: -8, y: -20 - mouth, width: 16, height: 2 * mouth))].enumerated() {
            let drawn = path.element.applying(CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: z, y: z))
            if path.offset < 2 { g.fill(drawn, with: shade(tone, 0.16)) }
            g.stroke(drawn, with: shade(tone, 0.9), lineWidth: 2.2)
        }
        for i in 0..<4 {
            let f = (time * 0.55 + Double(i) / 4).truncatingRemainder(dividingBy: 1), r = (54 + f * 105) * z
            for side in [0.0, Double.pi] {
                var arc = Path()
                arc.addArc(center: CGPoint(x: c.x, y: c.y - 24 * z), radius: r, startAngle: .radians(side - 0.42), endAngle: .radians(side + 0.42), clockwise: false)
                g.stroke(arc, with: shade(tone, (1 - f) * 0.85), lineWidth: 2.6)
            }
        }
    }
    private static let note: Path = {
        var path = Path()
        path.move(to: CGPoint(x: -3, y: 6)); path.addLine(to: CGPoint(x: -3, y: -7)); path.addLine(to: CGPoint(x: 9, y: -9)); path.addLine(to: CGPoint(x: 9, y: 4))
        path.addEllipse(in: CGRect(x: -9, y: 3, width: 6, height: 6)); path.addEllipse(in: CGRect(x: 3, y: 1, width: 6, height: 6))
        return path
    }()
    private func glyph(_ g: GraphicsContext, _ p: CGPoint, _ z: Double, _ tone: Tone, _ a: Double, _ turn: Double) {
        g.stroke(Self.note.applying(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: turn).scaledBy(x: z, y: z)), with: shade(tone, a), style: StrokeStyle(lineWidth: 1.8 * z, lineCap: .round, lineJoin: .round))
    }
}
