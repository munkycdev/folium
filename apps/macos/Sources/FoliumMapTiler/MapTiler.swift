import Foundation
import Synchronization
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Why MapTiler gave nothing.
public enum MapTilerProblem: Int, Error {
    /// It does not know the key, or refuses it for a reason that Folium does not know. The numbers go from the service to Folium.
    case refused = 1
    /// It was asked too often, or the month is used up.
    case tooMany
    /// It does not have this.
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

/// The only part of Folium that goes online, and only to MapTiler (ADR 025). It asks for the pieces that Dave's map is made of
/// (ADR 033), and sends nothing but the name of one and the key. `guard/boundaries.py` knows this file by its
/// content, so that every change to it is looked at again. In the installed app only the service for the map can
/// use it, because macOS keeps everything else offline (ADR 028).
public final class MapTiler: Sendable {
    private static let host = "api.maptiler.com"
    private static let map = "01a2ab11-449a-746f-833a-e27dcfb4ff0a"
    /// What every address begins with that MapTiler writes into its answers.
    static let address = "https://" + host + "/"
    /// More bytes than the style or a square of a dense town has.
    private static let largest = 8_000_000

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

    /// One piece of the map. The key is in none of them, and never in an error.
    public func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data {
        let data = try await ask(piece.path(map: Self.map))
        let read = switch piece {
        case .style: MapStyle.style(data, without: key)
        case .squares: MapStyle.squares(data, without: key)
        default: data
        }
        guard let read else { throw .unreadable }
        return read
    }

    private func ask(_ path: String) async throws(MapTilerProblem) -> Data {
        var address = URLComponents()
        (address.scheme, address.host, address.path) = ("https", Self.host, path)
        address.queryItems = [URLQueryItem(name: "key", value: key)]
        guard !isClosed.withLock({ $0 }), let url = address.url,
              let (data, answer) = try? await session.data(for: URLRequest(url: url), delegate: StaysThere()),
              let answer = answer as? HTTPURLResponse, answer.url?.host == Self.host else { throw .away }
        switch answer.statusCode {
        // A square without anything in it comes without content.
        case 200, 204:
            guard data.count <= Self.largest else { throw .unreadable }
            return data
        case 400, 404: throw .nothingThere
        case 401, 403: throw Self.reason(answer)
        case 402, 429: throw .tooMany
        default: throw .away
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
