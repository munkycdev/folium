import AppKit

/// Made up pictures, drawn in memory. No file is read or written.
struct Scene { let name: String, hoped: [String], draw: @Sendable (CGContext, CGFloat, CGFloat) -> Void }

func fill(_ c: CGContext, _ r: CGRect, _ rgb: (CGFloat, CGFloat, CGFloat)) { c.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1); c.fill(r) }
func blend(_ c: CGContext, _ r: CGRect, _ low: [CGFloat], _ high: [CGFloat]) {
    let g = CGGradient(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colorComponents: low + [1] + high + [1], locations: [0, 1], count: 2)!
    c.saveGState(); c.clip(to: r); c.drawLinearGradient(g, start: r.origin, end: CGPoint(x: r.minX, y: r.maxY), options: []); c.restoreGState()
}
func sign(_ text: String, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat) {
    NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)]).draw(at: CGPoint(x: x, y: y))
}
func grass(_ c: CGContext, _ w: CGFloat, _ h: CGFloat) {
    blend(c, CGRect(x: 0, y: h * 0.45, width: w, height: h * 0.55), [0.75, 0.87, 0.97], [0.3, 0.55, 0.85])
    blend(c, CGRect(x: 0, y: 0, width: w, height: h * 0.45), [0.2, 0.42, 0.12], [0.45, 0.65, 0.25])
}
func ridge(_ c: CGContext, _ w: CGFloat, _ base: CGFloat, _ tops: [CGFloat], _ rgb: (CGFloat, CGFloat, CGFloat)) {
    c.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1); c.move(to: CGPoint(x: 0, y: 0))
    for (i, t) in tops.enumerated() { c.addLine(to: CGPoint(x: w * CGFloat(i) / CGFloat(tops.count - 1), y: base + t)) }
    c.addLine(to: CGPoint(x: w, y: 0)); c.fillPath()
}
func object(_ name: String, _ text: String, _ hoped: [String]) -> Scene {
    Scene(name: name, hoped: hoped) { c, w, h in grass(c, w, h); sign(text, h * 0.5, w * 0.3, h * 0.12) }
}

let scenes: [Scene] = [
    object("dog", "🐕", ["dog"]), object("cat", "🐈", ["cat"]), object("horse", "🐎", ["horse"]), object("bird", "🦅", ["bird"]),
    object("car", "🚗", ["car", "automobile"]), object("bicycle", "🚲", ["bicycle"]), object("flowers", "🌷🌻", ["flower"]), object("pizza", "🍕", ["pizza", "food"]),
    object("cake", "🎂", ["cake"]), object("family", "👨‍👩‍👧", ["people", "adult", "child"]),
    Scene(name: "sunset over the sea", hoped: ["sunset_sunrise", "ocean", "sky", "sun"]) { c, w, h in
        blend(c, CGRect(x: 0, y: h * 0.4, width: w, height: h * 0.6), [1, 0.55, 0.2], [0.25, 0.2, 0.45])
        blend(c, CGRect(x: 0, y: 0, width: w, height: h * 0.4), [0.1, 0.1, 0.25], [0.7, 0.35, 0.25])
        c.setFillColor(red: 1, green: 0.9, blue: 0.6, alpha: 1); c.fillEllipse(in: CGRect(x: w * 0.45, y: h * 0.4, width: h * 0.15, height: h * 0.15))
    },
    Scene(name: "beach", hoped: ["beach", "ocean", "sand"]) { c, w, h in
        blend(c, CGRect(x: 0, y: h * 0.6, width: w, height: h * 0.4), [0.7, 0.87, 0.97], [0.2, 0.5, 0.85])
        blend(c, CGRect(x: 0, y: h * 0.35, width: w, height: h * 0.25), [0.3, 0.75, 0.75], [0.05, 0.3, 0.55])
        blend(c, CGRect(x: 0, y: 0, width: w, height: h * 0.35), [0.85, 0.72, 0.5], [0.95, 0.88, 0.7]); sign("⛱️", h * 0.3, w * 0.6, h * 0.1); sign("🌴", h * 0.5, w * 0.05, h * 0.15)
    },
    Scene(name: "mountains with snow", hoped: ["mountain", "snow"]) { c, w, h in
        blend(c, CGRect(x: 0, y: 0, width: w, height: h), [0.8, 0.88, 0.95], [0.25, 0.45, 0.75])
        ridge(c, w, h * 0.45, [0.1, 0.35, 0.15, 0.42, 0.2, 0.3, 0.05].map { $0 * h }, (0.92, 0.94, 0.97)); ridge(c, w, h * 0.3, [0.1, 0.2, 0.08, 0.22, 0.12, 0.18, 0.1].map { $0 * h }, (0.3, 0.35, 0.4)); ridge(c, w, h * 0.1, [0.05, 0.1, 0.12, 0.08, 0.1, 0.06, 0.1].map { $0 * h }, (0.12, 0.25, 0.14))
    },
    Scene(name: "forest", hoped: ["tree", "forest"]) { c, w, h in grass(c, w, h); for i in 0..<14 { sign("🌲", h * 0.45, w * CGFloat(i) / 15 - 40, h * (i % 2 == 0 ? 0.25 : 0.1)) } },
    Scene(name: "city at night", hoped: ["cityscape", "building", "night_sky"]) { c, w, h in
        blend(c, CGRect(x: 0, y: 0, width: w, height: h), [0.2, 0.15, 0.3], [0.02, 0.02, 0.08])
        for i in 0..<12 { let t = h * (0.3 + 0.4 * CGFloat((i * 7) % 5) / 5), x = w * CGFloat(i) / 12; fill(c, CGRect(x: x, y: 0, width: w / 13, height: t), (0.06, 0.06, 0.1))
            for a in 0..<5 { for b in 0..<Int(t / 50) where (a + b * 3 + i) % 3 != 0 { fill(c, CGRect(x: x + 12 + CGFloat(a) * w / 75, y: 15 + CGFloat(b) * 50, width: w / 120, height: 24), (1, 0.85, 0.5)) } } }
    },
    Scene(name: "page of text", hoped: ["document"]) { c, w, h in fill(c, CGRect(x: 0, y: 0, width: w, height: h), (1, 1, 1)); for i in 0..<18 { sign("The quick brown fox jumps over the lazy dog, line \(i)", h / 26, w * 0.1, h * 0.9 - CGFloat(i) * h / 21) } },
    Scene(name: "nothing but black", hoped: []) { c, w, h in fill(c, CGRect(x: 0, y: 0, width: w, height: h), (0, 0, 0)) },
    Scene(name: "noise", hoped: []) { c, w, h in var s: UInt64 = 7; for y in 0..<Int(h / 16) { for x in 0..<Int(w / 16) { s = s &* 6364136223846793005 &+ 1442695040888963407; let v = CGFloat(s >> 56) / 255; fill(c, CGRect(x: x * 16, y: y * 16, width: 16, height: 16), (v, v, v)) } } },
]

func picture(_ s: Scene, _ long: Int) -> CGImage {
    let c = CGContext(data: nil, width: long, height: long * 2 / 3, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    // Drawn for 2400 and made smaller, so that each size shows the same.
    c.scaleBy(x: CGFloat(long) / 2400, y: CGFloat(long) / 2400); s.draw(c, 2400, 1600); return c.makeImage()!
}
func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
