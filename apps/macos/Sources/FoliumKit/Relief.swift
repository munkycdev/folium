import Foundation

/// How Folium has the page of the map move (ADR 032). Points are on the map, from its upper left corner.
public enum MapOrder: Equatable, Sendable {
    /// Draws the map for the first time. Without a turn and a tilt it takes those of the style.
    case begin(MapFrame, turn: Double?, tilt: Double?)
    case show(MapFrame)
    /// Everything between these corners, with so much room around it.
    case fit(MapFrame.Corners, closest: Double, margin: CGSize)
    case press(CGPoint, isTurning: Bool)
    case move(CGPoint, isTurning: Bool)
    case release(CGPoint, isTurning: Bool)
    case pinch(by: Double, at: CGPoint)
    case twist(by: Double)
    case closer(by: Double, at: CGPoint?)
    case north
    case tilt(to: Double)

    private var words: (name: String, rest: [String: Any]) {
        func at(_ point: CGPoint?, _ rest: [String: Any] = [:]) -> [String: Any] {
            rest.merging(point.map { ["x": Double($0.x), "y": Double($0.y)] } ?? [:]) { $1 }
        }
        func frame(_ frame: MapFrame) -> [String: Any] {
            ["longitude": frame.middle.longitude, "latitude": frame.middle.latitude, "zoom": frame.zoom]
        }
        switch self {
        case .begin(let shown, let turn, let tilt):
            var rest = frame(shown)
            (rest["turn"], rest["tilt"]) = (turn, tilt)
            return ("begin", rest)
        case .show(let shown): return ("show", frame(shown))
        case .fit(let corners, let closest, let margin):
            return ("fit", ["west": corners.west, "south": corners.south, "east": corners.east, "north": corners.north,
                            "closest": closest, "across": Double(margin.width), "down": Double(margin.height)])
        case .press(let point, let isTurning): return ("press", at(point, ["isTurning": isTurning]))
        case .move(let point, let isTurning): return ("move", at(point, ["isTurning": isTurning]))
        case .release(let point, let isTurning): return ("release", at(point, ["isTurning": isTurning]))
        case .pinch(let by, let point): return ("pinch", at(point, ["by": by]))
        case .twist(let by): return ("twist", ["by": by])
        case .closer(let by, let point): return ("closer", at(point, ["by": by]))
        case .north: return ("turn", ["to": 0.0])
        case .tilt(let to): return ("tilt", ["to": to])
        }
    }

    func text(number: Int) -> String {
        let (name, rest) = words
        let all = rest.merging(["name": name, "number": number]) { $1 }
        return (try? JSONSerialization.data(withJSONObject: all)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// What the page says about the map. It comes from a part that reads data from outside, so nothing of it is taken as true
/// before it was looked at.
enum MapReport: Equatable {
    case ready
    case heard(Int)
    case camera(ReliefView)
    case heights([HeightNet])
    case drawn
    /// The page cannot go on.
    case over

    private struct Words: Decodable {
        var kind: String
        var number: Int?
        var longitude, latitude, zoom, turn, tilt, width, height: Double?
        var isMoving: Bool?
        var matrix: [Double]?
        var nets: [HeightNet]?
    }

    init?(_ text: String) {
        guard text.utf8.count < 300_000, let words = try? JSONDecoder().decode(Words.self, from: Data(text.utf8)) else { return nil }
        switch words.kind {
        case "ready": self = .ready
        case "heard": self = .heard(words.number ?? 0)
        case "drawn": self = .drawn
        case "lost", "failed": self = .over
        case "heights": self = .heights((words.nets ?? []).prefix(2).filter(\.isSound))
        case "camera":
            guard let longitude = words.longitude, let latitude = words.latitude, let zoom = words.zoom, let turn = words.turn, let tilt = words.tilt,
                  let width = words.width, let height = words.height, let matrix = words.matrix, matrix.count == 16,
                  ([longitude, latitude, zoom, turn, tilt] + matrix).allSatisfy(\.isFinite), (-90...90).contains(latitude), abs(longitude) < 100_000,
                  (1...20_000).contains(width), (1...20_000).contains(height) else { return nil }
            self = .camera(ReliefView(frame: MapFrame(middle: Spot(latitude, longitude), zoom: zoom), across: (longitude + 180) / 360, turn: turn, tilt: tilt,
                                      matrix: matrix, size: CGSize(width: width, height: height), isMoving: words.isMoving ?? false))
        default: return nil
        }
    }
}

/// Heights in metres at a net of points over a part of the world, row by row from the upper left. The edges are shares of the world.
struct HeightNet: Equatable, Sendable, Decodable {
    let left, top, right, bottom: Double
    /// Points on each side.
    let side: Int
    let heights: [Double]

    var isSound: Bool { left < right && top < bottom && (2...100).contains(side) && heights.count == side * side && heights.allSatisfy { abs($0) < 100_000 } }

    /// Between four points of the net, or nil beside it.
    func height(_ x: Double, _ y: Double) -> Double? {
        // The net may lie on another copy of the world.
        let x = x + ((left + right) / 2 - x).rounded()
        let (across, down) = ((x - left) / (right - left) * Double(side - 1), (y - top) / (bottom - top) * Double(side - 1))
        guard across >= 0, down >= 0, across <= Double(side - 1), down <= Double(side - 1) else { return nil }
        let (column, row) = (min(Int(across), side - 2), min(Int(down), side - 2))
        let (right, below) = (across - Double(column), down - Double(row))
        func at(_ column: Int, _ row: Int) -> Double { heights[row * side + column] }
        let upper = at(column, row) * (1 - right) + at(column + 1, row) * right
        let lower = at(column, row + 1) * (1 - right) + at(column + 1, row + 1) * right
        return upper * (1 - below) + lower * below
    }
}

/// How the page shows the map now: where it is, from which side, and how a point of the world comes onto the screen.
public struct ReliefView: Equatable, Sendable {
    public let frame: MapFrame
    /// The middle in shares of the world. The engine counts on when somebody goes around it, so this can be below 0 and above 1.
    let across: Double
    /// Which way is up, in degrees from north to east, and how far the map is tilted, from 0 for straight down.
    public let turn, tilt: Double
    /// From shares of the world to the screen, column by column, as graphics chips have it.
    let matrix: [Double]
    let size: CGSize
    /// Whether it is on its way to somewhere else.
    let isMoving: Bool

    /// Where a spot at this height is on the map. Nil if it is behind the one who looks.
    func point(_ spot: Spot, height: Double) -> CGPoint? {
        let share = MapFrame.world(spot.latitude, spot.longitude)
        let x = share.x + (across - share.x).rounded()
        // The engine measures heights as wide as metres are in the middle of the map.
        let up = height / (40_075_016.68 * cos(frame.middle.latitude * .pi / 180))
        func along(_ row: Int) -> Double { matrix[row] * x + matrix[4 + row] * share.y + matrix[8 + row] * up + matrix[12 + row] }
        let depth = along(3)
        guard depth > 0 else { return nil }
        let point = CGPoint(x: (along(0) / depth + 1) / 2 * size.width, y: (1 - along(1) / depth) / 2 * size.height)
        return point.x.isFinite && point.y.isFinite ? point : nil
    }
}
