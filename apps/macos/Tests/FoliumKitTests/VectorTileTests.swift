import FoliumMapTiler
import Foundation
import Testing

/// Squares of map data, made here.
struct VectorTileTests {
    @Test func anAreaWithAHoleIsReadWithItsFacts() throws {
        let water = Made.layer("water", [(3, ["class": "lake", "intermittent": 1], [
            [(0, 0), (4096, 0), (4096, 4096), (0, 4096)], [(1000, 1000), (1000, 3000), (3000, 3000), (3000, 1000)],
        ])])
        let tile = try #require(VectorTile(water + Made.layer("transportation", [(2, [:], [[(0, 0), (9, 9)]])]), only: ["water"]))
        #expect(tile.layers.map(\.name) == ["water"], "only what is asked for is read")
        let layer = try #require(tile.layers.first)
        let lake = try #require(layer.features.first)
        #expect(layer.extent == 4096 && lake.kind == .areas)
        #expect(lake.facts == ["class": .text("lake"), "intermittent": .number(1)])
        #expect(lake.edges.map(\.count) == [4, 4])
        #expect(lake.edges[1][2] == .init(3000, 3000))
    }

    @Test func shapesMayReachOverTheEdge() throws {
        let tile = try #require(VectorTile(Made.layer("water", [(3, [:], [[(-64, -64), (4160, -64), (4160, 4160)]])]), only: ["water"]))
        #expect(tile.layers[0].features[0].edges == [[.init(-64, -64), .init(4160, -64), .init(4160, 4160)]])
    }

    @Test func anEmptySquareHasNoLayers() throws {
        #expect(try #require(VectorTile(Data(), only: ["water"])).layers.isEmpty)
    }

    /// It comes from outside. Whatever it is, it is turned down or read, and never stops the program.
    @Test func whatIsCutOffOrChangedDoesNoHarm() {
        let whole = Made.layer("water", [(3, ["class": "ocean"], [[(0, 0), (4096, 0), (4096, 4096), (0, 4096)]])])
        for length in 1..<whole.count { #expect(VectorTile(whole.prefix(length), only: ["water"]) == nil, "\(length)") }
        for index in whole.indices {
            for value in [0, 1, 0x7F, 0x80, 0xFF] as [UInt8] {
                var changed = whole
                changed[index] = value
                _ = VectorTile(changed, only: ["water"])
            }
        }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 { _ = VectorTile(Data((0..<Int.random(in: 1...60, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }), only: ["water"]) }
    }

    @Test func whatPretendsToBeEnormousIsTurnedDown() {
        // A line with 500 million corners, of which none is there, one that leaves the earth, and an extent of nothing.
        let many = Made.message([(1, "water"), (2, Made.message([(3, 2), (4, Data(Made.number(UInt64(500_000_000) << 3 | 2)))]))])
        #expect(VectorTile(Made.message([(3, many)]), only: ["water"]) == nil)
        #expect(VectorTile(Made.layer("water", [(3, [:], [[(0, 0), (1 << 30, 0), (0, 1 << 30)]])]), only: ["water"]) == nil)
        // The furthest step to the left there is. Its distance is no number any more.
        let far = Data(Made.number(1 << 3 | 1) + Made.number(.max) + Made.number(.max))
        #expect(VectorTile(Made.message([(3, Made.message([(1, "water"), (2, Made.message([(3, 3), (4, far)]))]))]), only: ["water"]) == nil)
        #expect(VectorTile(Made.message([(3, Made.message([(1, "water"), (5, 0)]))]), only: ["water"]) == nil)
        #expect(VectorTile(Data(count: 8_000_001), only: ["water"]) == nil)
    }
}

/// Writes squares of map data.
enum Made {
    static func number(_ value: UInt64) -> [UInt8] {
        var (value, bytes) = (value, [UInt8]())
        while value > 127 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    static func message(_ fields: [(Int, Any)]) -> Data {
        var data = Data()
        for (number, value) in fields {
            if let value = value as? Int {
                data += Self.number(UInt64(number) << 3) + Self.number(UInt64(value))
            } else {
                let bytes = (value as? String).map { Data($0.utf8) } ?? value as! Data
                data += Self.number(UInt64(number) << 3 | 2) + Self.number(UInt64(bytes.count)) + bytes
            }
        }
        return data
    }

    private static func step(_ value: Int) -> [UInt8] { number(UInt64(bitPattern: Int64(value << 1 ^ value >> 63))) }

    /// A layer with features of a kind (2 lines, 3 areas), with facts and edges.
    static func layer(_ name: String, _ features: [(Int, [String: Any], [[(Int, Int)]])]) -> Data {
        var (keys, values, parts): ([String], [Data], [Data]) = ([], [], [])
        for (kind, facts, edges) in features {
            var tags: [UInt8] = []
            for (key, value) in facts.sorted(by: { $0.key < $1.key }) {
                tags += number(UInt64(keys.count)) + number(UInt64(values.count))
                keys.append(key)
                values.append(message([value is Bool ? (7, value as! Bool ? 1 : 0) : (value is String ? 1 : 5, value)]))
            }
            var (shape, x, y): ([UInt8], Int, Int) = ([], 0, 0)
            for edge in edges {
                for (index, corner) in edge.enumerated() {
                    if index == 0 { shape += number(1 << 3 | 1) }
                    if index == 1 { shape += number(UInt64(edge.count - 1) << 3 | 2) }
                    shape += step(corner.0 - x) + step(corner.1 - y)
                    (x, y) = corner
                }
                if kind == 3 { shape += number(1 << 3 | 7) }
            }
            parts.append(message([(2, Data(tags)), (3, kind), (4, Data(shape))]))
        }
        var fields: [(Int, Any)] = [(15, 2), (1, name)]
        for part in parts { fields.append((2, part)) }
        for key in keys { fields.append((3, key)) }
        for value in values { fields.append((4, value)) }
        fields.append((5, 4096))
        let layer = message(fields)
        return message([(3, layer)])
    }
}
