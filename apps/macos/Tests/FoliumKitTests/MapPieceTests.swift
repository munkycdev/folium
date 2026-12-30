@testable import FoliumMapTiler
import Foundation
import Testing

/// What the page of the map can ask for, and what it learns from a style (ADR 032).
struct MapPieceTests {
    @Test func eachPieceHasOneName() {
        for name in ["style", "squares/v4", "squares/contours-v2/9/79/177", "squares/terrain-rgb-v2/0/0/0.webp", "squares/a/22/4194303/0.png", "signs/misc/sprite.json", "signs/general/sprite@2x.png",
                     "letters/Open Sans Bold,Noto Sans Bold/0-255.pbf", "letters/a/65280-65535.pbf"] {
            #expect(MapPiece(name)?.name == name)
        }
    }

    @Test func nothingElseHasAName() {
        for name in ["", "/", "Style", "style/", "/style", "style?key=1", "squares", "squares/", "squares/..", "squares/../v4", "squares/v4/tiles.json", "squares/v4/1/2/0", "squares/v4/1/0/-1", "squares/v4/-1/0/0",
                     "squares/v4/23/0/0", "squares/v4/99999999999999999999/0/0", "squares/v4/1/01/0", "squares/v4/1/+1/0", "squares/v4/1/0/0.", "squares/v4/1/0/0.exe", "squares/v4/1/0/0.png.png", "squares/v4/1/0/0?a=b",
                     "squares/v%2e/1/0/0", "squares/v4/1/0/0/0", "squares/\(String(repeating: "a", count: 65))", "signs/misc/sprite", "signs/misc/other.png", "signs/../sprite.png", "letters/../0-255.pbf", "letters/a/1-256.pbf",
                     "letters/a/0-256.pbf", "letters/a/65536-65791.pbf", "letters/a/0-255", "letters/a.b/0-255.pbf", "letters/a/b/0-255.pbf", "https://example.com/", "maps/other/style.json", "sprites/misc/sprite.png"] {
            #expect(MapPiece(name) == nil, "\(name)")
        }
    }

    private let key = "secret-key-1"
    private func style(_ text: String) throws -> [String: Any]? {
        try MapStyle.style(Data(text.utf8), without: key).map { try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
    }

    @Test func everyAddressOfAStyleLeadsToFolium() throws {
        let made = try #require(try style("""
            {"version": 8, "id": "x", "metadata": {"a": "\(key)"}, "projection": {"type": "globe"}, "center": [1, 2], "zoom": 3, "pitch": 35, "bearing": 7,
             "glyphs": "https://api.maptiler.com/fonts/{fontstack}/{range}.pbf?key=\(key)", "terrain": {"source": "ground", "exaggeration": 1.5},
             "sprite": [{"id": "misc", "url": "https://api.maptiler.com/sprites/misc/sprite"}, {"id": "other", "url": "https://example.com/sprite"}],
             "sources": {"ground": {"type": "raster-dem", "url": "https://api.maptiler.com/tiles/terrain-rgb-v2/tiles.json?key=\(key)"},
                         "photos": {"type": "raster", "tiles": ["https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key=\(key)"], "tileSize": 512},
                         "own": {"type": "geojson", "data": {"type": "Point", "coordinates": [1, 2]}}, "far": {"type": "geojson", "data": "https://example.com/a.json"},
                         "strange": {"type": "vector", "url": "https://example.com/tiles/v4/tiles.json"}, "video": {"type": "video", "urls": []}},
             "layers": [{"id": "a", "type": "background"}, {"id": "b", "source": "ground"}, {"id": "c", "source": "strange"}, {"id": "d", "source": "far"}, {"id": "e", "source": "own"}]}
            """))
        #expect(Set(made.keys) == ["version", "pitch", "bearing", "glyphs", "sprite", "terrain", "sources", "layers"])
        let sources = try #require(made["sources"] as? [String: [String: Any]])
        #expect(Set(sources.keys) == ["ground", "photos", "own"])
        #expect(sources["ground"]?["url"] as? String == "folium-map://page/data/squares/terrain-rgb-v2")
        #expect(sources["photos"]?["tiles"] as? [String] == ["folium-map://page/data/squares/satellite-v2/{z}/{x}/{y}.jpg"] && sources["photos"]?["tileSize"] as? Int == 512)
        #expect((made["layers"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["a", "b", "e"])
        #expect(made["sprite"] as? [[String: String]] == [["id": "misc", "url": "folium-map://page/data/signs/misc/sprite"]])
        #expect(made["glyphs"] as? String == "folium-map://page/data/letters/{fontstack}/{range}.pbf")
        #expect(made["pitch"] as? Int == 35 && (made["terrain"] as? [String: Any])?["exaggeration"] as? Double == 1.5)
    }

    @Test func aSourceWithTwoAddressesKeepsNone() throws {
        let made = try #require(try style(#"{"version": 8, "layers": [], "sources": {"a": {"type": "vector", "url": "https://api.maptiler.com/tiles/v4/tiles.json", "tiles": ["https://example.com/{z}/{x}/{y}"], "logo": "https://example.com/a.png", "maxzoom": 9}}}"#))
        let source = try #require((made["sources"] as? [String: [String: Any]])?["a"])
        #expect(Set(source.keys) == ["type", "url", "maxzoom"] && source["url"] as? String == "folium-map://page/data/squares/v4")
    }

    @Test func aStyleWithTheKeyInAnotherPlaceIsNotHandedOn() throws {
        for value in [key, "a \(key) b", "secret%2Dkey-1", "https://api.maptiler.com/x?key=\(key)"] {
            for layer in [#"{"id": "\#(value)"}"#, #"{"paint": {"a": ["b", {"c": "\#(value)"}]}}"#, #"{"\#(value)": 1}"#] {
                #expect(try style(#"{"version": 8, "sources": {}, "layers": [\#(layer)]}"#) == nil, "\(layer)")
            }
        }
        // JSON has more than one way to write the same letters.
        #expect(try style(#"{"version": 8, "sources": {}, "layers": [{"id": "\u0073ecret-key-1"}]}"#) == nil)
    }

    @Test func whatIsNoStyleIsNotHandedOn() throws {
        for text in ["", "[]", "{}", #"{"version": 7, "sources": {}, "layers": []}"#, #"{"version": 8, "layers": []}"#, #"{"version": 8, "sources": {}}"#, #"{"version": 8, "sources": {"a": 1}, "layers": []}"#] {
            #expect(try style(text) == nil, "\(text)")
        }
    }

    @Test func aSetOfSquaresKeepsWhatIsNeededToReadThem() throws {
        let made = try #require(MapStyle.squares(Data("""
            {"tiles": ["https://api.maptiler.com/tiles/terrain-rgb-v2/{z}/{x}/{y}.webp?key=\(key)"], "minzoom": 0, "maxzoom": 14, "tileSize": 512, "encoding": "mapbox", "attribution": "<a href=x>\(key)</a>", "logo": "x"}
            """.utf8), without: key))
        let facts = try #require(JSONSerialization.jsonObject(with: made) as? [String: Any])
        #expect(Set(facts.keys) == ["tilejson", "tiles", "minzoom", "maxzoom", "tileSize", "encoding"] && facts["tiles"] as? [String] == ["folium-map://page/data/squares/terrain-rgb-v2/{z}/{x}/{y}.webp"])
        for address in ["https://example.com/tiles/v4/{z}/{x}/{y}", "https://api.maptiler.com/tiles/v4/{z}/{y}/{x}", "https://api.maptiler.com/tiles/../{z}/{x}/{y}", "https://api.maptiler.com/tiles/v4/{z}/{x}/{y}.exe", "https://api.maptiler.com.example.com/tiles/v4/{z}/{x}/{y}"] {
            #expect(MapStyle.squares(Data(#"{"tiles": ["\#(address)"]}"#.utf8), without: key) == nil, "\(address)")
        }
    }
}
