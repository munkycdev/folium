import Foundation
import Synchronization
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A square of the map by its numbers, as every online map counts them.
public struct MapTile: Hashable, Sendable {
    public let zoom: Int
    public let column: Int
    public let row: Int

    public init(zoom: Int, column: Int, row: Int) {
        (self.zoom, self.column, self.row) = (zoom, column, row)
    }
}

/// Why MapTiler gave no picture.
public enum MapTilerProblem: Int, Error {
    /// It does not know the key, or refuses it for a reason that Folium does not know. The numbers go from the service to Folium.
    case refused = 1
    /// It was asked too often, or the month is used up.
    case tooMany
    /// It has no picture of this square.
    case nothingThere
    /// It did not answer, or not as expected.
    case away
    /// It knows the key, and the key is locked to websites or to other apps.
    case limited
    /// It sent something that Folium cannot read as a map.
    case unreadable
    /// It knows the key, and refuses this map for another reason, such as a plan that does not include it.
    case notAllowed
}

/// The only part of Folium that goes online, and only to MapTiler (ADR 025). It asks for the style of Dave's map and for
/// squares of map data, and sends nothing but the numbers of those and the key. The free plan of MapTiler does not draw
/// a custom map, so Folium draws the squares itself. `guard/boundaries.py` knows this file by its
/// content, so that every change to it is looked at again. In the installed app only the service for the map can
/// use it, because macOS keeps everything else offline (ADR 028).
public final class MapTiler: Sendable {
    private static let host = "api.maptiler.com"
    private static let map = "01a2ab11-449a-746f-833a-e27dcfb4ff0a"
    /// More bytes than the style or a square of a dense town has.
    private static let largest = 8_000_000
    /// How many squares of map data are kept in memory.
    private static let most = 32

    /// Pages for the browser. Folium itself never asks for them.
    public enum Page: String, Sendable {
        case maker = "https://www.maptiler.com/"
        case copyright = "https://www.maptiler.com/copyright/"
        case openStreetMap = "https://www.openstreetmap.org/copyright"
        case map = "https://cloud.maptiler.com/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/"
        case keys = "https://cloud.maptiler.com/account/keys/"
    }

    /// Hands a page to the browser, once somebody has clicked on it.
    public static func open(_ page: Page, inBrowser: (URL) -> Void) {
        if let url = URL(string: page.rawValue) { inBrowser(url) }
    }

    private let key: String
    private let session: URLSession
    private let isClosed = Mutex(false)

    /// A question that several squares of the map wait for.
    private typealias Question<Answer: Sendable> = Task<Result<Answer, MapTilerProblem>, Never>
    private struct Memory {
        var style: Question<MapStyle>?
        var squares: [MapTile: Question<VectorTile>] = [:]
        var order: [MapTile] = []

        mutating func forget(_ tile: MapTile) {
            squares[tile] = nil
            order.removeAll { $0 == tile }
        }
    }
    private let memory = Mutex(Memory())

    /// Whether this can be a key. What cannot is never sent.
    public static func isKey(_ text: String) -> Bool { (8...128).contains(text.utf8.count) && text.utf8.allSatisfy(isInKey) }

    /// Nil if this cannot be a key. `answering` stands in for the network in a test.
    public init?(key: String, answering: [AnyClass] = []) {
        guard Self.isKey(key) else { return nil }
        self.key = key
        let settings = Self.settings()
        if !answering.isEmpty { settings.protocolClasses = answering }
        session = URLSession(configuration: settings)
    }

    /// Nothing is written to the disk: no pictures, no addresses, no cookies. The languages of the Mac stay here too.
    static func settings() -> URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForRequest = 15
        // The other limit begins again with each piece that arrives.
        settings.timeoutIntervalForResource = 30
        settings.httpAdditionalHeaders = ["User-Agent": "Folium", "Accept-Language": "en"]
        return settings
    }

    private static func isInKey(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"): true
        default: false
        }
    }

    /// The picture of a square, 512 by 512 points of a fine screen, as a PNG. An error never has the key in it.
    public func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data {
        guard let picture = try await drawing(of: tile).png() else { throw .unreadable }
        return picture
    }

    /// What is in the picture of a square.
    func drawing(of tile: MapTile) async throws(MapTilerProblem) -> MapDrawing {
        let width = 1 << min(max(tile.zoom, 0), 22)
        guard (0..<width).contains(tile.column), (0..<width).contains(tile.row), (0...22).contains(tile.zoom) else { throw .nothingThere }
        // First the style, so that a key that is refused is sent once.
        let style = try await style()
        return MapDrawing(of: tile, from: try await square(MapDrawing.source(of: tile)), in: style)
    }

    /// Asked for once. A change in MapTiler's editor shows when Folium connects again.
    private func style() async throws(MapTilerProblem) -> MapStyle {
        let question = memory.withLock { memory in
            if let known = memory.style { return known }
            let question = Question<MapStyle> { [self] in
                let answer = await ask("/maps/\(Self.map)/style.json", MapStyle.init)
                if case .failure = answer { self.memory.withLock { $0.style = nil } }
                return answer
            }
            memory.style = question
            return question
        }
        return try await question.value.get()
    }

    private func square(_ tile: MapTile) async throws(MapTilerProblem) -> VectorTile {
        let question = memory.withLock { memory in
            if let known = memory.squares[tile] { return known }
            let question = Question<VectorTile> { [self] in
                let answer = await ask("/tiles/v4/\(tile.zoom)/\(tile.column)/\(tile.row)") { VectorTile($0, only: [MapDrawing.layer]) }
                if case .failure = answer { self.memory.withLock { $0.forget(tile) } }
                return answer
            }
            memory.squares[tile] = question
            memory.order.append(tile)
            if memory.order.count > Self.most { memory.forget(memory.order[0]) }
            return question
        }
        return try await question.value.get()
    }

    private func ask<Answer>(_ path: String, _ read: (Data) -> Answer?) async -> Result<Answer, MapTilerProblem> {
        var address = URLComponents()
        (address.scheme, address.host, address.path) = ("https", Self.host, path)
        address.queryItems = [URLQueryItem(name: "key", value: key)]
        guard !isClosed.withLock({ $0 }), let url = address.url,
              let (data, answer) = try? await session.data(for: URLRequest(url: url), delegate: StaysThere()),
              let answer = answer as? HTTPURLResponse, answer.url?.host == Self.host else { return .failure(.away) }
        switch answer.statusCode {
        // Without content, a square of map data is land.
        case 200, 204: return data.count <= Self.largest ? read(data).map { .success($0) } ?? .failure(.unreadable) : .failure(.unreadable)
        case 400, 404: return .failure(.nothingThere)
        case 401, 403: return .failure(Self.reason(answer))
        case 402, 429: return .failure(.tooMany)
        default: return .failure(.away)
        }
    }

    /// Why MapTiler refuses. Its own words go no further than this (seen on 30 December 2026: "403 Key usage restricted - …"
    /// for a locked key, "403 Invalid key - …" for one that it does not know, and "403 Access to rendered maps not
    /// allowed - …" for a good key whose plan does not include what was asked for).
    private static func reason(_ answer: HTTPURLResponse) -> MapTilerProblem {
        let said = answer.value(forHTTPHeaderField: "statustext") ?? ""
        if said.localizedStandardContains("restricted") { return .limited }
        return said.localizedStandardContains("not allowed") ? .notAllowed : .refused
    }

    /// Ends what is under way. Afterwards every question ends with `away`. The session itself is not ended, because
    /// macOS stops an app that asks one that has ended.
    public func close() {
        isClosed.withLock { $0 = true }
        session.getAllTasks { $0.forEach { $0.cancel() } }
    }
}

/// The key is in no log and in no report of a crash, however somebody prints this.
extension MapTiler: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "MapTiler" }
    public var debugDescription: String { "MapTiler" }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Follows no answer that leads to another address, and hands the key to nobody else.
private final class StaysThere: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
