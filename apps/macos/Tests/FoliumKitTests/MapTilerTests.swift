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
    static let square = MapPiece.square(set: "v4", zoom: 9, column: 79, row: 177, kind: nil)

    func ask(for piece: MapPiece = square, _ answer: Recorder.Answer) async -> (Result<Data, MapTilerProblem>, [URLRequest]) {
        Recorder.state.withLock { $0 = (answer, []) }
        let service = MapTiler(key: Recorder.key, answering: [Recorder.self])!
        defer { service.close() }
        let result: Result<Data, MapTilerProblem>
        do throws(MapTilerProblem) { result = .success(try await service.piece(piece)) } catch { result = .failure(error) }
        return (result, Recorder.state.withLock { $0.asked })
    }

    @Test func itAsksForOnePieceAndSendsTheKeyAndNothingElse() async throws {
        for (piece, address) in [
            (MapPiece.style, "/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/style.json"), (Self.square, "/tiles/v4/9/79/177"), (.squares(set: "contours-v2"), "/tiles/contours-v2/tiles.json"),
            (.square(set: "terrain-rgb-v2", zoom: 0, column: 0, row: 0, kind: .webp), "/tiles/terrain-rgb-v2/0/0/0.webp"),
            (.signs(set: "misc", isFine: true, isPicture: true), "/sprites/misc/sprite@2x.png"), (.letters(fonts: "Open Sans Bold,Noto Sans Bold", first: 256), "/fonts/Open%20Sans%20Bold,Noto%20Sans%20Bold/256-511.pbf"),
        ] {
            let (result, asked) = await ask(for: piece, .init())
            #expect((try? result.get()) != nil, "\(piece)")
            #expect(asked.map { $0.url?.absoluteString } == ["https://api.maptiler.com\(address)?key=\(Recorder.key)"])
            for request in asked {
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                let sent = Set((request.allHTTPHeaderFields ?? [:]).keys)
                #expect(sent.isSubset(of: ["User-Agent", "Accept", "Accept-Language", "Accept-Encoding"]), "\(sent)")
            }
        }
    }

    /// MapTiler sends nothing for a square without anything in it.
    @Test func aSquareWithoutContentIsEmpty() async {
        for status in [200, 204] { #expect(await ask(.init(status: status, body: Data())).0 == .success(Data())) }
    }

    @Test func theKeyIsTakenOutOfWhatMapTilerSays() async throws {
        for (piece, address) in [(MapPiece.style, "folium-map://page/data/squares/contours-v2"), (.squares(set: "v4"), "folium-map://page/data/squares/v4/{z}/{x}/{y}")] {
            let data = try await ask(for: piece, .init()).0.get()
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
            #expect(!text.contains(Recorder.key) && !text.contains("maptiler.com") && text.contains(address), "\(text)")
        }
    }

    #if canImport(Darwin)
        // Swift for Linux cannot stand in for an answer that leads elsewhere.
        @Test func itFollowsNoAnswerToAnotherAddress() async {
            for address in ["https://example.com/map.png", "https://api.maptiler.com/other.png"] {
                let (result, asked) = await ask(.init(status: 302, location: address))
                #expect(result == .failure(.away))
                #expect(asked.count == 1)
            }
        }
    #endif

    /// macOS stops an app that asks a session which has ended, so this must not.
    @Test func whatIsAskedAfterTheEndGoesNowhere() async throws {
        Recorder.state.withLock { $0 = (.init(), []) }
        let service = try #require(MapTiler(key: Recorder.key, answering: [Recorder.self]))
        service.close()
        await #expect(throws: MapTilerProblem.away) { try await service.piece(.style) }
        #expect(Recorder.state.withLock { $0.asked.isEmpty })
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
        for piece in [MapPiece.style, Self.square] {
            for (status, problem) in [(401, MapTilerProblem.refused), (403, .refused), (402, .tooMany), (429, .tooMany), (404, .nothingThere), (400, .nothingThere), (500, .away)] {
                #expect(await ask(for: piece, .init(status: status)).0 == .failure(problem), "\(status) \(piece)")
            }
            #expect(await ask(for: piece, .init(body: Data(count: 8_000_001))).0 == .failure(.unreadable))
            #expect(await ask(for: piece, .init(status: nil)).0 == .failure(.away))
        }
        for piece in [MapPiece.style, .squares(set: "v4")] {
            #expect(await ask(for: piece, .init(body: Data("<!DOCTYPE html><p>Sign in".utf8))).0 == .failure(.unreadable), "a page to sign in is no map")
        }
    }

    @Test func aGoodKeyIsToldFromAWrongOne() async {
        for (reason, problem) in [("403 Key usage restricted - Get your FREE key at https://cloud.maptiler.com/account/keys/", MapTilerProblem.limited),
                                  ("403 Invalid key - Get your FREE key at https://cloud.maptiler.com/account/keys/", .refused), ("", .refused),
                                  ("403 Access to rendered maps not allowed - Get your FREE key at https://cloud.maptiler.com/account/keys/", .notAllowed)] {
            #expect(await ask(.init(status: 403, reason: reason)).0 == .failure(problem), "\(reason)")
        }
        #expect(await ask(.init(status: 500, reason: "restricted")).0 == .failure(.away))
    }

    @Test func whatCannotBeAKeyIsRefused() {
        for key in ["", "short", "with space 123", "key&style=other", "../../../etc", "key#12345678", "schlüssel1", String(repeating: "a", count: 129)] {
            #expect(MapTiler(key: key) == nil, "\(key)")
        }
        #expect(MapTiler(key: "AZaz09_-AZaz09_-") != nil)
    }
}

/// Answers in place of the network and notes what was asked. The style and the square are made up.
final class Recorder: URLProtocol {
    struct Answer {
        var status: Int? = 200
        var body: Data?
        var location: String?
        var reason: String?
    }

    static let key = "not-a-real-key_1"
    static let style = Data(#"{"version": 8, "sources": {"c": {"type": "vector", "url": "https:\/\/api.maptiler.com\/tiles\/contours-v2\/tiles.json?key=\#(key)"}}, "layers": []}"#.utf8)
    static let squares = Data(#"{"tiles": ["https://api.maptiler.com/tiles/v4/{z}/{x}/{y}?key=\#(key)"], "maxzoom": 15, "attribution": "\#(key)"}"#.utf8)
    static let state = Mutex<(answer: Answer, asked: [URLRequest])>((Answer(), []))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let answer = Self.state.withLock { state in
            state.asked.append(request)
            return state.answer
        }
        guard let status = answer.status else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var fields: [String: String] = [:]
        fields["Location"] = answer.location
        fields["statustext"] = answer.reason
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        if let location = answer.location.flatMap({ URL(string: $0) }) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body ?? (url.path().hasSuffix("/style.json") ? Self.style : url.path().hasSuffix("/tiles.json") ? Self.squares : Data("a square".utf8)))
        client?.urlProtocolDidFinishLoading(self)
    }
}
