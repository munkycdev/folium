import Foundation

/// The part of a photo that is left, in shares of the photo as it stands after its quarter turns.
public struct CropFrame: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public static let all = CropFrame(x: 0, y: 0, w: 1, h: 1)

    public init(x: Double, y: Double, w: Double, h: Double) { (self.x, self.y, self.w, self.h) = (x, y, w, h) }

    init(_ crop: Adjustments.Crop) {
        let share = { (part: Int) in Double(part) / Adjustments.Crop.whole }
        self.init(x: share(crop.x), y: share(crop.y), w: share(crop.w), h: share(crop.h))
    }

    /// As the helper says it: from the left, from the top, across and down.
    init(_ sides: [Double]) { self.init(x: sides[0], y: sides[1], w: sides[2], h: sides[3]) }

    var crop: Adjustments.Crop {
        let part = { (share: Double) in Int((share * Adjustments.Crop.whole).rounded()) }
        return Adjustments.Crop(x: part(x), y: part(y), w: part(w), h: part(h))
    }

    var middle: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }

    fileprivate func toward(_ other: CropFrame, _ share: Double) -> CropFrame {
        let between = { (a: Double, b: Double) in a + (b - a) * share }
        return CropFrame(x: between(x, other.x), y: between(y, other.y), w: between(w, other.w), h: between(h, other.h))
    }

    /// The same part after one more quarter turn of the photo.
    func turned(clockwise: Bool) -> CropFrame {
        clockwise ? CropFrame(x: 1 - y - h, y: x, w: h, h: w) : CropFrame(x: y, y: 1 - x - w, w: h, h: w)
    }
}

/// Where the hand takes the frame.
public enum CropHandle: String, CaseIterable, Identifiable, Sendable {
    case topLeft = "top-left", top, topRight = "top-right", right, bottomRight = "bottom-right", bottom
    case bottomLeft = "bottom-left", left, inside
    public var id: Self { self }

    /// Which way it lies from the middle: -1, 0 or 1 to the right and down.
    public var side: (x: Double, y: Double) {
        switch self {
        case .topLeft: (-1, -1)
        case .top: (0, -1)
        case .topRight: (1, -1)
        case .right: (1, 0)
        case .bottomRight: (1, 1)
        case .bottom: (0, 1)
        case .bottomLeft: (-1, 1)
        case .left: (-1, 0)
        case .inside: (0, 0)
        }
    }
}

/// A photo of this size that leans by an angle, and the frames that lie on it (ADR 035). The engine has
/// the last word. This only keeps the hand from drawing what it would refuse.
public struct Leaning: Equatable, Sendable {
    /// The size of the photo as it stands, in pixels.
    public let width: Double
    public let height: Double
    /// Clockwise, in radians.
    let angle: Double

    /// `degrees` in tenths, as they are stored.
    public init(width: Double, height: Double, tenths: Int) {
        (self.width, self.height, angle) = (width, height, Double(tenths) / 1800 * .pi)
    }

    /// A stored frame may reach over the edge by this much, in pixels, because it is stored in whole numbers.
    private var rounding: Double { (width + height) / Adjustments.Crop.whole }
    /// No side gets shorter than this share of the shorter side of the photo.
    private static let least = 0.05

    /// How far the leaning photo reaches, in shares of the upright one. The middle stays where it is.
    public var reach: CropFrame {
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let (w, h) = ((width * c + height * s) / width, (width * s + height * c) / height)
        return CropFrame(x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h)
    }

    /// Width to height of a frame in pixels.
    func shape(_ frame: CropFrame) -> Double { frame.w * width / (frame.h * height) }

    func holds(_ frame: CropFrame) -> Bool { holds(frame, within: rounding) }

    private func holds(_ frame: CropFrame, within slack: Double) -> Bool {
        let (c, s) = (cos(angle), sin(angle))
        return [(frame.x, frame.y), (frame.x + frame.w, frame.y), (frame.x, frame.y + frame.h), (frame.x + frame.w, frame.y + frame.h)]
            .allSatisfy { corner in
                let (x, y) = ((corner.0 - 0.5) * width, (corner.1 - 0.5) * height)
                return abs(x * c + y * s) <= width / 2 + slack && abs(y * c - x * s) <= height / 2 + slack
            }
    }

    /// As far from `start`, which lies on the photo, towards `goal` as the photo goes.
    private func reach(from start: CropFrame, to goal: CropFrame) -> CropFrame {
        // No more than what the arithmetic itself is off by, or each drag would go a bit further.
        let slack = (width + height) * 1e-10
        if holds(goal, within: slack) { return goal }
        var (good, bad) = (0.0, 1.0)
        for _ in 0..<40 {
            let middle = (good + bad) / 2
            if holds(start.toward(goal, middle), within: slack) { good = middle } else { bad = middle }
        }
        return start.toward(goal, good)
    }

    /// The frame if it lies on the photo, and otherwise one of its shape that does.
    func fitted(_ frame: CropFrame) -> CropFrame { holds(frame) ? frame : placed(frame) }

    /// The frame at the nearest place where it lies on the photo, and smaller only if it is too large for
    /// every place. Seen from a photo that leans, all places for its middle make an upright rectangle.
    private func placed(_ frame: CropFrame) -> CropFrame {
        let (c, s) = (cos(angle), sin(angle))
        let (across, down) = (frame.w * width / 2, frame.h * height / 2)
        let (right, below) = (across * abs(c) + down * abs(s), across * abs(s) + down * abs(c))
        let scale = min(1, width / 2 / right, height / 2 / below)
        let (x, y) = ((frame.middle.x - 0.5) * width, (frame.middle.y - 0.5) * height)
        let within = { (value: Double, limit: Double) in min(max(value, -max(0, limit)), max(0, limit)) }
        let u = within(x * c + y * s, width / 2 - right * scale)
        let v = within(y * c - x * s, height / 2 - below * scale)
        let (w, h) = (frame.w * scale, frame.h * scale)
        return CropFrame(x: 0.5 + (u * c - v * s) / width - w / 2, y: 0.5 + (u * s + v * c) / height - h / 2, w: w, h: h)
    }

    /// The largest frame of a shape around the middle.
    func largest(_ shape: Double) -> CropFrame {
        let (w, h) = (2 * max(1, shape * height / width), 2 * max(1, width / height / shape))
        return placed(CropFrame(x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h))
    }

    /// A frame of another shape in the same place, as large as the one before if that fits.
    func reshaped(_ frame: CropFrame, to shape: Double) -> CropFrame {
        let area = frame.w * width * frame.h * height
        let (w, h) = ((area * shape).squareRoot() / width, (area / shape).squareRoot() / height)
        let middle = frame.middle
        return fitted(CropFrame(x: middle.x - w / 2, y: middle.y - h / 2, w: w, h: h))
    }

    /// What a drag makes of a frame, in shares of the photo. It follows the hand as closely as the photo
    /// lets it, so at an edge it goes on along it, also if that edge leans.
    func drag(_ frame: CropFrame, _ handle: CropHandle, by way: CGSize, keepsShape: Bool) -> CropFrame {
        if way == .zero { return frame }
        let start = placed(frame)
        let side = handle.side
        if handle == .inside {
            return placed(CropFrame(x: start.x + way.width, y: start.y + way.height, w: start.w, h: start.h))
        }
        let least = Self.least * min(width, height)
        let (smallest, shortest) = (min(least / width, start.w), min(least / height, start.h))
        if keepsShape {
            // In pixels, and as far as the drag goes along the line from the opposite corner.
            let (w, h) = (start.w * width * abs(side.x), start.h * height * abs(side.y))
            let along = (way.width * width * side.x * w + way.height * height * side.y * h) / (w * w + h * h)
            let scale = max(1 + along, smallest / start.w, shortest / start.h)
            return reach(from: start, to: sized(start, side, start.w * scale, start.h * scale))
        }
        let (w, h) = (max(smallest, start.w + way.width * side.x), max(shortest, start.h + way.height * side.y))
        if side.x == 0 || side.y == 0 { return reach(from: start, to: sized(start, side, w, h)) }
        return cornered(start, side, w, h, smallest: smallest, shortest: shortest)
    }

    /// The frame with one corner as near to where the hand is as the photo lets it be. All places for the
    /// corner lie between straight lines: where it or one of its two neighbours would leave the photo.
    private func cornered(_ start: CropFrame, _ side: (x: Double, y: Double), _ w: Double, _ h: Double,
                          smallest: Double, shortest: Double) -> CropFrame {
        let (c, s) = (cos(angle), sin(angle))
        let (right, below) = (width / 2, height / 2)
        // In pixels from the middle of the photo: the corner that stays, and where the other one wants to be.
        let stays = CGPoint(x: (start.x + start.w * (1 - side.x) / 2 - 0.5) * width, y: (start.y + start.h * (1 - side.y) / 2 - 0.5) * height)
        let wanted = CGPoint(x: stays.x + side.x * w * width, y: stays.y + side.y * h * height)
        struct Line { let x, y, limit: Double }
        var lines = [Line(x: -side.x, y: 0, limit: -side.x * stays.x - smallest * width),
                     Line(x: 0, y: -side.y, limit: -side.y * stays.y - shortest * height)]
        for (x, y, limit) in [(c, s, right), (-c, -s, right), (-s, c, below), (s, -c, below)] {
            lines += [Line(x: x, y: y, limit: limit), Line(x: x, y: 0, limit: limit - y * stays.y), Line(x: 0, y: y, limit: limit - x * stays.x)]
        }
        let slack = (width + height) * 1e-9
        let isAllowed = { (point: CGPoint) in lines.allSatisfy { $0.x * point.x + $0.y * point.y <= $0.limit + slack } }
        var places = [wanted]
        for (index, line) in lines.enumerated() {
            let length = line.x * line.x + line.y * line.y
            guard length > 1e-12 else { continue }
            let beyond = (line.x * wanted.x + line.y * wanted.y - line.limit) / length
            places.append(CGPoint(x: wanted.x - beyond * line.x, y: wanted.y - beyond * line.y))
            for other in lines[(index + 1)...] {
                let turn = line.x * other.y - line.y * other.x
                guard abs(turn) > 1e-9 else { continue }
                places.append(CGPoint(x: (line.limit * other.y - other.limit * line.y) / turn, y: (other.limit * line.x - line.limit * other.x) / turn))
            }
        }
        let far = { (point: CGPoint) in (point.x - wanted.x) * (point.x - wanted.x) + (point.y - wanted.y) * (point.y - wanted.y) }
        guard let corner = places.filter(isAllowed).min(by: { far($0) < far($1) }) else { return start }
        return sized(start, side, (corner.x - stays.x) * side.x / width, (corner.y - stays.y) * side.y / height)
    }

    /// The frame with another size. The side or corner opposite the hand stays.
    private func sized(_ frame: CropFrame, _ side: (x: Double, y: Double), _ w: Double, _ h: Double) -> CropFrame {
        let place = { (at: Double, old: Double, new: Double, side: Double) in at + (old - new) * (1 - side) / 2 }
        return CropFrame(x: place(frame.x, frame.w, w, side.x), y: place(frame.y, frame.h, h, side.y), w: w, h: h)
    }
}
