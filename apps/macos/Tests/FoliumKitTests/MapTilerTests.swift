@testable import FoliumMapTiler
import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import Synchronization
import Testing

/// What Folium asks MapTiler for. Nothing here reaches a network.
@Suite(.serialized)
struct MapTilerTests {
    static let tile = MapTile(zoom: 10, column: 158, row: 355)

    func ask(for tile: MapTile = tile, _ answer: Recorder.Answer) async -> (Result<Data, MapTilerProblem>, [URLRequest]) {
        Recorder.state.withLock { $0 = (answer, []) }
        let service = MapTiler(key: "not-a-real-key_1", answering: [Recorder.self])!
        defer { service.close() }
        let result: Result<Data, MapTilerProblem>
        do { result = .success(try await service.picture(of: tile)) } catch { result = .failure(error) }
        return (result, Recorder.state.withLock { $0.asked })
    }

    @Test func itSendsTheNumbersOfASquareAndTheKeyAndNothingElse() async throws {
        let (result, asked) = await ask(.init(body: Data([1, 2, 3])))
        #expect(result == .success(Data([1, 2, 3])))
        let request = try #require(asked.first)
        #expect(asked.count == 1 && request.httpMethod == "GET" && request.httpBody == nil)
        #expect(request.url?.absoluteString == "https://api.maptiler.com/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/256/10/158/355@2x.png?key=not-a-real-key_1")
        let sent = Set((request.allHTTPHeaderFields ?? [:]).keys)
        #expect(sent.isSubset(of: ["User-Agent", "Accept", "Accept-Language", "Accept-Encoding"]), "\(sent)")
    }

    #if canImport(Darwin)
        // Swift for Linux cannot stand in for an answer that leads elsewhere.
        @Test func itFollowsNoAnswerToAnotherAddress() async {
            for address in ["https://example.com/map.png", "https://api.maptiler.com/other.png"] {
                let (result, asked) = await ask(.init(status: 302, location: address))
                #expect(result == .failure(.away))
                #expect(asked.count == 1 && asked.first?.url?.path().hasSuffix("/355@2x.png") == true)
            }
        }
    #endif

    /// macOS stops an app that asks a session which has ended, so this must not.
    @Test func whatIsAskedAfterTheEndGoesNowhere() async throws {
        let service = try #require(MapTiler(key: "not-a-real-key_1", answering: [Recorder.self]))
        service.close()
        await #expect(throws: MapTilerProblem.away) { try await service.picture(of: MapTile(zoom: 1, column: 0, row: 0)) }
    }

    @Test func nothingIsKeptAndNothingElseIsTold() {
        let settings = MapTiler.settings()
        #expect(settings.urlCache == nil && settings.httpCookieStorage == nil && !settings.httpShouldSetCookies && settings.urlCredentialStorage == nil)
        #expect(settings.timeoutIntervalForResource == 30, "an answer that trickles in ends as well")
        #expect(settings.httpAdditionalHeaders as? [String: String] == ["User-Agent": "Folium", "Accept-Language": "en"])
    }

    @Test func theKeyIsNeverPrinted() throws {
        let service = try #require(MapTiler(key: "not-a-real-key_1"))
        var dumped = ""
        dump(service, to: &dumped)
        dump([Optional(service)], to: &dumped)
        for text in ["\(service)", "\([service])", String(reflecting: service), dumped] {
            #expect(!text.contains("not-a-real"), "\(text)")
        }
    }

    @Test func eachKindOfTroubleHasAName() async {
        for (status, problem) in [(401, MapTilerProblem.refused), (403, .refused), (402, .tooMany), (429, .tooMany), (404, .nothingThere), (204, .nothingThere), (500, .away)] {
            #expect(await ask(.init(status: status)).0 == .failure(problem), "\(status)")
        }
        #expect(await ask(.init(type: "text/html")).0 == .failure(.away), "a page to sign in is no map")
        #expect(await ask(.init(body: Data(count: 2_000_001))).0 == .failure(.away))
        #expect(await ask(.init(status: nil)).0 == .failure(.away))
    }

    @Test func aLockedKeyIsToldFromAWrongOne() async {
        for (reason, problem) in [("403 Key usage restricted - Get your FREE key at https://cloud.maptiler.com/account/keys/", MapTilerProblem.limited),
                                  ("403 Invalid key - Get your FREE key at https://cloud.maptiler.com/account/keys/", .refused), ("", .refused)] {
            #expect(await ask(.init(status: 403, reason: reason)).0 == .failure(problem), "\(reason)")
        }
        #expect(await ask(.init(status: 500, reason: "restricted")).0 == .failure(.away))
    }

    @Test func aSquareThatIsNotOnTheEarthIsNotAskedFor() async {
        for tile in [MapTile(zoom: 1, column: 2, row: 0), MapTile(zoom: 1, column: 0, row: -1), MapTile(zoom: -1, column: 0, row: 0), MapTile(zoom: 23, column: 0, row: 0)] {
            let (result, asked) = await ask(for: tile, .init())
            #expect(result == .failure(.nothingThere) && asked.isEmpty)
        }
    }

    @Test func whatCannotBeAKeyIsRefused() {
        for key in ["", "short", "with space 123", "key&style=other", "../../../etc", "key#12345678", "schlüssel1", String(repeating: "a", count: 129)] {
            #expect(MapTiler(key: key) == nil, "\(key)")
        }
        #expect(MapTiler(key: "AZaz09_-AZaz09_-") != nil)
    }
}

/// Answers in place of the network and notes what was asked.
final class Recorder: URLProtocol {
    struct Answer {
        var status: Int? = 200
        var type = "image/png"
        var body = Data([1])
        var location: String?
        var reason: String?
    }

    static let state = Mutex<(answer: Answer, asked: [URLRequest])>((Answer(), []))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let answer = Self.state.withLock { state in
            state.asked.append(request)
            return state.answer
        }
        guard let status = answer.status, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var fields = ["Content-Type": answer.type]
        fields["Location"] = answer.location
        fields["statustext"] = answer.reason
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        if let location = answer.location.flatMap({ URL(string: $0) }) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
