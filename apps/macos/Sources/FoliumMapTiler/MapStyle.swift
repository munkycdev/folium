import Foundation

/// The two colours that Folium takes from a map style so far: the land and the water (ADR 025). They can change with the
/// zoom. The style comes from outside, so whatever is not understood in it is left out, and without both colours there
/// is no style. Addresses in it are never followed.
public struct MapStyle: Sendable {
    private let land: Ramp
    private let water: Ramp

    /// Nil if this is no style, or has no colour for the land or the water.
    public init?(_ data: Data) {
        guard let style = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let layers = style["layers"] as? [Any] else { return nil }
        let seen = layers.compactMap { $0 as? [String: Any] }.filter { ($0["layout"] as? [String: Any])?["visibility"] as? String != "none" }
        func colour(_ type: String, _ name: String, _ isRight: ([String: Any]) -> Bool) -> Ramp? {
            seen.first { $0["type"] as? String == type && isRight($0) }.flatMap { ($0["paint"] as? [String: Any])?[name] }.flatMap(Ramp.init)
        }
        guard let land = colour("background", "background-color", { _ in true }),
              // A later layer of the water paints parts of it again, such as reefs.
              let water = colour("fill", "fill-color", { $0["source-layer"] as? String == "water" }) else { return nil }
        (self.land, self.water) = (land, water)
    }

    public func land(at zoom: Double) -> MapColour { land.colour(at: zoom) }
    public func water(at zoom: Double) -> MapColour { water.colour(at: zoom) }

    /// A colour for each zoom, with a slope between two stops.
    private struct Ramp {
        let stops: [(zoom: Double, colour: MapColour)]
        /// Nil if the colour jumps at each stop.
        let base: Double?

        /// Reads a colour, `["interpolate", ["exponential", 1.2], ["zoom"], 5, "#fff", …]` and the older `{"stops": …}`. `step`
        /// jumps instead. Of any other expression it takes the last colour, because that is the one for everything else.
        init?(_ value: Any) {
            if let list = value as? [Any], list.count > 4, let name = list[0] as? String, name.hasPrefix("interpolate"),
               (list[2] as? [Any])?.first as? String == "zoom" {
                let way = list[1] as? [Any]
                base = way?.first as? String == "exponential" ? (way?.dropFirst().first as? NSNumber)?.doubleValue ?? 1 : 1
                stops = stride(from: 3, to: list.count - 1, by: 2).compactMap { Self.stop(list[$0], list[$0 + 1]) }
            } else if let list = value as? [Any], list.count > 2, list[0] as? String == "step", (list[1] as? [Any])?.first as? String == "zoom" {
                base = nil
                stops = [Self.stop(-Double.greatestFiniteMagnitude, list[2])].compactMap(\.self)
                    + stride(from: 3, to: list.count - 1, by: 2).compactMap { Self.stop(list[$0], list[$0 + 1]) }
            } else if let old = value as? [String: Any], let list = old["stops"] as? [[Any]] {
                base = (old["base"] as? NSNumber)?.doubleValue ?? 1
                stops = list.compactMap { $0.count == 2 ? Self.stop($0[0], $0[1]) : nil }
            } else {
                base = 1
                stops = Self.last(value).map { [(0, $0)] } ?? []
            }
            let inOrder = zip(stops, stops.dropFirst()).allSatisfy { $0.zoom < $1.zoom }
            guard !stops.isEmpty, inOrder, (0.01...100).contains(base ?? 1) else { return nil }
        }

        private static func stop(_ zoom: Any, _ value: Any) -> (Double, MapColour)? {
            guard let zoom = (zoom as? NSNumber)?.doubleValue, let colour = last(value) else { return nil }
            return (zoom, colour)
        }

        private static func last(_ value: Any) -> MapColour? {
            if let text = value as? String { return MapColour(text) }
            for part in (value as? [Any] ?? []).reversed() {
                if let colour = last(part) { return colour }
            }
            return nil
        }

        func colour(at zoom: Double) -> MapColour {
            guard let next = stops.firstIndex(where: { $0.zoom > zoom }) else { return stops[stops.count - 1].colour }
            guard next > 0 else { return stops[0].colour }
            let (from, to) = (stops[next - 1], stops[next])
            guard let base else { return from.colour }
            let (done, whole) = (zoom - from.zoom, to.zoom - from.zoom)
            let share = base == 1 ? done / whole : (pow(base, done) - 1) / (pow(base, whole) - 1)
            return from.colour.mixed(with: to.colour, share)
        }
    }
}

/// A colour of a style, each part from 0 to 1.
public struct MapColour: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        (self.red, self.green, self.blue, self.opacity) = (red, green, blue, opacity)
    }

    /// Reads `#848782`, `#fff`, `rgb(1, 2, 3)`, `hsl(95, 2%, 52%)` and the same with an opacity.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            var digits = Array(text.dropFirst())
            if digits.count == 3 || digits.count == 4 { digits = digits.flatMap { [$0, $0] } }
            guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit), let number = UInt32(String(digits), radix: 16) else { return nil }
            let all = digits.count == 6 ? number << 8 | 0xFF : number
            func part(_ shift: UInt32) -> Double { Double(all >> shift & 0xFF) / 255 }
            self.init(red: part(24), green: part(16), blue: part(8), opacity: part(0))
            return
        }
        guard text.hasSuffix(")"), let start = text.firstIndex(of: "(") else { return nil }
        let parts = text[text.index(after: start)...].dropLast().split { ", /".contains($0) }.map(String.init)
        guard parts.count == 3 || parts.count == 4 else { return nil }
        /// A number, or a part of a hundred, as a share of `whole`.
        func share(_ index: Int, of whole: Double) -> Double? {
            let isPercent = parts[index].hasSuffix("%")
            guard let number = Double(isPercent ? String(parts[index].dropLast()) : parts[index]), number.isFinite else { return nil }
            return min(max(number / (isPercent ? 100 : whole), 0), 1)
        }
        guard let opacity = parts.count == 4 ? share(3, of: 1) : 1 else { return nil }
        switch text[..<start] {
        case "rgb", "rgba":
            guard let red = share(0, of: 255), let green = share(1, of: 255), let blue = share(2, of: 255) else { return nil }
            self.init(red: red, green: green, blue: blue, opacity: opacity)
        case "hsl", "hsla":
            guard let hue = Double(parts[0].hasSuffix("deg") ? String(parts[0].dropLast(3)) : parts[0]), hue.isFinite,
                  let strength = share(1, of: 100), let light = share(2, of: 100) else { return nil }
            func part(_ offset: Double) -> Double {
                let place = (offset + hue / 30).truncatingRemainder(dividingBy: 12)
                let around = place < 0 ? place + 12 : place
                return light - strength * min(light, 1 - light) * max(-1, min(around - 3, 9 - around, 1))
            }
            self.init(red: part(0), green: part(8), blue: part(4), opacity: opacity)
        default: return nil
        }
    }

    func mixed(with other: MapColour, _ share: Double) -> MapColour {
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * share }
        return MapColour(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue), opacity: mix(opacity, other.opacity))
    }
}
