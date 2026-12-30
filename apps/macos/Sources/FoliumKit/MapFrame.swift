import Foundation

/// A place on the earth in degrees.
public struct Spot: Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(_ latitude: Double, _ longitude: Double) { (self.latitude, self.longitude) = (latitude, longitude) }

    /// How far it is to another one, in kilometres.
    func distance(to other: Spot) -> Double {
        let (here, there) = (latitude * .pi / 180, other.latitude * .pi / 180)
        let (north, east) = (sin((there - here) / 2), sin((other.longitude - longitude) * .pi / 360))
        return 12_742 * asin(min(1, (north * north + cos(here) * cos(there) * east * east).squareRoot()))
    }
}

/// The part of the world that a map shows: what is in its middle, and how close it is.
///
/// It is the projection of all online maps, a square that is 256 points wide at zoom 0 and twice as
/// wide with each step, so that pictures from one of them fit exactly.
public struct MapFrame: Equatable, Sendable {
    /// Below 1 the world would be shown three times beside itself.
    public static let zooms = 1.0...17.0
    /// The room that a pin needs around it, from the edge of the map.
    static let margin = CGSize(width: 58, height: 44)

    public private(set) var zoom: Double
    /// The middle, in shares of the world: from the date line to the east, and from the top down.
    private(set) var x: Double
    private(set) var y: Double

    /// What a map without any place shows.
    public static let everything = MapFrame(middle: Spot(25, 0), zoom: 1.6)

    public init(middle: Spot, zoom: Double) {
        (x, y) = Self.share(middle)
        self.zoom = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
    }

    /// A part of the world in degrees. The east is above 180 if the date line lies in between.
    public struct Corners: Equatable, Sendable { public let west, south, east, north: Double }

    /// The part that has all of these spots on it, in shares of the world. The way over the date line is taken if that is shorter.
    private static func reach(of spots: [Spot]) -> (start: Double, width: Double, top: Double, bottom: Double)? {
        let shares = spots.map(share)
        guard let top = shares.map(\.y).min(), let bottom = shares.map(\.y).max() else { return nil }
        let across = shares.map(\.x).sorted()
        // Everything lies on the way around the earth that leaves the widest gap out.
        var (start, width) = (across[0], across[across.count - 1] - across[0])
        for (last, next) in zip(across, across.dropFirst()) where 1 - (next - last) < width {
            (start, width) = (next, 1 - (next - last))
        }
        return (start, width, top, bottom)
    }

    static func corners(of spots: [Spot]) -> Corners? {
        reach(of: spots).map { Corners(west: $0.start * 360 - 180, south: spot(0, $0.bottom).latitude, east: ($0.start + $0.width) * 360 - 180, north: spot(0, $0.top).latitude) }
    }

    /// The closest map of this size that has all of these spots on it.
    public init?(around spots: [Spot], in size: CGSize, closest: Double = 12) {
        guard let (start, width, top, bottom) = Self.reach(of: spots), size.width > 0, size.height > 0 else { return nil }
        func zoom(_ room: Double, _ share: Double) -> Double { share > 0 ? log2(max(1, room) / 256 / share) : .infinity }
        let fits = min(zoom(size.width - 2 * Self.margin.width, width), zoom(size.height - 2 * Self.margin.height, bottom - top))
        self.init(middle: Spot(0, 0), zoom: min(fits, closest))
        (x, y) = ((start + width / 2).truncatingRemainder(dividingBy: 1), (top + bottom) / 2)
    }

    private static func share(_ spot: Spot) -> (x: Double, y: Double) {
        // The projection has no poles.
        let s = sin(max(-85, min(spot.latitude, 85)) * .pi / 180)
        return ((spot.longitude + 180) / 360, 0.5 - log((1 + s) / (1 - s)) / (4 * .pi))
    }

    /// The same as `share`, for the lines of the map.
    public static func world(_ latitude: Double, _ longitude: Double) -> CGPoint {
        let share = share(Spot(latitude, longitude))
        return CGPoint(x: share.x, y: share.y)
    }

    private static func spot(_ x: Double, _ y: Double) -> Spot {
        Spot(atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, (x - x.rounded(.down)) * 360 - 180)
    }

    public var middle: Spot { Self.spot(x, y) }

    /// How many points the whole world is wide.
    public var scale: Double { 256 * pow(2, zoom) }

    /// Where a spot is on a map of this size, from its upper left corner. Of a world that is shown
    /// more than once, the copy that is closest to the middle.
    public func point(_ spot: Spot, in size: CGSize) -> CGPoint {
        let share = Self.share(spot)
        let across = share.x - x
        return CGPoint(x: size.width / 2 + (across - across.rounded()) * scale, y: size.height / 2 + (share.y - y) * scale)
    }

    public func contains(_ spot: Spot, in size: CGSize) -> Bool {
        CGRect(origin: .zero, size: size).contains(point(spot, in: size))
    }

    /// The upper left corner of the world, for the copy that begins last before the left edge of the map.
    public func origin(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 - x * scale, y: size.height / 2 - y * scale)
    }

    /// The degrees at the edges of a map of this size. The west can be below -180 and the east above 180.
    public func edges(in size: CGSize) -> (south: Double, west: Double, north: Double, east: Double) {
        let (across, down) = (size.width / 2 / scale, size.height / 2 / scale)
        return (Self.spot(0, y + down).latitude, (x - across) * 360 - 180, Self.spot(0, y - down).latitude, (x + across) * 360 - 180)
    }

    // MARK: Moving

    /// Moves what is shown, as a drag does. The map ends at the top and the bottom of the world.
    public mutating func drag(by way: CGSize, in size: CGSize) {
        x -= way.width / scale
        x -= x.rounded(.down)
        y -= way.height / scale
        stay(in: size)
    }

    /// Comes closer by so many steps, or goes away. What is at `point` stays there.
    public mutating func zoom(by steps: Double, at point: CGPoint? = nil, in size: CGSize) {
        let (across, down) = ((point?.x ?? size.width / 2) - size.width / 2, (point?.y ?? size.height / 2) - size.height / 2)
        let before = scale
        zoom = min(max(zoom + steps, Self.zooms.lowerBound), Self.zooms.upperBound)
        x += across / before - across / scale
        x -= x.rounded(.down)
        y += down / before - down / scale
        stay(in: size)
    }

    private mutating func stay(in size: CGSize) {
        let half = min(0.5, size.height / 2 / scale)
        y = min(max(y, half), 1 - half)
    }
}
