import Foundation

extension Adjustments {
    /// A line from dark to bright that says how bright each brightness becomes. Without points it is
    /// straight, and changes nothing.
    public struct Curve: Hashable, Sendable {
        /// Both from 0 to 1000, and each point further right than the one before.
        public struct Point: Hashable, Sendable {
            public var x: Int
            public var y: Int
            public init(_ x: Int, _ y: Int) { (self.x, self.y) = (x, y) }
        }

        private(set) var points: [Point] = []
        private static let straight = [Point(0, 0), Point(1000, 1000)]
        /// The engine takes no more.
        static let most = 16
        /// Two points are never closer than this.
        private static let gap = 20

        init() {}

        init(_ points: [Point]) { self.points = points == Self.straight ? [] : points }

        public var isStraight: Bool { points.isEmpty }
        /// Whether it changes nothing, also if it has points that hold it where it is.
        var isIdle: Bool { isStraight || points.first == Self.straight[0] && points.last == Self.straight[1] && points.allSatisfy { $0.x == $0.y } }
        /// Its points as they are drawn. A straight one has its two ends.
        public var shown: [Point] { points.isEmpty ? Self.straight : points }

        /// The point that is no further than `reach` from this place, if there is one.
        public func point(near place: Point, within reach: Int) -> Int? {
            let far = { (point: Point) in (point.x - place.x) * (point.x - place.x) + (point.y - place.y) * (point.y - place.y) }
            return shown.indices.min { far(shown[$0]) < far(shown[$1]) }.flatMap { far(shown[$0]) <= reach * reach ? $0 : nil }
        }

        /// The curve with another point at this place, and which one it is. Nil if there is no room.
        public func adding(_ place: Point) -> (curve: Curve, index: Int)? {
            var all = shown
            guard all.count < Self.most, 0...1000 ~= place.x, !all.contains(where: { abs($0.x - place.x) < Self.gap }) else { return nil }
            let index = all.firstIndex { $0.x > place.x } ?? all.count
            all.insert(Point(place.x, max(0, min(place.y, 1000))), at: index)
            return (Curve(all), index)
        }

        /// The curve with one point at another place, between its neighbours.
        public func moving(_ index: Int, to place: Point) -> Curve {
            var all = shown
            guard all.indices.contains(index) else { return self }
            let least = index == 0 ? 0 : all[index - 1].x + Self.gap
            let most = index == all.count - 1 ? 1000 : all[index + 1].x - Self.gap
            all[index] = Point(max(least, min(place.x, most)), max(0, min(place.y, 1000)))
            return Curve(all)
        }

        /// The curve without a point. Its ends stay.
        public func removing(_ index: Int) -> Curve {
            guard canRemove(index) else { return self }
            var all = shown
            all.remove(at: index)
            return Curve(all)
        }

        public func canRemove(_ index: Int) -> Bool { index > 0 && index < shown.count - 1 }

        /// How bright a brightness becomes, both from 0 to 1. The same arithmetic as the engine's: it never
        /// goes beyond two points between them, and is level outside of the first and the last.
        public func brightness(_ x: Double) -> Double {
            let all = shown.map { (x: Double($0.x) / 1000, y: Double($0.y) / 1000) }
            guard let first = all.first, let last = all.last else { return x }
            if x <= first.x { return first.y }
            if x >= last.x { return last.y }
            let slopes = zip(all, all.dropFirst()).map { ($1.y - $0.y) / ($1.x - $0.x) }
            var tangents = [slopes[0]]
            for at in 1..<max(slopes.count, 1) {
                tangents.append(slopes[at - 1] * slopes[at] <= 0 ? 0 : (slopes[at - 1] + slopes[at]) / 2)
            }
            tangents.append(slopes[slopes.count - 1])
            for (at, slope) in slopes.enumerated() {
                if slope == 0 {
                    (tangents[at], tangents[at + 1]) = (0, 0)
                    continue
                }
                let (a, b) = (tangents[at] / slope, tangents[at + 1] / slope)
                let size = a * a + b * b
                if size > 9 {
                    let less = 3 / size.squareRoot()
                    (tangents[at], tangents[at + 1]) = (less * a * slope, less * b * slope)
                }
            }
            let at = (all.firstIndex { $0.x > x } ?? 1) - 1
            let width = all[at + 1].x - all[at].x
            let t = (x - all[at].x) / width
            let (square, cube) = (t * t, t * t * t)
            return (2 * cube - 3 * square + 1) * all[at].y + (cube - 2 * square + t) * width * tangents[at]
                + (3 * square - 2 * cube) * all[at + 1].y + (cube - square) * width * tangents[at + 1]
        }
    }

    /// The curve of all colours, which comes last, and those of each one.
    public struct Curves: Codable, Hashable, Sendable {
        public enum Channel: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable, Sendable {
            case all, red, green, blue
            public var id: Self { self }
            public var title: String { rawValue.capitalized }
        }

        private var bent: [Channel: Curve] = [:]

        init() {}

        public subscript(channel: Channel) -> Curve {
            get { bent[channel] ?? Curve() }
            set { bent[channel] = newValue.isStraight ? nil : newValue }
        }

        public init(from decoder: any Decoder) throws {
            bent = try decoder.singleValueContainer().decode([Channel: Curve].self).filter { !$0.value.isStraight }
        }

        public func encode(to encoder: any Encoder) throws {
            var to = encoder.singleValueContainer()
            try to.encode(bent)
        }
    }

    /// What happens to each of eight colours.
    public struct Ranges: Codable, Hashable, Sendable {
        /// In the order of the rainbow.
        public enum Band: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable, Sendable {
            case red, orange, yellow, green, aqua, blue, purple, magenta
            public var id: Self { self }
            public var title: String { rawValue.capitalized }
            /// Its place on the circle of hues, as the engine has it.
            public var hue: Double {
                switch self {
                case .red: 25
                case .orange: 60
                case .yellow: 100
                case .green: 140
                case .aqua: 195
                case .blue: 265
                case .purple: 300
                case .magenta: 335
                }
            }
        }

        public struct Range: Codable, Hashable, Sendable {
            public var hue = 0
            public var saturation = 0
            public var brightness = 0

            public var isNothing: Bool { self == Range() }
        }

        private var changed: [Band: Range] = [:]

        init() {}

        public subscript(band: Band) -> Range {
            get { changed[band] ?? Range() }
            set { changed[band] = newValue == Range() ? nil : newValue }
        }

        public init(from decoder: any Decoder) throws {
            changed = try decoder.singleValueContainer().decode([Band: Range].self).filter { $0.value != Range() }
        }

        public func encode(to encoder: any Encoder) throws {
            var to = encoder.singleValueContainer()
            try to.encode(changed)
        }
    }

    /// A colour over the dark, the middle and the bright parts.
    public struct Grading: Codable, Hashable, Sendable {
        public enum Part: String, CaseIterable, Identifiable, Sendable {
            case shadows, midtones, highlights
            public var id: Self { self }
            public var title: String { rawValue.capitalized }
        }

        public struct Shade: Codable, Hashable, Sendable {
            /// 0 to 359 degrees around the circle.
            public var hue = 0
            /// 0 to 100.
            public var strength = 0
        }

        private var shadows = Shade()
        private var midtones = Shade()
        private var highlights = Shade()
        public var balance = 0

        init() {}

        public subscript(part: Part) -> Shade {
            get {
                switch part {
                case .shadows: shadows
                case .midtones: midtones
                case .highlights: highlights
                }
            }
            set {
                switch part {
                case .shadows: shadows = newValue
                case .midtones: midtones = newValue
                case .highlights: highlights = newValue
                }
            }
        }

        /// A hue alone changes nothing. It waits for some strength.
        public var isNothing: Bool { Part.allCases.allSatisfy { self[$0].strength == 0 } }
    }
}

extension Adjustments.Curve: Codable {
    /// As `[[0, 0], [400, 600], [1000, 1000]]`.
    public init(from decoder: any Decoder) throws {
        let pairs = try decoder.singleValueContainer().decode([[Int]].self)
        let isGood = pairs.isEmpty || 2...Self.most ~= pairs.count && pairs.allSatisfy { $0.count == 2 && $0.allSatisfy { 0...1000 ~= $0 } }
            && zip(pairs, pairs.dropFirst()).allSatisfy { $0[0] < $1[0] }
        // The helper draws a straight line then, too.
        self.init(isGood ? pairs.map { Point($0[0], $0[1]) } : [])
    }

    public func encode(to encoder: any Encoder) throws {
        var to = encoder.singleValueContainer()
        try to.encode(points.map { [$0.x, $0.y] })
    }
}

/// The circle that hues go around, in degrees. It is that of Oklab, which the engine uses, and not that of the
/// colour pickers of macOS.
public enum HueCircle {
    /// Red, green and blue from 0 to 1, as sRGB has them.
    public static func colour(hue: Double, chroma: Double, lightness: Double) -> (red: Double, green: Double, blue: Double) {
        let (a, b) = (chroma * cos(hue * .pi / 180), chroma * sin(hue * .pi / 180))
        let cube = { (value: Double) in value * value * value }
        let long = cube(lightness + 0.3963377774 * a + 0.2158037573 * b)
        let middle = cube(lightness - 0.1055613458 * a - 0.0638541728 * b)
        let short = cube(lightness - 0.0894841775 * a - 1.2914855480 * b)
        let shown = { (light: Double) in
            let light = max(0, min(light, 1))
            return light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
        }
        return (shown(4.0767416621 * long - 3.3077115913 * middle + 0.2309699292 * short),
                shown(-1.2684380046 * long + 2.6097574011 * middle - 0.3413193965 * short),
                shown(-0.0041960863 * long - 0.7034186147 * middle + 1.7076147010 * short))
    }
}
