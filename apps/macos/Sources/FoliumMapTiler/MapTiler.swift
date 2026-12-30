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
    /// It does not know the key, or does not say why it refuses it. The numbers go from the service to Folium.
    case refused = 1
    /// It was asked too often, or the month is used up.
    case tooMany
    /// It has no picture of this square.
    case nothingThere
    /// It did not answer, or not as expected.
    case away
    /// It knows the key, and the key is locked to websites or to other apps.
    case limited
}

/// The only part of Folium that goes online, and only to MapTiler (ADR 025). It asks for squares of Dave's
/// map and sends nothing but their numbers and the key. `guard/boundaries.py` knows this file by its
/// content, so that every change to it is looked at again. In the installed app only the service for the map can
/// use it, because macOS keeps everything else offline (ADR 028).
public final class MapTiler: Sendable {
    private static let host = "api.maptiler.com"
    private static let map = "01a2ab11-449a-746f-833a-e27dcfb4ff0a"
    /// More than any picture of 512 by 512 needs.
    private static let largest = 2_000_000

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

    /// The picture of a square, 512 by 512 points of a fine screen. An error never has the key in it.
    public func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data {
        let width = 1 << min(max(tile.zoom, 0), 22)
        guard (0..<width).contains(tile.column), (0..<width).contains(tile.row), (0...22).contains(tile.zoom) else { throw .nothingThere }
        var address = URLComponents()
        (address.scheme, address.host) = ("https", Self.host)
        address.path = "/maps/\(Self.map)/256/\(tile.zoom)/\(tile.column)/\(tile.row)@2x.png"
        address.queryItems = [URLQueryItem(name: "key", value: key)]
        guard !isClosed.withLock({ $0 }), let url = address.url,
              let (data, answer) = try? await session.data(for: URLRequest(url: url), delegate: StaysThere()),
              let answer = answer as? HTTPURLResponse, answer.url?.host == Self.host else { throw .away }
        switch answer.statusCode {
        case 200 where data.count <= Self.largest && answer.mimeType == "image/png": return data
        case 204, 400, 404: throw .nothingThere
        case 401, 403: throw Self.isLimited(answer) ? .limited : .refused
        case 402, 429: throw .tooMany
        default: throw .away
        }
    }

    /// Whether MapTiler says that the key is locked. Its own words go no further than this (seen on 30 December 2026:
    /// "403 Key usage restricted - …" for a locked key, "403 Invalid key - …" for one that it does not know).
    private static func isLimited(_ answer: HTTPURLResponse) -> Bool {
        answer.value(forHTTPHeaderField: "statustext")?.localizedStandardContains("restricted") ?? false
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
