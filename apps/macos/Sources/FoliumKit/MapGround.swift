import FoliumBindings
import Foundation

/// A part of the offline map that is read at once.
public struct MapCell: Hashable, Sendable {
    public let isFine: Bool
    public let column: UInt32
    public let row: UInt32
}

extension MapFrame {
    /// From here on the map is drawn in more detail.
    static let fine = 6.0

    /// The cells that a map of this size needs, and which world beside the first one each belongs to.
    public func cells(in size: CGSize, fine isFine: Bool) -> [(cell: MapCell, world: Int)] {
        let (edges, width) = (edges(in: size), Double(mapCellSize(isFine: isFine)))
        let (columns, rows) = (Int(360 / width), Int(180 / width))
        func number(_ degrees: Double) -> Int { Int((degrees / width).rounded(.down)) }
        return (number(edges.west + 180)...number(edges.east + 180)).flatMap { across in
            let world = Int((Double(across) / Double(columns)).rounded(.down))
            return (max(0, number(edges.south + 90))...min(rows - 1, number(edges.north + 90))).map { row in
                (MapCell(isFine: isFine, column: UInt32(across - world * columns), row: UInt32(row)), world)
            }
        }
    }

    public var isFine: Bool { zoom >= Self.fine }
}

/// The names of towns on the map.
public enum MapTowns {
    /// Further away there would be a few names for whole countries, and looking for them takes long.
    static let closest = 5.0

    /// The largest towns that a map of this size shows. Reading them takes a moment.
    public static func find(on frame: MapFrame, in size: CGSize) -> [MapTown] {
        guard frame.zoom >= closest else { return [] }
        let edges = frame.edges(in: size)
        func turned(_ degrees: Double) -> Double { degrees - 360 * ((degrees + 180) / 360).rounded(.down) }
        return mapTowns(south: edges.south, west: turned(edges.west), north: edges.north, east: turned(edges.east), limit: 60)
    }

    /// Those with room for their name between the labels, and where it goes.
    public static func arrange(_ towns: [MapTown], on frame: MapFrame, in size: CGSize, around labels: [MapLabel],
                               limit: Int = 12) -> [(name: String, at: CGPoint)] {
        guard frame.zoom >= closest else { return [] }
        var taken = labels.map { CGRect(x: $0.middle.x - $0.width / 2, y: $0.middle.y - 32, width: $0.width, height: 64) }
        // The credit and the buttons stay free as well.
        taken.append(CGRect(x: size.width - 52, y: 0, width: 52, height: 114))
        var shown: [(String, CGPoint)] = []
        for town in towns where shown.count < limit && !shown.contains(where: { $0.0 == town.name }) {
            let at = frame.point(Spot(town.latitude, town.longitude), in: size)
            let width = Double(town.name.count) * 8.5 + 24
            let place = CGRect(x: at.x - width / 2, y: at.y - 14, width: width, height: 28)
            guard CGRect(origin: .zero, size: size).contains(place), !taken.contains(where: place.intersects) else { continue }
            taken.append(place)
            shown.append((town.name, at))
        }
        return shown
    }
}
