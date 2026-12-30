import Foundation

/// What MapTiler says about a map, made fit for the page that draws it: every address in it leads to Folium, and the key,
/// which MapTiler writes into each of them, is gone (ADR 032).
enum MapStyle {
    /// Where the page asks for everything. There is no such place in any network.
    static let desk = "folium-map://page/data/"
    /// What a style is made of, as far as the page needs it. Where the map begins is Folium's business.
    private static let parts: Set = ["version", "name", "sources", "layers", "terrain", "light", "sky", "pitch", "bearing", "transition"]
    private static let facts: Set = ["minzoom", "maxzoom", "bounds", "tileSize", "encoding", "scheme"]

    private typealias Entry = [String: Any]

    /// Nil if this is no style, or if the key is still somewhere in it.
    static func style(_ data: Data, without key: String) -> Data? {
        guard let found = entry(data), found["version"] as? Int == 8, let sources = found["sources"] as? [String: Entry],
              let layers = found["layers"] as? [Entry] else { return nil }
        var style = found.filter { parts.contains($0.key) }
        // What comes from another place than MapTiler is left out, with everything that is drawn from it.
        let known = sources.compactMapValues(source)
        style["sources"] = known
        style["layers"] = layers.filter { layer in (layer["source"] as? String).map { known[$0] != nil } ?? true }
        if let ground = (style["terrain"] as? Entry)?["source"] as? String, known[ground] == nil { style["terrain"] = nil }
        style["glyphs"] = desk + "letters/{fontstack}/{range}.pbf"
        style["sprite"] = signs(found["sprite"])
        return written(style, without: key)
    }

    /// The same for what MapTiler says about a set of squares.
    static func squares(_ data: Data, without key: String) -> Data? {
        guard let found = entry(data), let address = (found["tiles"] as? [String])?.first, let pattern = squares(address) else { return nil }
        var own = found.filter { facts.contains($0.key) }
        own["tilejson"] = "2.0.0"
        own["tiles"] = [pattern]
        return written(own, without: key)
    }

    private static func source(_ source: Entry) -> Entry? {
        guard let type = source["type"] as? String else { return nil }
        if type == "geojson" { return source["data"] is String ? nil : source.filter { $0.key != "attribution" } }
        guard ["vector", "raster", "raster-dem"].contains(type) else { return nil }
        // Only what is known by name goes on, because there is more than one place for an address.
        var own = source.filter { facts.contains($0.key) }
        own["type"] = type
        if let address = source["url"] as? String {
            guard let path = path(of: address), path.count == 3, path[0] == "tiles", MapPiece.isSet(path[1]), path[2] == "tiles.json" else { return nil }
            own["url"] = desk + "squares/" + path[1]
        } else {
            guard let address = (source["tiles"] as? [String])?.first, let pattern = squares(address) else { return nil }
            own["tiles"] = [pattern]
        }
        return own
    }

    /// `…/tiles/v4/{z}/{x}/{y}` with or without an ending.
    private static func squares(_ address: String) -> String? {
        guard let path = path(of: address), path.count == 5, path[0] == "tiles", MapPiece.isSet(path[1]), path[2] == "{z}", path[3] == "{x}", path[4].hasPrefix("{y}") else { return nil }
        let ending = path[4].dropFirst(3)
        guard ending.isEmpty || MapPiece.Kind(rawValue: String(ending.dropFirst())) != nil && ending.first == "." else { return nil }
        return desk + "squares/\(path[1])/{z}/{x}/{y}\(ending)"
    }

    /// One address, or a list of them with names.
    private static func signs(_ value: Any?) -> Any? {
        func own(_ address: String) -> String? {
            guard let path = path(of: address), path.count == 3, path[0] == "sprites", MapPiece.isSet(path[1]), path[2] == "sprite" else { return nil }
            return desk + "signs/\(path[1])/sprite"
        }
        if let address = value as? String { return own(address) }
        let list = (value as? [Entry])?.compactMap { each -> [String: String]? in
            guard let name = each["id"] as? String, let address = (each["url"] as? String).flatMap(own) else { return nil }
            return ["id": name, "url": address]
        }
        return list?.isEmpty == false ? list : nil
    }

    /// The parts of an address of MapTiler, without what follows a question mark.
    private static func path(of address: String) -> [String]? {
        guard address.hasPrefix(MapTiler.address) else { return nil }
        let path = address.dropFirst(MapTiler.address.count).prefix { $0 != "?" && $0 != "#" }
        return path.split(separator: "/", omittingEmptySubsequences: false).map { $0.removingPercentEncoding ?? "" }
    }

    private static func entry(_ data: Data) -> Entry? { (try? JSONSerialization.jsonObject(with: data)) as? Entry }

    private static func written(_ entry: Entry, without key: String) -> Data? {
        has(key, in: entry) ? nil : try? JSONSerialization.data(withJSONObject: entry)
    }

    /// Whether a text is anywhere in there, however it is written.
    private static func has(_ key: String, in value: Any) -> Bool {
        switch value {
        case let text as String: text.contains(key) || text.removingPercentEncoding?.contains(key) == true
        case let list as [Any]: list.contains { has(key, in: $0) }
        case let entry as Entry: entry.contains { has(key, in: $0.key) || has(key, in: $0.value) }
        default: false
        }
    }
}
