import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The only part of Folium that sends pictures, and only to one address (ADR 030). It takes a request that has a fixed
/// form, signs it, and gives back what the site said. It knows no file and no catalog, and what it sends was approved in
/// Folium before. `guard/boundaries.py` knows this file by its content, so that every change to it is looked at again.
/// In the installed app only the service that sends can use it, because macOS keeps everything else offline (ADR 028).
public final class Site: Sendable {
    public static let host = "folium.munkyc.dev"
    /// More bytes than an entry or a picture for guests has.
    static let largest = 9_000_000

    private let forms: SiteForms
    private let now: @Sendable () -> Date
    private let session: URLSession

    /// `answering` stands in for the network in a test.
    public init(_ publisher: any Publisher, now: @escaping @Sendable () -> Date = { .now }, answering: [AnyClass] = []) {
        (forms, self.now) = (SiteForms(publisher), now)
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
        // An entry that was cut off can still arrive, so the site gets long to answer.
        settings.timeoutIntervalForRequest = 120
        // A picture over a slow line. The other limit begins again with each piece.
        settings.timeoutIntervalForResource = 600
        settings.httpAdditionalHeaders = ["User-Agent": "Folium", "Accept-Language": "en"]
        return settings
    }

    /// Asks the site. Nothing means that nobody knows whether it arrived.
    public func ask(_ request: SiteRequest) async -> SiteAnswer? {
        guard let form = forms.form(of: request, at: now()) else { return nil }
        var address = URLComponents()
        (address.scheme, address.host, address.path) = ("https", Self.host, form.path)
        guard let url = address.url else { return nil }
        var asked = URLRequest(url: url)
        asked.httpMethod = form.method
        for (name, value) in form.headers { asked.setValue(value, forHTTPHeaderField: name) }
        let got = form.body == nil ? try? await session.data(for: asked, delegate: StaysThere())
            : try? await session.upload(for: asked, from: form.body ?? Data(), delegate: StaysThere())
        guard let (data, answer) = got, let answer = answer as? HTTPURLResponse, answer.url?.host == Self.host,
              data.count <= Self.largest else { return nil }
        return forms.checked(SiteAnswer(status: answer.statusCode, body: data), to: request)
    }

    /// Lets go of a picture that is on its way, because something more important waits. It is sent again later.
    public func dropPicture() {
        session.getAllTasks { tasks in
            for task in tasks where task.originalRequest?.httpMethod == "PUT" && task.originalRequest?.url?.path.hasPrefix(SiteForms.pictures) == true {
                task.cancel()
            }
        }
    }
}

/// Follows no answer that leads to another address.
private final class StaysThere: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
