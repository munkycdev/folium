import Foundation

/// A square of map data, as MapTiler sends it for custom maps: shapes with a few facts, and no colours. The format is the
/// Mapbox Vector Tile, version 2. It comes from outside, so everything in it is counted and measured before it is used,
/// and what does not fit makes the whole square unusable. Nothing here goes online.
public struct VectorTile: Sendable {
    public enum Fact: Hashable, Sendable {
        case text(String)
        case number(Double)
        case flag(Bool)
    }

    public enum Kind: Int, Sendable { case unknown, points, lines, areas }

    public struct Feature: Sendable {
        public let kind: Kind
        public let facts: [String: Fact]
        /// Lines, or the edges of areas. A hole is an edge of its own.
        public let edges: [[Corner]]
    }

    /// Where something is in the square, in steps of the layer from its upper left. It can lie outside a little.
    public struct Corner: Hashable, Sendable {
        public let x: Int32
        public let y: Int32

        public init(_ x: Int32, _ y: Int32) { (self.x, self.y) = (x, y) }
    }

    public struct Layer: Sendable {
        public let name: String
        /// How many steps the square is wide.
        public let extent: Int
        public let features: [Feature]
    }

    public let layers: [Layer]

    /// More than a square of a dense town has.
    static let most = (bytes: 8_000_000, corners: 2_000_000, features: 200_000)

    /// Nil if this is no such square, or not a whole one. Only the layers with these names are read.
    public init?(_ data: Data, only names: Set<String>) {
        guard data.count <= Self.most.bytes else { return nil }
        let bytes = [UInt8](data)
        var budget = (corners: Self.most.corners, features: Self.most.features)
        var layers: [Layer] = []
        var tile = Reader(bytes[...])
        while let field = tile.next() {
            guard field.number == 3 else { continue }
            guard let part = field.bytes else { return nil }
            switch Self.layer(part, names, &budget) {
            case .read(let layer): layers.append(layer)
            case .notWanted: break
            case .broken: return nil
            }
        }
        guard !tile.isBroken else { return nil }
        self.layers = layers
    }

    private enum Found { case read(Layer), notWanted, broken }

    private static func layer(_ bytes: ArraySlice<UInt8>, _ names: Set<String>, _ budget: inout (corners: Int, features: Int)) -> Found {
        var (name, extent, keys, facts, parts): (String?, UInt64, [String], [Fact], [ArraySlice<UInt8>]) = (nil, 4096, [], [], [])
        var reader = Reader(bytes)
        while let field = reader.next() {
            switch (field.number, field.bytes, field.value) {
            case (1, let text?, _): name = String(decoding: text, as: UTF8.self)
            case (2, let part?, _): parts.append(part)
            case (3, let text?, _): keys.append(String(decoding: text, as: UTF8.self))
            case (4, let part?, _):
                guard let fact = fact(part) else { return .broken }
                facts.append(fact)
            case (5, _, let value?): extent = value
            default: break
            }
        }
        guard !reader.isBroken, let name, (1...65_536).contains(extent) else { return .broken }
        guard names.contains(name) else { return .notWanted }
        budget.features -= parts.count
        guard budget.features >= 0 else { return .broken }
        var features: [Feature] = []
        for part in parts {
            guard let feature = feature(part, keys, facts, &budget.corners) else { return .broken }
            features.append(feature)
        }
        return .read(Layer(name: name, extent: Int(extent), features: features))
    }

    private static func fact(_ bytes: ArraySlice<UInt8>) -> Fact? {
        var (reader, fact) = (Reader(bytes), Fact?.none)
        while let field = reader.next() {
            switch (field.number, field.bytes, field.value) {
            case (1, let text?, _): fact = .text(String(decoding: text, as: UTF8.self))
            case (2, _, let bits?): fact = .number(Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits))))
            case (3, _, let bits?): fact = .number(Double(bitPattern: bits))
            case (4, _, let value?): fact = .number(Double(Int64(bitPattern: value)))
            case (5, _, let value?): fact = .number(Double(value))
            case (6, _, let value?): fact = .number(Double(Reader.signed(value)))
            case (7, _, let value?): fact = .flag(value != 0)
            default: break
            }
        }
        return reader.isBroken ? nil : fact
    }

    private static func feature(_ bytes: ArraySlice<UInt8>, _ keys: [String], _ facts: [Fact], _ corners: inout Int) -> Feature? {
        var (kind, tags, shape): (Kind, ArraySlice<UInt8>, ArraySlice<UInt8>) = (.unknown, [], [])
        var reader = Reader(bytes)
        while let field = reader.next() {
            switch (field.number, field.bytes, field.value) {
            case (2, let part?, _): tags = part
            case (3, _, let value?): kind = Kind(rawValue: Int(clamping: value)) ?? .unknown
            case (4, let part?, _): shape = part
            default: break
            }
        }
        guard !reader.isBroken else { return nil }
        var (numbers, known) = (Reader(tags), [String: Fact]())
        while !numbers.isAtEnd {
            guard let key = numbers.number(), let fact = numbers.number(), key < keys.count, fact < facts.count else { return nil }
            known[keys[Int(key)]] = facts[Int(fact)]
        }
        // A point is nothing that is drawn yet, and an unknown kind may be left out.
        guard kind == .lines || kind == .areas else { return Feature(kind: kind, facts: known, edges: []) }
        guard let edges = edges(shape, isClosed: kind == .areas, &corners) else { return nil }
        return Feature(kind: kind, facts: known, edges: edges)
    }

    /// The pen moves to a place, draws lines, and closes an area. Each step is counted from the last one.
    private static func edges(_ bytes: ArraySlice<UInt8>, isClosed: Bool, _ corners: inout Int) -> [[Corner]]? {
        var (reader, x, y): (Reader, Int64, Int64) = (Reader(bytes), 0, 0)
        let reach: ClosedRange<Int64> = -(1 << 24)...1 << 24
        var (edges, edge): ([[Corner]], [Corner]) = ([], [])
        func end() { if edge.count > (isClosed ? 2 : 1) { edges.append(edge) } }
        while !reader.isAtEnd {
            guard let command = reader.number() else { return nil }
            let (what, times) = (command & 7, Int(clamping: command >> 3))
            switch what {
            case 1, 2:
                corners -= times
                guard corners >= 0 else { return nil }
                for _ in 0..<times {
                    guard let right = reader.number(), let down = reader.number() else { return nil }
                    (x, y) = (x &+ Reader.signed(right), y &+ Reader.signed(down))
                    // Shapes reach over the edge of their square, but not to the other side of the world.
                    guard reach.contains(x), reach.contains(y) else { return nil }
                    if what == 1 {
                        end()
                        edge = []
                    }
                    edge.append(Corner(Int32(x), Int32(y)))
                }
            case 7: break
            default: return nil
            }
        }
        end()
        return edges
    }
}

/// Reads the fields of a Protocol Buffers message one after the other.
private struct Reader {
    private var rest: ArraySlice<UInt8>
    /// Whether something was cut off or makes no sense. Nothing is read after that.
    private(set) var isBroken = false

    init(_ bytes: ArraySlice<UInt8>) { rest = bytes }

    var isAtEnd: Bool { rest.isEmpty }

    /// Nil at the end, and if the message is broken.
    mutating func next() -> (number: UInt64, value: UInt64?, bytes: ArraySlice<UInt8>?)? {
        guard !isBroken, !rest.isEmpty else { return nil }
        guard let tag = number(), tag >> 3 > 0 else { return fail() }
        switch tag & 7 {
        case 0:
            guard let value = number() else { return fail() }
            return (tag >> 3, value, nil)
        case 1, 5:
            guard let bytes = take(tag & 7 == 1 ? 8 : 4) else { return fail() }
            return (tag >> 3, bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }, nil)
        case 2:
            guard let length = number(), let bytes = take(Int(clamping: length)) else { return fail() }
            return (tag >> 3, nil, bytes)
        default: return fail()
        }
    }

    private mutating func fail() -> (number: UInt64, value: UInt64?, bytes: ArraySlice<UInt8>?)? {
        isBroken = true
        return nil
    }

    private mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
        guard count <= rest.count else { return nil }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }

    /// Seven bits a byte, the lowest first.
    mutating func number() -> UInt64? {
        var (value, shift): (UInt64, UInt64) = (0, 0)
        while shift < 64, let byte = rest.popFirst() {
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return value }
            shift += 7
        }
        return nil
    }

    /// Small negative numbers are kept as small odd ones.
    static func signed(_ value: UInt64) -> Int64 { Int64(bitPattern: value >> 1) ^ -Int64(bitPattern: value & 1) }
}
