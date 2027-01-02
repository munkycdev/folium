import Foundation

/// A part of the photo with sliders of its own (ADR 036). It has the values of `develop/src/masks.rs`.
///
/// Its places are on the photo as it was held, in hundred-thousandths of its width, both across and down. So
/// it stays on what it was drawn on when the photo is turned, leans or is cropped.
extension Adjustments {
    public struct Mask: Hashable, Identifiable, Sendable {
        public struct Place: Hashable, Sendable {
            public var x, y: Int
            public init(_ x: Int, _ y: Int) { (self.x, self.y) = (x, y) }
        }

        public enum Shape: Hashable, Sendable {
            /// Everything up to `from`, and nothing after `to`.
            case line(from: Place, to: Place)
            /// Half the width and half the height, tenths of a degree, and how much of it is soft.
            case oval(middle: Place, half: Place, angle: Int, soft: Int)
        }

        /// The sliders. They add to those of the whole photo.
        public struct Values: Hashable, Codable, Sendable {
            public var exposure = 0, contrast = 0, highlights = 0, shadows = 0, whites = 0, blacks = 0
            public var temperature = 0, tint = 0, saturation = 0
            public init() {}
        }

        /// A random number, so that none comes back after *Undo*.
        public let id: Int64
        public var name: String
        public var shape: Shape?
        /// What was painted, in order, by number.
        public var strokes: [Int64] = []
        public var isOff = false
        public var isInverted = false
        /// How much of the sliders counts, 0 to 100.
        public var amount = 100
        public var values = Values()

        public init(id: Int64 = .number(), name: String, shape: Shape? = nil) {
            (self.id, self.name, self.shape) = (id, name, shape)
        }

        /// Whether it covers nothing, also if it is inverted.
        public var isEmpty: Bool { shape == nil && strokes.isEmpty }
        /// Whether it changes no picture.
        public var isIdle: Bool { isOff || amount == 0 || isEmpty || values == Values() }

        /// How much of an oval is soft.
        public var softness: Int {
            get { if case .oval(_, _, _, let soft) = shape { soft } else { 0 } }
            set { if case .oval(let middle, let half, let angle, _) = shape { shape = .oval(middle: middle, half: half, angle: angle, soft: newValue) } }
        }
    }

    /// One of the masks. What is set on one that is not there goes nowhere.
    public subscript(mask id: Int64) -> Mask {
        get { masks.first { $0.id == id } ?? Mask(id: id, name: "") }
        set { if let index = masks.firstIndex(where: { $0.id == id }) { masks[index] = newValue } }
    }
}

extension Int64 {
    /// A new number for a mask or a stroke. JSON keeps whole numbers up to here exactly.
    public static func number() -> Int64 { .random(in: 1..<1 << 53) }
}

extension Adjustments.Mask.Place: Codable {
    public func encode(to encoder: any Encoder) throws {
        var to = encoder.unkeyedContainer()
        try to.encode(x)
        try to.encode(y)
    }

    public init(from decoder: any Decoder) throws {
        var from = try decoder.unkeyedContainer()
        (x, y) = (try from.decode(Int.self), try from.decode(Int.self))
    }
}

extension Adjustments.Mask: Codable {
    private enum Key: String, CodingKey { case id, name, line, oval, strokes, off, inverted, amount, set }
    private struct Line: Codable { var from, to: Place }
    private struct Oval: Codable { var middle, half: Place, angle, soft: Int }

    /// Only what is something, like everywhere in these values (ADR 035).
    public func encode(to encoder: any Encoder) throws {
        var to = encoder.container(keyedBy: Key.self)
        try to.encode(id, forKey: .id)
        try to.encode(name, forKey: .name)
        switch shape {
        case .line(let from, let end): try to.encode(Line(from: from, to: end), forKey: .line)
        case .oval(let middle, let half, let angle, let soft): try to.encode(Oval(middle: middle, half: half, angle: angle, soft: soft), forKey: .oval)
        case nil: break
        }
        if !strokes.isEmpty { try to.encode(strokes, forKey: .strokes) }
        if isOff { try to.encode(true, forKey: .off) }
        if isInverted { try to.encode(true, forKey: .inverted) }
        if amount != 100 { try to.encode(amount, forKey: .amount) }
        if values != Values() { try to.encode(values, forKey: .set) }
    }

    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: Key.self)
        (id, name) = (try from.decode(Int64.self, forKey: .id), try from.decode(String.self, forKey: .name))
        if let line = try from.decodeIfPresent(Line.self, forKey: .line) {
            shape = .line(from: line.from, to: line.to)
        } else if let oval = try from.decodeIfPresent(Oval.self, forKey: .oval) {
            shape = .oval(middle: oval.middle, half: oval.half, angle: oval.angle, soft: oval.soft)
        }
        strokes = try from.decodeIfPresent([Int64].self, forKey: .strokes) ?? []
        isOff = try from.decodeIfPresent(Bool.self, forKey: .off) ?? false
        isInverted = try from.decodeIfPresent(Bool.self, forKey: .inverted) ?? false
        amount = try from.decodeIfPresent(Int.self, forKey: .amount) ?? 100
        values = try from.decodeIfPresent(Values.self, forKey: .set) ?? Values()
    }
}

// MARK: - Places

/// How shares of a picture lead to the photo as it was held, and back. The helper says it with each picture.
public struct PhotoWay: Equatable, Sendable {
    let way: [Double]
    private static let whole = 100_000.0

    /// Nil if there is no such way.
    init?(_ way: [Double]?) {
        guard let way, way.count == 6, abs(way[0] * way[4] - way[1] * way[3]) > 1e-9 else { return nil }
        self.way = way
    }

    public func onPhoto(_ at: CGPoint) -> Adjustments.Mask.Place {
        let (x, y) = (Double(at.x), Double(at.y))
        return .init(Int(((way[0] * x + way[1] * y + way[2]) * Self.whole).rounded()), Int(((way[3] * x + way[4] * y + way[5]) * Self.whole).rounded()))
    }

    public func onPicture(_ at: Adjustments.Mask.Place) -> CGPoint {
        let (u, v) = (Double(at.x) / Self.whole - way[2], Double(at.y) / Self.whole - way[5])
        let all = way[0] * way[4] - way[1] * way[3]
        return CGPoint(x: (u * way[4] - v * way[1]) / all, y: (v * way[0] - u * way[3]) / all)
    }

    /// How long something on the photo is on a picture that is so wide.
    public func length(_ onPhoto: Int, width: CGFloat) -> CGFloat {
        CGFloat(Double(onPhoto) / Self.whole / (way[0] * way[0] + way[3] * way[3]).squareRoot()) * width
    }
}

// MARK: - Changing a shape

/// What the hand can take of a gradient or an oval.
public enum MaskHandle: String, CaseIterable, Identifiable, Sendable {
    /// The middle of a gradient, or the inside of an oval.
    case middle
    case from, to
    case right, bottom, left, top
    case turn
    public var id: Self { self }
}

extension Adjustments.Mask.Shape {
    public typealias Place = Adjustments.Mask.Place
    /// No edge of an oval comes closer to its middle, and no two lines to each other.
    static let least = 300.0

    public var handles: [MaskHandle] {
        switch self {
        case .line: [.middle, .from, .to, .turn]
        case .oval: [.middle, .right, .bottom, .left, .top, .turn]
        }
    }

    private static func place(_ x: Double, _ y: Double) -> Place {
        // Far outside of every photo, and small enough for every number.
        let held = { (v: Double) in Int(max(-1_000_000, min(v, 1_000_000)).rounded()) }
        return Place(held(x), held(y))
    }

    /// An oval on its own axes: where a point lies that is so far from its middle.
    private static func turned(_ middle: Place, _ angle: Int, _ right: Double, _ down: Double) -> (Double, Double) {
        let turn = Double(angle) / 10 * .pi / 180
        return (Double(middle.x) + right * cos(turn) - down * sin(turn), Double(middle.y) + right * sin(turn) + down * cos(turn))
    }

    /// Where a handle is. The one that turns stands off by `away`, on the other side of a gradient or inside of an
    /// oval if that is below 0.
    public func place(of handle: MaskHandle, away: Int) -> Place {
        switch self {
        case .line(let from, let to):
            let (x, y) = (Double(from.x + to.x) / 2, Double(from.y + to.y) / 2)
            let (right, down) = (Double(to.x - from.x), Double(to.y - from.y))
            let length = max(1, hypot(right, down))
            return switch handle {
            case .from: from
            case .to: to
            // Across from the direction, on the line in the middle.
            case .turn: Self.place(x - down / length * Double(away), y + right / length * Double(away))
            default: Self.place(x, y)
            }
        case .oval(let middle, let half, let angle, _):
            let (w, h) = (Double(half.x), Double(half.y))
            let at = switch handle {
            case .right: (w, 0.0)
            case .left: (-w, 0.0)
            case .bottom: (0.0, h)
            case .top: (0.0, -h)
            case .turn: (max(w + Double(away), w / 4), 0.0)
            default: (0.0, 0.0)
            }
            let (x, y) = Self.turned(middle, angle, at.0, at.1)
            return Self.place(x, y)
        }
    }

    /// The same shape after a handle was drawn so far. `isHeld` keeps an oval round, and angles in steps of 15
    /// degrees.
    public func dragged(_ handle: MaskHandle, by way: Place, away: Int, isHeld: Bool = false) -> Self {
        let start = place(of: handle, away: away)
        let at = (x: Double(start.x + way.x), y: Double(start.y + way.y))
        switch self {
        case .line(let from, let to):
            let middle = place(of: .middle, away: 0)
            let (right, down) = (Double(to.x - from.x), Double(to.y - from.y))
            let length = max(1, hypot(right, down))
            switch handle {
            case .from, .to:
                // Both lines stay side by side: only what goes along the direction counts.
                let along = (Double(way.x) * right + Double(way.y) * down) / length
                let most = length - Self.least
                let far = handle == .from ? min(along, most) : max(along, -most)
                let moved = { (p: Place) in Self.place(Double(p.x) + right / length * far, Double(p.y) + down / length * far) }
                return handle == .from ? .line(from: moved(from), to: to) : .line(from: from, to: moved(to))
            case .turn:
                let angle = Self.step(atan2(at.y - Double(middle.y), at.x - Double(middle.x)) - (away < 0 ? -.pi : .pi) / 2, isHeld)
                let (x, y) = (cos(angle) * length / 2, sin(angle) * length / 2)
                return .line(from: Self.place(Double(middle.x) - x, Double(middle.y) - y), to: Self.place(Double(middle.x) + x, Double(middle.y) + y))
            default:
                return .line(from: Self.place(Double(from.x + way.x), Double(from.y + way.y)), to: Self.place(Double(to.x + way.x), Double(to.y + way.y)))
            }
        case .oval(let middle, let half, let angle, let soft):
            let (right, down) = (at.x - Double(middle.x), at.y - Double(middle.y))
            let turn = Double(angle) / 10 * .pi / 180
            let size = { (v: Double) in Int(min(max(v, Self.least), 1_000_000).rounded()) }
            switch handle {
            case .right, .left:
                let new = size(abs(right * cos(turn) + down * sin(turn)))
                return .oval(middle: middle, half: Place(new, isHeld ? new : half.y), angle: angle, soft: soft)
            case .bottom, .top:
                let new = size(abs(down * cos(turn) - right * sin(turn)))
                return .oval(middle: middle, half: Place(isHeld ? new : half.x, new), angle: angle, soft: soft)
            case .turn:
                let new = Self.step(atan2(down, right), isHeld) * 180 / .pi * 10
                return .oval(middle: middle, half: half, angle: Int(new.rounded()), soft: soft)
            default:
                return .oval(middle: Self.place(Double(middle.x + way.x), Double(middle.y + way.y)), half: half, angle: angle, soft: soft)
            }
        }
    }

    private static func step(_ angle: Double, _ isHeld: Bool) -> Double {
        let part = Double.pi / 12
        return isHeld ? (angle / part).rounded() * part : angle
    }

    /// What a drag from one place to another draws. Nil if it is too short to mean anything.
    static func drawn(_ tool: EditModel.MaskTool, from: Place, to: Place, isHeld: Bool) -> Self? {
        let (right, down) = (Double(to.x - from.x), Double(to.y - from.y))
        switch tool {
        case .gradient:
            guard hypot(right, down) >= least else { return nil }
            guard isHeld else { return .line(from: from, to: to) }
            let (angle, length) = (step(atan2(down, right), true), hypot(right, down))
            return .line(from: from, to: place(Double(from.x) + cos(angle) * length, Double(from.y) + sin(angle) * length))
        // From the middle outwards.
        case .oval:
            guard max(abs(right), abs(down)) >= least else { return nil }
            let round = hypot(right, down)
            let half = isHeld ? (round, round) : (max(abs(right), least), max(abs(down), least))
            return .oval(middle: from, half: place(half.0, half.1), angle: 0, soft: 50)
        }
    }
}

// MARK: - Strokes

enum Stroke {
    /// The most points of one that is stored, and of all on one photo.
    static let most = 500, mostOfAll = 20_000

    /// Leaves out points as long as the line stays within this distance of where it was.
    static func thinned(_ points: [Int32], within distance: Double) -> [Int32] {
        var distance = max(1, distance)
        var kept = points
        repeat {
            kept = simplified(points, distance)
            distance *= 2
        } while kept.count > most * 2
        return kept
    }

    /// Douglas and Peucker: a stretch without a far point is a straight line.
    private static func simplified(_ points: [Int32], _ distance: Double) -> [Int32] {
        let count = points.count / 2
        guard count > 2 else { return points }
        let at = { (i: Int) in (x: Double(points[i * 2]), y: Double(points[i * 2 + 1])) }
        var isKept = [Bool](repeating: false, count: count)
        (isKept[0], isKept[count - 1]) = (true, true)
        var open = [(0, count - 1)]
        while let (first, last) = open.popLast() {
            guard last - first > 1 else { continue }
            let (a, b) = (at(first), at(last))
            let (right, down) = (b.x - a.x, b.y - a.y)
            let long = right * right + down * down
            var (furthest, place) = (0.0, first)
            for i in first + 1..<last {
                let p = at(i)
                // Also a line that turns back on itself keeps its end.
                let share = long == 0 ? 0 : max(0, min(((p.x - a.x) * right + (p.y - a.y) * down) / long, 1))
                let far = hypot(p.x - a.x - share * right, p.y - a.y - share * down)
                if far > furthest { (furthest, place) = (far, i) }
            }
            if furthest > distance {
                isKept[place] = true
                open += [(first, place), (place, last)]
            }
        }
        return (0..<count).filter { isKept[$0] }.flatMap { [points[$0 * 2], points[$0 * 2 + 1]] }
    }
}
