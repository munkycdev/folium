import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
    import ImageIO
#endif

/// What Folium draws of one square: the water on the land, and nothing else so far (Dave, 29 December 2026, ADR 025).
public struct MapDrawing: Hashable, Sendable {
    /// In pixels from the upper left corner of the picture.
    public struct Point: Hashable, Sendable {
        public let x: Double
        public let y: Double

        public init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }
    }

    /// The width and the height of the picture, for a square of 256 points on a fine screen.
    public static let side = 512
    static let layer = "water"

    public let land: MapColour
    public let water: MapColour
    /// The edges of all water. Those of islands go round the other way, and leave the land there.
    public let shores: [[Point]]

    public init(land: MapColour, water: MapColour, shores: [[Point]]) {
        (self.land, self.water, self.shores) = (land, water, shores)
    }

    /// The square of map data that holds a square of the map. Its squares are twice as wide, and none are finer than
    /// step 15, so one serves four squares of the map, and more of them closer in.
    static func source(of tile: MapTile) -> MapTile {
        let zoom = min(max(tile.zoom - 1, 0), 15)
        return MapTile(zoom: zoom, column: tile.column >> (tile.zoom - zoom), row: tile.row >> (tile.zoom - zoom))
    }

    /// `square` is the data of `source(of: tile)`.
    init(of tile: MapTile, from square: VectorTile, in style: MapStyle) {
        let source = Self.source(of: tile)
        let parts = 1 << (tile.zoom - source.zoom)
        let (left, top) = (Double(tile.column - source.column * parts), Double(tile.row - source.row * parts))
        let side = Double(Self.side)
        var shores: [[Point]] = []
        for layer in square.layers where layer.name == Self.layer {
            let step = Double(parts) / Double(layer.extent)
            // Water under a roof or a road is marked as covered, and the style leaves it out.
            for feature in layer.features where feature.kind == .areas && feature.facts["covered"] != .flag(true) {
                shores += feature.edges.map { $0.map { Point((Double($0.x) * step - left) * side, (Double($0.y) * step - top) * side) } }
            }
        }
        // A style counts its steps for squares that are twice as wide.
        let zoom = Double(tile.zoom - 1)
        self.init(land: style.land(at: zoom), water: style.water(at: zoom), shores: shores)
    }

    #if canImport(CoreGraphics)
        /// The picture as a PNG.
        public func png() -> Data? {
            let side = Self.side
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            // Pictures count from the lower left corner here.
            context.translateBy(x: 0, y: CGFloat(side))
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(CGColor(srgbRed: land.red, green: land.green, blue: land.blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            // One path for all, so that no line shows where two waters meet.
            for shore in shores {
                context.addLines(between: shore.map { CGPoint(x: $0.x, y: $0.y) })
                context.closePath()
            }
            context.setFillColor(CGColor(srgbRed: water.red, green: water.green, blue: water.blue, alpha: water.opacity))
            context.fillPath(using: .winding)
            let png = NSMutableData()
            guard let image = context.makeImage(), let file = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(file, image, nil)
            return CGImageDestinationFinalize(file) ? png as Data : nil
        }
    #else
        /// Only a Mac draws.
        public func png() -> Data? { nil }
    #endif
}
