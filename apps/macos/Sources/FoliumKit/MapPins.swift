import FoliumBindings
import Foundation

/// A place of the library on the map.
public struct MapPin: Identifiable, Equatable, Sendable {
    /// Its number in the whole library, that with the most photos first.
    public let number: Int
    public let place: PlaceInfo
    /// How many photos of the present view were taken there.
    public let photos: Int
    /// The photo that stands for them.
    public let capture: Int64

    public var id: Int64 { place.id }
    public var spot: Spot { place.spot }
}

/// A picture with a name on the map. It stands for one place, or for several that would cover each other.
public struct MapLabel: Identifiable, Equatable, Sendable {
    /// The first one gives the name and the picture.
    public internal(set) var pins: [MapPin]
    /// Where the place is.
    public let spot: CGPoint
    /// The middle of the label, which can stand a little higher or lower to leave room for another.
    public let middle: CGPoint
    public let width: Double

    public var id: Int64 { pins[0].id }
    public var photos: Int { pins.reduce(0) { $0 + $1.photos } }

    /// The picture, the name and the space around them.
    static let height = 64.0
    static let widths = 54.0...158.0
    /// How far from its place a label may stand.
    static let reach = 44.0

    /// Arranges pins on a map of this size. The chosen place comes first, then those with more photos.
    public static func arrange(_ pins: [MapPin], chosen: Int64?, on frame: MapFrame, in size: CGSize) -> [MapLabel] {
        arrange(pins, chosen: chosen, in: size) { frame.point($0.spot, in: size) }
    }

    /// The same for any map that knows where a pin stands on it, or that it does not show it.
    static func arrange(_ pins: [MapPin], chosen: Int64?, in size: CGSize, at place: (MapPin) -> CGPoint?) -> [MapLabel] {
        let map = CGRect(origin: .zero, size: size)
        let found = pins.compactMap { pin in place(pin).flatMap { map.contains($0) ? (pin: pin, spot: $0) : nil } }.sorted { one, other in
            let (a, b) = (one.pin, other.pin)
            return (a.id == chosen ? 0 : 1, -a.photos, a.number) < (b.id == chosen ? 0 : 1, -b.photos, b.number)
        }
        var labels: [MapLabel] = []
        for (pin, spot) in found {
            // Six points for each letter is a little more than the font needs.
            let wide = Double(pin.place.title.count + 3 + "\(pin.photos)".count) * 6.1 + 22
            let width = min(max(wide, widths.lowerBound), widths.upperBound)
            if let middle = room(for: spot, width, among: labels, in: size) {
                labels.append(MapLabel(pins: [pin], spot: spot, middle: middle, width: width))
            } else if let nearest = labels.indices.min(by: { labels[$0].spot.distance(to: spot) < labels[$1].spot.distance(to: spot) }) {
                labels[nearest].pins.append(pin)
            }
        }
        return labels
    }

    /// The closest free place for a label, or nil if there is none nearby.
    private static func room(for spot: CGPoint, _ width: Double, among labels: [MapLabel], in size: CGSize) -> CGPoint? {
        func inside(_ value: Double, _ room: Double, _ whole: Double) -> Double { min(max(value, room / 2), max(room / 2, whole - room / 2)) }
        let (x, start) = (inside(spot.x, width, size.width), inside(spot.y, height, size.height))
        // Two places that nearly touch cannot be told apart by their labels.
        if labels.contains(where: { $0.spot.distance(to: spot) < 24 }) { return nil }
        for step in stride(from: 0, through: reach, by: 4) {
            for way in step == 0 ? [0] : [step, -step] {
                let y = start + way
                guard inside(y, height, size.height) == y, abs(y - spot.y) <= reach else { continue }
                let isFree = labels.allSatisfy {
                    abs($0.middle.x - x) >= ($0.width + width) / 2 || abs($0.middle.y - y) >= height
                }
                if isFree { return CGPoint(x: x, y: y) }
            }
        }
        return nil
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> Double { hypot(x - other.x, y - other.y) }
}

/// The days below the map.
public struct MapDay: Identifiable, Equatable, Sendable {
    /// `2025-10-10`
    public let id: String
    /// For each two hours, how many photos the library has and how many of them match.
    public let bars: [(all: Int, found: Int)]
    public var all: Int { bars.reduce(0) { $0 + $1.all } }
    public var found: Int { bars.reduce(0) { $0 + $1.found } }

    static let hours = 2

    init(_ day: String, all: [LibraryDay], found: [LibraryDay]) {
        id = day
        var bars = [(all: Int, found: Int)](repeating: (0, 0), count: 24 / Self.hours)
        func bar(_ hour: LibraryDay) -> Int { min(23, Int(hour.day.dropFirst(11).prefix(2)) ?? 0) / Self.hours }
        for hour in all { bars[bar(hour)].all += Int(hour.captures) }
        for hour in found { bars[bar(hour)].found += Int(hour.captures) }
        self.bars = bars
    }

    public static func == (a: MapDay, b: MapDay) -> Bool {
        a.id == b.id && a.bars.elementsEqual(b.bars) { $0 == $1 }
    }

    /// The latest six of these days, or those around the chosen one. They come in the order of time.
    static func shown(of days: [String], chosen: String?, limit: Int = 6) -> [String] {
        let latest = days.filter { !$0.isEmpty }.sorted(by: >)
        let last = chosen.flatMap(latest.firstIndex(of:)).map { max(0, $0 - limit + 1) } ?? 0
        return latest.dropFirst(last).prefix(limit).reversed()
    }
}
