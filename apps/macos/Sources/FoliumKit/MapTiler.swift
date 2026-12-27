import Foundation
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
public enum MapTilerProblem: Error, Equatable {
    /// It does not know the key, or the key is not for this.
    case refused
    /// It was asked too often, or the month is used up.
    case tooMany
    /// It has no picture of this square.
    case nothingThere
    /// It did not answer, or not as expected.
    case away
}

/// The only part of Folium that goes online, and only to MapTiler (ADR 025). It asks for squares of Dave's
/// map and sends nothing but their numbers and the key. `guard/boundaries.py` knows this file by its
/// content, so that every change to it is looked at again.
public struct MapTiler: Sendable {
    private static let host = "api.maptiler.com"
    private static let map = "01a2ab11-449a-746f-833a-e27dcfb4ff0a"
    /// More than any picture of 512 by 512 needs.
    private static let largest = 2_000_000

    /// Pages that the browser opens when somebody clicks on them. Folium does not ask for them.
    public static let page = URL(string: "https://www.maptiler.com/")!
    public static let copyright = URL(string: "https://www.maptiler.com/copyright/")!
    public static let openStreetMap = URL(string: "https://www.openstreetmap.org/copyright")!
    public static let keys = URL(string: "https://cloud.maptiler.com/account/keys/")!

    private let key: String
    private let session: URLSession

    /// Nil if this cannot be a key. `answering` stands in for the network in a test.
    public init?(key: String, answering: [AnyClass] = []) {
        guard (8...128).contains(key.utf8.count), key.utf8.allSatisfy(Self.isInKey) else { return nil }
        self.key = key
        // Nothing of it is written to the disk: no pictures, no addresses, no cookies.
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForRequest = 15
        settings.httpAdditionalHeaders = ["User-Agent": "Folium"]
        if !answering.isEmpty { settings.protocolClasses = answering }
        session = URLSession(configuration: settings, delegate: StaysThere(), delegateQueue: nil)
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
        guard let url = address.url, let (data, answer) = try? await session.data(for: URLRequest(url: url)),
              let answer = answer as? HTTPURLResponse, answer.url?.host == Self.host else { throw .away }
        switch answer.statusCode {
        case 200 where data.count <= Self.largest && answer.mimeType == "image/png": return data
        case 204, 400, 404: throw .nothingThere
        case 401, 403: throw .refused
        case 402, 429: throw .tooMany
        default: throw .away
        }
    }

    /// Ends what is under way. Afterwards every question ends with `away`.
    public func close() { session.invalidateAndCancel() }
}

/// Follows no answer that leads to another address, and hands the key to nobody else.
private final class StaysThere: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
