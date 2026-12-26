// Draws App/Assets.xcassets from Android's vector marks. From the iPhone folder, run
// "swift -swift-version 6 scripts/draw-icons.swift" when the artwork changes. iOS rounds the corners itself.
import AppKit

let originals = URL(fileURLWithPath: "../Android/app/src/main/res/drawable", isDirectory: true)
let catalog = URL(fileURLWithPath: "App/Assets.xcassets", isDirectory: true)
let colors = ["black": 0x000000, "graphite": 0x2B2E33, "navy": 0x0E2238, "forest": 0x0F3B2E,
              "teal": 0x063C48, "plum": 0x2E1A47, "burgundy": 0x4A1420, "raspberry": 0x431D3B]
let vectors = ["blue": "", "pulse": "seen", "soft": "soft", "wave": "wave", "wordmark": "orbit", "gold": "gold"]

// The blue mark has no vector in Android, only icon_mark_blue.png. This outline is traced
// in its 432-unit coordinates, including the unequal widths of the three peaks.
let wave = """
M148 219 C128 250 145 267 164 265 C186 264 192 238 200 215
C203 205 207 201 213 201.5 C226 202 221 226 230 224.5
C238 223 238 150 259 149.5 C274 148 273 176 277 215
C279 237 280 246 285 246 C294 246 294 197 312 196.5
C321 196 326 212 326 218 C326 224 320 225 316 220
C310 214 307 219 305 228 C298 256 293 276 282 275.5
C268 275 266 242 262 204 C261 193 260 185 257 185
C249 184 249 247 230 246 C216 245 218 224 212 225
C205 225 209 290 160 290 C118 290 99 246 128 207
C138 194 156 204 148 219 Z
"""

// The absolute SVG commands that the five Android vectors use.
func path(_ data: String) -> CGPath {
    let p = CGMutablePath()
    var control = CGPoint.zero
    for match in data.matches(of: /([A-Za-z])([^A-Za-z]*)/) {
        let n = match.2.split { $0.isWhitespace || $0 == "," }.map { CGFloat(Double($0)!) }
        func pt(_ i: Int) -> CGPoint { CGPoint(x: n[i], y: n[i+1]) }
        switch match.1 {
        case "M": p.move(to: pt(0))
        case "L": p.addLine(to: pt(0))
        case "V": p.addLine(to: CGPoint(x: p.currentPoint.x, y: n[0]))
        case "C":
            control = pt(2)
            p.addCurve(to: pt(4), control1: pt(0), control2: control)
        case "Q": p.addQuadCurve(to: pt(2), control: pt(0))
        case "S":
            let a = CGPoint(x: 2*p.currentPoint.x-control.x, y: 2*p.currentPoint.y-control.y)
            control = pt(0)
            p.addCurve(to: pt(2), control1: a, control2: control)
        case "Z": p.closeSubpath()
        default: fatalError("Unexpected SVG command \(match.1)")
        }
    }
    return p
}

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int) -> CGColor {
    let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
    return CGColor(colorSpace: rgb, components: components + [1])!
}
extension XMLElement {
    func attr(_ key: String) -> String { attribute(forName: "android:" + key)!.stringValue! }
    func number(_ key: String) -> CGFloat { CGFloat(Double(attr(key))!) }
    func paint(_ key: String) -> CGColor { color(Int(attr(key).dropFirst(), radix: 16)!) }
}

func draw(_ art: [XMLElement], background: Int?, pixels: Int, tinted: Bool = false) -> CGImage {
    let info = background == nil ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: info.rawValue)!
    if let background {
        c.setFillColor(color(tinted ? 0 : background))
        c.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    }
    let scale = CGFloat(pixels) / 72
    c.translateBy(x: 0, y: CGFloat(pixels))
    c.scaleBy(x: scale, y: -scale)
    c.translateBy(x: -18, y: -18)
    if art.isEmpty {
        c.scaleBy(x: 0.25, y: 0.25)
        c.addPath(path(wave))
        c.setFillColor(color(0xFFFFFF))
        c.fillPath()
    }
    for element in art {
        c.addPath(path(element.attr("pathData")))
        if let gradient = try! element.nodes(forXPath: ".//gradient").first as? XMLElement {
            let stops = gradient.elements(forName: "item")
            let shades = stops.map { $0.paint("color") }
            let ramp = CGGradient(colorsSpace: rgb, colors: shades as CFArray, locations: stops.map { $0.number("offset") })!
            c.clip()
            if tinted {
                c.setFillColor(color(0xFFFFFF))
                c.fill(c.boundingBoxOfClipPath)
            } else {
                c.drawLinearGradient(ramp, start: CGPoint(x: gradient.number("startX"), y: gradient.number("startY")),
                                     end: CGPoint(x: gradient.number("endX"), y: gradient.number("endY")),
                                     options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        } else {
            c.setStrokeColor(tinted ? color(0xFFFFFF) : element.paint("strokeColor"))
            c.setLineWidth(element.number("strokeWidth"))
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.strokePath()
        }
    }
    return c.makeImage()!
}

func write(_ image: CGImage, to url: URL) throws {
    let output = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(output, image, nil)
    precondition(CGImageDestinationFinalize(output))
}
func contents(_ folder: URL, _ images: [[String: Any]]? = nil) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var json: [String: Any] = ["info": ["version": 1, "author": "xcode"]]
    json["images"] = images
    try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        .write(to: folder.appendingPathComponent("Contents.json"))
}

try contents(catalog)
for (mark, file) in vectors {
    let art = file.isEmpty ? [] : try XMLDocument(contentsOf: originals.appendingPathComponent("home_\(file).xml"))
        .rootElement()!.elements(forName: "path")
    precondition(file.isEmpty || !art.isEmpty)
    // Six transparent previews for the chooser. It adds the selected background.
    let preview = catalog.appendingPathComponent("Mark-\(mark).imageset")
    try contents(preview, [["idiom": "universal", "filename": "Mark.png", "scale": "3x"]])
    try write(draw(art, background: nil, pixels: 288), to: preview.appendingPathComponent("Mark.png"))
    let tint = draw(art, background: 0, pixels: 1024, tinted: true)
    for (name, hex) in colors {
        let id = mark == "blue" && name == "black" ? "AppIcon" : "\(mark)-\(name)"
        let folder = catalog.appendingPathComponent(id + ".appiconset")
        // All eight backgrounds are already dark. Reuse the original for dark mode.
        let slots: [[String: Any]] = ["", "dark", "tinted"].map { style in
            var slot: [String: Any] = ["idiom": "universal", "platform": "ios", "size": "1024x1024",
                                       "filename": style == "tinted" ? "Tinted.png" : "Icon.png"]
            if !style.isEmpty { slot["appearances"] = [["appearance": "luminosity", "value": style]] }
            return slot
        }
        try contents(folder, slots)
        try write(draw(art, background: hex, pixels: 1024), to: folder.appendingPathComponent("Icon.png"))
        try write(tint, to: folder.appendingPathComponent("Tinted.png"))
    }
}
