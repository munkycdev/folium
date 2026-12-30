@testable import FoliumKit
@testable import FoliumMapTiler
import Foundation
import Testing
#if canImport(CoreGraphics)
    import CoreGraphics
    import ImageIO
#endif

/// The colours of a made up style, and what Folium draws of made up map data.
struct MapDrawingTests {
    static func style(land: String = ##""#ffffff""##, water: String = ##""#000000""##) -> MapStyle? {
        MapStyle(Data("""
        {"version": 8, "layers": [
          {"id": "hidden", "type": "background", "layout": {"visibility": "none"}, "paint": {"background-color": "#ff0000"}},
          {"id": "ground", "type": "background", "paint": {"background-color": \(land)}},
          {"id": "park", "type": "fill", "source-layer": "park", "paint": {"fill-color": "#00ff00"}},
          {"id": "river", "type": "line", "source-layer": "water", "paint": {"line-color": "#00ff00"}},
          {"id": "sea", "type": "fill", "source-layer": "water", "layout": {"visibility": "visible"}, "paint": {"fill-color": \(water)}},
          {"id": "reef", "type": "fill", "source-layer": "water", "paint": {"fill-color": "#00ff00"}}
        ]}
        """.utf8))
    }

    func isNear(_ colour: MapColour?, _ red: Int, _ green: Int, _ blue: Int, _ opacity: Double = 1) -> Bool {
        guard let colour else { return false }
        func isClose(_ part: Double, _ wanted: Int) -> Bool { abs(part * 255 - Double(wanted)) < 0.6 }
        guard isClose(colour.red, red), isClose(colour.green, green), isClose(colour.blue, blue) else { return false }
        return abs(colour.opacity - opacity) < 0.001
    }

    // MARK: The style

    @Test func coloursAreReadInEachWayAStyleWritesThem() {
        #expect(isNear(MapColour("#3366cc"), 51, 102, 204) && isNear(MapColour("#36C"), 51, 102, 204) && isNear(MapColour("#3366cc80"), 51, 102, 204, 128 / 255))
        #expect(isNear(MapColour("rgb(51, 102, 204)"), 51, 102, 204) && isNear(MapColour("rgba(51,102,204,0.5)"), 51, 102, 204, 0.5))
        #expect(isNear(MapColour("hsl(220, 60%, 50%)"), 51, 102, 204) && isNear(MapColour("hsla(220,60%,50%,.3)"), 51, 102, 204, 0.3) && isNear(MapColour("hsl(-140 60% 50% / 30%)"), 51, 102, 204, 0.3))
        for text in ["", "#", "#12", "#12345", "#gggggg", "#+12345", "rgb(1,2)", "rgb(a,b,c)", "hsl(nan,1%,1%)", "hsl(1,inf%,1%)", "lab(1,2,3)", "rgb(1,2,3", ")("] {
            #expect(MapColour(text) == nil, "\(text)")
        }
    }

    @Test func aColourChangesWithTheZoomBetweenItsStops() throws {
        let slope = try #require(Self.style(land: ##"["interpolate", ["linear"], ["zoom"], 4, "#000000", 8, "#ffffff"]"##, water: ##"["interpolate", ["exponential", 2], ["zoom"], 0, "#000000", 2, "#ffffff"]"##))
        for (zoom, grey) in [(-1.0, 0), (4, 0), (5, 64), (6, 128), (8, 255), (22, 255)] { #expect(isNear(slope.land(at: zoom), grey, grey, grey), "\(zoom)") }
        #expect(isNear(slope.water(at: 1), 85, 85, 85), "a third of the way, because each step is twice as long")
        let old = try #require(Self.style(land: ##"{"stops": [[4, "#000000"], [8, "#ffffff"]]}"##))
        #expect(isNear(old.land(at: 6), 128, 128, 128))
    }

    @Test func aColourCanJumpAndACurveIsAStraightLine() throws {
        let style = try #require(Self.style(land: ##"["step", ["zoom"], "#aaaaaa", 10, "#bbbbbb", 12, "#cccccc"]"##, water: ##"["interpolate", ["cubic-bezier", 0.4, 0, 0.6, 1], ["zoom"], 0, "#000000", 2, "#ffffff"]"##))
        for (zoom, grey) in [(-1.0, 0xAA), (9.9, 0xAA), (10, 0xBB), (11, 0xBB), (22, 0xCC)] { #expect(isNear(style.land(at: zoom), grey, grey, grey), "\(zoom)") }
        #expect(isNear(style.water(at: 1), 128, 128, 128))
    }

    @Test(.timeLimit(.minutes(1))) func aDeepExpressionIsReadOnce() {
        #expect(Self.style(land: String(repeating: "[", count: 400) + ##""#ffffff""## + String(repeating: "]", count: 400)) != nil)
    }

    /// The last colour of such an expression is the one for everything else.
    @Test func ofAnUnknownExpressionTheLastColourIsTaken() throws {
        let style = try #require(Self.style(water: ##"["match", ["get", "class"], "lake", "#111111", "#222222"]"##))
        #expect(isNear(style.water(at: 3), 34, 34, 34))
    }

    @Test func theLandIsTheGroundAndTheWaterTheFirstAreaOfTheWater() throws {
        let style = try #require(Self.style())
        #expect(isNear(style.land(at: 0), 255, 255, 255) && isNear(style.water(at: 0), 0, 0, 0))
    }

    @Test func withoutBothColoursThereIsNoStyle() {
        for text in ["", "[]", "{}", "null", #"{"layers": 1}"#, #"{"layers": [1, null, {}]}"#] { #expect(MapStyle(Data(text.utf8)) == nil, "\(text)") }
        for colour in ["1", "null", "[]", "{}", #""nonsense""#, #"["interpolate"]"#, #"["interpolate", ["linear"], ["zoom"], "a", "b", "c"]"#,
                       ##"["interpolate", ["linear"], ["zoom"], 8, "#fff", 4, "#000"]"##, ##"["interpolate", ["exponential", 0], ["zoom"], 1, "#fff", 4, "#000"]"##,
                       ##"["interpolate", ["exponential", 1e200], ["zoom"], 1, "#fff", 4, "#000"]"##, ##"["step", ["zoom"]]"##] {
            #expect(Self.style(land: colour) == nil && Self.style(water: colour) == nil, "\(colour)")
        }
    }

    // MARK: The drawing

    func drawing(_ zoom: Int, _ column: Int, _ row: Int, _ features: [(Int, [String: Any], [[(Int, Int)]])]) throws -> MapDrawing {
        let square = try #require(VectorTile(Made.layer("water", features), only: ["water"]))
        return MapDrawing(of: MapTile(zoom: zoom, column: column, row: row), from: square, in: try #require(Self.style()))
    }

    @Test func theDataCoverFourSquaresOfTheMap() throws {
        let shore = [(2048, 1024), (4096, 1024), (4096, 3072)]
        #expect(try drawing(10, 1, 0, [(3, [:], [shore])]).shores == [[.init(0, 256), .init(512, 256), .init(512, 768)]])
        #expect(try drawing(10, 0, 1, [(3, [:], [shore])]).shores == [[.init(512, -256), .init(1024, -256), .init(1024, 256)]])
        #expect(try drawing(0, 0, 0, [(3, [:], [shore])]).shores == [[.init(256, 128), .init(512, 128), .init(512, 384)]], "the whole earth is one square")
        #expect(try drawing(17, 3, 0, [(3, [:], [[(3072, 0), (4096, 0), (4096, 1024)]])]).shores == [[.init(0, 0), .init(512, 0), .init(512, 512)]], "beyond the finest step")
    }

    @Test func theColoursAreThoseOfTheSameSizeInTheStyle() throws {
        let square = try #require(VectorTile(Data(), only: ["water"]))
        let style = try #require(Self.style(land: ##"["interpolate", ["linear"], ["zoom"], 4, "#000000", 8, "#ffffff"]"##))
        #expect(isNear(MapDrawing(of: MapTile(zoom: 7, column: 0, row: 0), from: square, in: style).land, 128, 128, 128))
    }

    @Test func linesAndCoveredWaterAreLeftOut() throws {
        let shore = [(0, 0), (9, 0), (9, 9)]
        #expect(try drawing(1, 0, 0, [(2, [:], [shore]), (3, ["covered": true], [shore]), (3, ["covered": false], [shore])]).shores.count == 1)
    }

    #if canImport(CoreGraphics)
        /// The colours of the pixels, from the upper left.
        func pixels(_ png: Data) throws -> (Int, Int) -> [UInt8] {
            let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 512 && image.height == 512)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            let bytes = [UInt8](UnsafeRawBufferPointer(start: try #require(context.data), count: 512 * 2048))
            return { x, y in Array(bytes[(y * 2048 + x * 4)..<(y * 2048 + x * 4 + 3)]) }
        }

        @Test func thePictureHasWaterLandAndIslandsWhereTheyBelong() throws {
            // The sea in the upper half with an island in it, and a lake on the island.
            let drawing = try drawing(0, 0, 0, [
                (3, [:], [[(-64, -64), (4160, -64), (4160, 2048), (-64, 2048)], [(1024, 512), (1024, 1536), (3072, 1536), (3072, 512)]]),
                (3, [:], [[(1800, 900), (2200, 900), (2200, 1100), (1800, 1100)]]),
            ])
            let pixel = try pixels(try #require(drawing.png()))
            for (x, y, isWater) in [(0, 0, true), (511, 0, true), (20, 128, true), (256, 80, false), (250, 125, true), (380, 128, false), (0, 255, true), (0, 256, false), (511, 511, false)] {
                #expect(pixel(x, y) == (isWater ? [0, 0, 0] : [255, 255, 255]), "\(x) \(y)")
            }
        }

        @Test func noLineShowsWhereTwoWatersMeet() throws {
            let (left, right) = ([(0, 0), (1337, 0), (2001, 4096), (0, 4096)], [(1337, 0), (4096, 0), (4096, 4096), (2001, 4096)])
            let pixel = try pixels(try #require(try drawing(0, 0, 0, [(3, [:], [left]), (3, [:], [right])]).png()))
            #expect((0..<512).allSatisfy { y in (150..<270).allSatisfy { pixel($0, y) == [0, 0, 0] } })
        }

        @Test func thePictureIsOneThatFoliumAccepts() throws {
            #expect(MapLink.isSquare(try #require(try drawing(0, 0, 0, []).png())))
        }
    #endif
}
