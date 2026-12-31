#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

/// The signs of Folium, drawn with one line on a square of 24 units. The system's
/// symbols stand in where the design has none of its own.
public enum Glyph: String, CaseIterable, Sendable {
    case sidebar = "M3 4h18v16H3zM9 4v16"
    case inspector = "M4 4h16a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1zM15 4v16"
    case back = "M15 4l-8 8 8 8"
    case forward = "M9 4l8 8-8 8"
    case open = "M5 9l7 7 7-7"
    case search = "M17 17l5 5M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0z"
    case adaptive = "M3 4h11v9H3zM17 4h4v9h-4zM3 16h6v4H3zM12 16h9v4h-9z"
    case uniform = "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z"
    case list = "M9 5h12M9 12h12M9 19h12M3 4h2v2H3zM3 11h2v2H3zM3 18h2v2H3z"
    case filter = "M3 5h18l-7 8v6l-4 2v-8z"
    case compare = "M3 4h7v16H3zM14 4h7v16h-7z"
    case focus = "M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5M9 12h6"
    case enlarge = "M14 4h6v6M10 20H4v-6M20 4l-7 7M4 20l7-7"
    case reduce = "M20 10h-6V4M4 14h6v6M14 10l7-7M10 14l-7 7"
    case share = "M6 9H4v12h16V9h-2M12 15V2M7 7l5-5 5 5"
    case map = "M3 5l6-3 6 3 6-3v17l-6 3-6-3-6 3zM9 2v17M15 5v17"
    case north = "M12 2l4.5 10L12 22 7.5 12zM7.5 12h9"
    case edit = "M18 8a6 6 0 1 1-12 0 6 6 0 1 1 12 0M14 15a6 6 0 1 1-12 0 6 6 0 1 1 12 0M22 15a6 6 0 1 1-12 0 6 6 0 1 1 12 0"
    case people = "M3 21v-2a5 5 0 0 1 5-5h2a5 5 0 0 1 5 5v2M9 3a4 4 0 1 1 0 8 4 4 0 1 1 0-8M16 4a4 4 0 0 1 0 7M17 14q5 1 5 6"
    case lightbox = "M3 5h18v14H3zM7 9h10v6H7z"
    case help = "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM9 9a3 3 0 1 1 4 3l-1 1v1M12 17v.3"
    case moon = "M20 15A9 9 0 0 1 9 3a9.1 9.1 0 1 0 11 12z"
    case album = "M4 6h16v15H4zM7 3h10M4 17l5-5 4 4 3-3 4 4"
    case bookmark = "M6 3h12v18l-6-4-6 4z"
    case photo = "M3 4h18v16H3zM3 17l6-6 4 4 3-3 5 5M16 7a1 1 0 1 0 0 2 1 1 0 0 0 0-2"
    case flag = "M5 22V4c5-6 9 5 15 0v11c-6 5-10-6-15 0"
    case star = "M12 2l3.1 6.3 6.9 1-5 4.9 1.2 6.9-6.2-3.3-6.2 3.3L7 14.2 2 9.3l6.9-1z"
    case video = "M4 5h11a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM17 10l5-3v10l-5-3"
    case camera = "M4 7h3l2-3h6l2 3h3q2 0 2 2v10q0 1-2 1H4q-2 0-2-1V9q0-2 2-2M12 9a4 4 0 1 0 .01 8A4 4 0 1 0 12 9"
    case plus = "M12 4v16M4 12h16"
    case lock = "M4 10h16v11H4zM7 10V7a5 5 0 0 1 10 0v3"
    case eye = "M2 12Q12-3 22 12 12 27 2 12M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0"
    case minus = "M4 12h16"
    case cloud = "M6 18a5 5 0 0 1-.6-9.9A7 7 0 0 1 19 10a4 4 0 0 1 0 8Z"
    case drive = "M2 14l4-10h12l4 10v6H2zM2 14h20M16 17h2"
    case folder = "M2 6q0-2 2-2h5l3 3h8q2 0 2 2v9q0 2-2 2H4q-2 0-2-2z"
    case sparkle = "M10 3c0 6-2 9-8 9 6 0 8 3 8 9 0-6 2-9 8-9-6 0-8-3-8-9ZM19 2v6M16 5h6"
    case close = "M5 5l14 14M5 19 19 5"
    case calendar = "M3 5h18v16H3zM7 3v4m10-4v4M3 10h18M8 15h2m4 0h2"
    case order = "M8 20V4L4 8M8 4l4 4M16 4v16l-4-4m4 4 4-4"
    case box = "M4 4h16v16H4z"
    case check = "M3 12l6 6L21 5"
    case tag = "M3 3h8l10 10-8 8L3 11zM8.5 7.5a1 1 0 1 1-2 0 1 1 0 1 1 2 0"
    case files = "M12 3 2 8l10 5 10-5zM2 12l10 5 10-5M2 16l10 5 10-5"
    case adjust = "M3 7h4m5 0h9M3 17h10m5 0h3M9.5 4.5a2.5 2.5 0 1 0 .01 5 2.5 2.5 0 1 0-.01-5M15.5 14.5a2.5 2.5 0 1 0 .01 5 2.5 2.5 0 1 0-.01-5"
    case pencil = "M4 16 16 4q2-2 4 0t0 4L8 20l-5 1zM14 6l4 4"
    case more = "M4 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0M11 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0M18 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0"
    case apple = "M12 2v20M2 12h20M5 5l14 14M5 19 19 5M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0"
    case google = "M12 12V6a5 5 0 0 1 10 0v6H12v6a5 5 0 0 1-10 0v-6h10M12 12H6a5 5 0 0 1 0-10h6v10h6a5 5 0 0 1 0 10h-6z"
    case rotate = "M4 10a8.3 8.3 0 1 1 1 7M4 4v6h6"
    case again = "M3 4v6h6M3 10a9 9 0 1 1 1 7M12 7v5l3 2"
    case clock = "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2"
    case person = "M14 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0M3 20a7 6 0 0 1 14 0M17 5a3.5 3.5 0 0 1 0 6.6M18 14q4 1 4 6"
    case trip = "M3 7h18v13H3zM8 7V4h8v3M7 7v13M17 7v13"
    case leaf = "M3 21 15 9M5 18C1 3 16 7 21 3c0 12-3 19-16 15Z"
    case sun = "M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5M17.5 17.5 19 19M5 19l1.5-1.5M17.5 6.5 19 5"
    case play = "M7 4v16l13-8z"
    case pause = "M8 5v14M16 5v14"
    case sound = "M3 9h4l5-5v16l-5-5H3zM16 9q3 3 0 6M18.5 6q6 6 0 12"
    case silent = "M3 9h4l5-5v16l-5-5H3zM16 9l6 6M16 15l6-6"
    case live = "M12 9a3 3 0 1 0 .01 6 3 3 0 1 0-.01-6M12 5a7 7 0 1 0 .01 14 7 7 0 1 0-.01-14"
    case colours = "M12 2a10 10 0 1 0 0 20c4 0 1-4 2-6s8 1 8-5c0-5-5-9-10-9ZM7 10h.6m3-3h.6m4 1h.6M7 15h.6"
    case shield = "M12 2l8 3v7q0 6-8 10-8-4-8-10V5zM8 12l3 3 5-6"
    case card = "M6 3h9l4 4v14H6zM9 7v3m3-3v3m3-2v2"
    case place = "M19 10c0 5-7 12-7 12S5 15 5 10a7 7 0 1 1 14 0ZM14 10a2 2 0 1 1-4 0 2 2 0 1 1 4 0z"
    case world = "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2q4 5 4 10t-4 10q-4-5-4-10t4-10"

    /// How wide the line is.
    public static let line = 1.65
    public static let square = 24.0

    /// A step of the pen. A curve gives its end first, then its two control points.
    public enum Stroke: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    public var strokes: [Stroke] { Self.strokes(of: rawValue) }

    /// The same for a drawing that is no sign of Folium.
    public static func strokes(of path: String) -> [Stroke] {
        var pen = Pen(text: path)
        pen.draw()
        return pen.strokes
    }
}

/// Reads the path language of SVG, as far as the signs use it.
private struct Pen {
    private var text: Substring
    private(set) var strokes: [Glyph.Stroke] = []
    private var (at, start) = (CGPoint.zero, CGPoint.zero)
    /// The last control point, for the curves that continue it.
    private var last: CGPoint?

    init(text: String) { self.text = text[...] }

    private mutating func skip() { text = text.drop { $0 == " " || $0 == "," } }

    private mutating func number() -> Double {
        skip()
        var digits = ""
        while let next = text.first {
            let ends = next == "." ? digits.contains(".") : next == "-" ? !digits.isEmpty : !next.isNumber
            if ends { break }
            digits.append(next)
            text.removeFirst()
        }
        return Double(digits) ?? 0
    }

    private mutating func point(_ relative: Bool) -> CGPoint {
        let (x, y) = (number(), number())
        return relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
    }

    private mutating func curve(to end: CGPoint, _ first: CGPoint, _ second: CGPoint) {
        strokes.append(.curve(end, first, second))
        at = end
    }

    mutating func draw() {
        var command: Character = "M"
        while true {
            skip()
            guard let next = text.first else { return }
            if next.isLetter { command = text.removeFirst() }
            let relative = command.isLowercase
            let before = last
            last = nil
            switch command.uppercased() {
            case "M":
                at = point(relative)
                start = at
                strokes.append(.move(at))
                // More points after a move are lines.
                command = relative ? "l" : "L"
            case "H", "V", "L":
                switch command.uppercased() {
                case "H": at.x = (relative ? at.x : 0) + number()
                case "V": at.y = (relative ? at.y : 0) + number()
                default: at = point(relative)
                }
                strokes.append(.line(at))
            case "C":
                let (first, second, end) = (point(relative), point(relative), point(relative))
                last = second
                curve(to: end, first, second)
            case "S":
                let (second, end) = (point(relative), point(relative))
                let first = before.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
                last = second
                curve(to: end, first, second)
            case "Q", "T":
                let control = command.uppercased() == "Q" ? point(relative)
                    : before.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
                let (from, end) = (at, point(relative))
                last = control
                func toward(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: point.x + (control.x - point.x) * 2 / 3, y: point.y + (control.y - point.y) * 2 / 3)
                }
                curve(to: end, toward(from), toward(end))
            case "A": arc(relative)
            case "Z":
                strokes.append(.close)
                at = start
            default: return
            }
        }
    }

    /// The arcs of the signs belong to circles. One is a little flatter, which makes no
    /// difference that shows at their size.
    private mutating func arc(_ relative: Bool) {
        var radius = number()
        _ = (number(), number())
        let (large, clockwise) = (number() != 0, number() != 0)
        let (from, end) = (at, point(relative))
        let (dx, dy) = ((end.x - from.x) / 2, (end.y - from.y) / 2)
        let half = hypot(dx, dy)
        guard half > 0 else { return }
        radius = max(radius, half)
        let away = (radius * radius - half * half).squareRoot() / half * (large == clockwise ? -1 : 1)
        let centre = CGPoint(x: from.x + dx - dy * away, y: from.y + dy + dx * away)
        let first = atan2(from.y - centre.y, from.x - centre.x)
        var turn = atan2(end.y - centre.y, end.x - centre.x) - first
        if clockwise && turn < 0 { turn += 2 * .pi }
        if !clockwise && turn > 0 { turn -= 2 * .pi }
        let parts = max(1, Int((abs(turn) / (.pi / 2) - 0.001).rounded(.up)))
        let step = turn / Double(parts)
        let reach = radius * 4 / 3 * tan(step / 4)
        for part in 0..<parts {
            let (a, b) = (first + step * Double(part), first + step * Double(part + 1))
            let to = CGPoint(x: centre.x + radius * cos(b), y: centre.y + radius * sin(b))
            curve(to: to, CGPoint(x: at.x - reach * sin(a), y: at.y + reach * cos(a)),
                  CGPoint(x: to.x + reach * sin(b), y: to.y - reach * cos(b)))
        }
        at = end
    }
}
