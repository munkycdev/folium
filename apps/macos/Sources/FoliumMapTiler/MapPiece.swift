import Foundation

/// One of the things that a map is made of. It is all that Folium can ask MapTiler for: there is no way here to name another
/// address, whatever the page of the map wants (ADR 032).
public enum MapPiece: Hashable, Sendable {
    /// What Dave's map looks like.
    case style
    /// The little pictures on it, or the list of where each one is.
    case signs(set: String, isFine: Bool, isPicture: Bool)
    /// What there is to know about a set of squares.
    case squares(set: String)
    case square(set: String, zoom: Int, column: Int, row: Int, kind: Kind?)
    /// 256 letters of the first of these fonts that has them.
    case letters(fonts: String, first: Int)

    /// What the name of a square can end with.
    public enum Kind: String, Sendable { case png, webp, jpg, pbf }

    /// The name that the page uses, which `name` gives back.
    public init?(_ name: String) {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("style", 1): self = .style
        case ("signs", 3) where Self.isSet(parts[1]):
            let file = parts[2]
            guard let found = [(false, false), (true, false), (false, true), (true, true)].first(where: { Self.file(isFine: $0.0, isPicture: $0.1) == file }) else { return nil }
            self = .signs(set: parts[1], isFine: found.0, isPicture: found.1)
        case ("squares", 2) where Self.isSet(parts[1]): self = .squares(set: parts[1])
        case ("squares", 5) where Self.isSet(parts[1]):
            let last = parts[4].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard let zoom = Self.number(parts[2]), let column = Self.number(parts[3]), let row = Self.number(last[0]), (0...22).contains(zoom),
                  (0..<1 << zoom).contains(column), (0..<1 << zoom).contains(row), last.count <= 2 else { return nil }
            let kind = last.count == 2 ? Kind(rawValue: last[1]) : nil
            guard last.count == 1 || kind != nil else { return nil }
            self = .square(set: parts[1], zoom: zoom, column: column, row: row, kind: kind)
        case ("letters", 3) where Self.isFonts(parts[1]):
            guard parts[2].hasSuffix(".pbf"), let first = parts[2].split(separator: "-").first.flatMap({ Self.number(String($0)) }),
                  first % 256 == 0, first < 65_536, parts[2] == "\(first)-\(first + 255).pbf" else { return nil }
            self = .letters(fonts: parts[1], first: first)
        default: return nil
        }
    }

    public var name: String {
        switch self {
        case .style: "style"
        case .signs(let set, let isFine, let isPicture): "signs/\(set)/\(Self.file(isFine: isFine, isPicture: isPicture))"
        case .squares(let set): "squares/\(set)"
        case .square(let set, let zoom, let column, let row, let kind): "squares/\(set)/\(zoom)/\(column)/\(row)" + Self.ending(kind)
        case .letters(let fonts, let first): "letters/\(fonts)/\(first)-\(first + 255).pbf"
        }
    }

    /// Where it is at MapTiler.
    func path(map: String) -> String {
        switch self {
        case .style: "/maps/\(map)/style.json"
        case .signs(let set, let isFine, let isPicture): "/sprites/\(set)/\(Self.file(isFine: isFine, isPicture: isPicture))"
        case .squares(let set): "/tiles/\(set)/tiles.json"
        case .square(let set, let zoom, let column, let row, let kind): "/tiles/\(set)/\(zoom)/\(column)/\(row)" + Self.ending(kind)
        case .letters(let fonts, let first): "/fonts/\(fonts)/\(first)-\(first + 255).pbf"
        }
    }

    private static func ending(_ kind: Kind?) -> String { kind.map { "." + $0.rawValue } ?? "" }
    private static func file(isFine: Bool, isPicture: Bool) -> String { "sprite" + (isFine ? "@2x" : "") + (isPicture ? ".png" : ".json") }

    /// Only digits, and no second way to write the same number.
    private static func number(_ text: String) -> Int? { Int(text).flatMap { "\($0)" == text && $0 >= 0 ? $0 : nil } }

    /// `contours-v2`
    static func isSet(_ text: String) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.allSatisfy { isLetter($0) || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }
    }

    /// `Open Sans Bold,Noto Sans Bold`
    private static func isFonts(_ text: String) -> Bool {
        (1...256).contains(text.utf8.count) && text.utf8.allSatisfy { isLetter($0) || [UInt8(ascii: "-"), UInt8(ascii: " "), UInt8(ascii: ",")].contains($0) }
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
