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

    func ask(for tile: MapTile = tile, _ answer: Recorder.Answer) async -> (Result<MapDrawing, MapTilerProblem>, [URLRequest]) {
        await asking(answer) { service in await Self.draw(service, tile) }
    }

    func asking<Found>(_ answer: Recorder.Answer, _ work: (MapTiler) async -> Found) async -> (Found, [URLRequest]) {
        Recorder.state.withLock { $0 = (answer, []) }
        let service = MapTiler(key: "not-a-real-key_1", answering: [Recorder.self])!
        defer { service.close() }
        return (await work(service), Recorder.state.withLock { $0.asked })
    }

    static func draw(_ service: MapTiler, _ tile: MapTile) async -> Result<MapDrawing, MapTilerProblem> {
        do throws(MapTilerProblem) { return .success(try await service.drawing(of: tile)) } catch { return .failure(error) }
    }

    @Test func itAsksForTheStyleAndASquareAndSendsTheKeyAndNothingElse() async throws {
        let (result, asked) = await ask(.init())
        let drawing = try result.get()
        #expect(drawing.land == MapColour("#102030") && drawing.water == MapColour("#405060") && drawing.shores.count == 1)
        #expect(asked.map { $0.url?.absoluteString } == [
            "https://api.maptiler.com/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/style.json?key=not-a-real-key_1",
            "https://api.maptiler.com/tiles/v4/9/79/177?key=not-a-real-key_1",
        ])
        for request in asked {
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
            let sent = Set((request.allHTTPHeaderFields ?? [:]).keys)
            #expect(sent.isSubset(of: ["User-Agent", "Accept", "Accept-Language", "Accept-Encoding"]), "\(sent)")
        }
    }

    @Test func fourSquaresOfTheMapAskOnce() async {
        let (found, asked) = await asking(.init()) { service in
            await withTaskGroup { group in
                for (column, row) in [(158, 354), (159, 354), (158, 355), (159, 355)] {
                    group.addTask { await Self.draw(service, MapTile(zoom: 10, column: column, row: row)) }
                }
                return await group.reduce(into: [Result<MapDrawing, MapTilerProblem>]()) { $0.append($1) }
            }
        }
        #expect(found.allSatisfy { (try? $0.get()) != nil } && asked.count == 2)
    }

    @Test func onlyTheLastSquaresAreKept() async {
        let (_, asked) = await asking(.init()) { service in
            for column in [Int](0...32) + [32, 0] { _ = await Self.draw(service, MapTile(zoom: 10, column: column * 2, row: 0)) }
        }
        #expect(asked.count == 35, "the style, 33 squares, and the first one again, which was let go")
    }

    @Test func whatFailedIsAskedForAgain() async throws {
        for path in ["style.json", "/tiles/"] {
            let (second, asked) = await asking(.init(status: 500, only: path)) { service in
                #expect(await Self.draw(service, Self.tile) == .failure(.away))
                Recorder.state.withLock { $0.answer = .init() }
                return await Self.draw(service, Self.tile)
            }
            #expect((try? second.get()) != nil && asked.count == 3, "\(path)")
        }
    }

    /// MapTiler sends nothing for a square without anything in it.
    @Test func aSquareWithoutContentIsLand() async throws {
        for status in [200, 204] {
            #expect(try await ask(.init(status: status, body: Data(), only: "/tiles/")).0.get().shores.isEmpty)
        }
    }

    /// Four parts of the earth and the finest step each have a square of map data.
    @Test func eachSquareOfTheMapLiesInOneOfTheData() {
        for (tile, source) in [((0, 0, 0), (0, 0, 0)), ((1, 1, 1), (0, 0, 0)), ((10, 158, 355), (9, 79, 177)), ((16, 65535, 3), (15, 32767, 1)), ((22, 4194303, 129), (15, 32767, 1))] {
            #expect(MapDrawing.source(of: MapTile(zoom: tile.0, column: tile.1, row: tile.2)) == MapTile(zoom: source.0, column: source.1, row: source.2))
        }
    }

    #if canImport(Darwin)
        // Swift for Linux cannot stand in for an answer that leads elsewhere.
        @Test func itFollowsNoAnswerToAnotherAddress() async {
            for address in ["https://example.com/map.png", "https://api.maptiler.com/other.png"] {
                let (result, asked) = await ask(.init(status: 302, location: address))
                #expect(result == .failure(.away))
                #expect(asked.count == 1 && asked.first?.url?.path().hasSuffix("/style.json") == true)
            }
        }
    #endif

    /// macOS stops an app that asks a session which has ended, so this must not.
    @Test func whatIsAskedAfterTheEndGoesNowhere() async throws {
        Recorder.state.withLock { $0 = (.init(), []) }
        let service = try #require(MapTiler(key: "not-a-real-key_1", answering: [Recorder.self]))
        service.close()
        await #expect(throws: MapTilerProblem.away) { try await service.picture(of: MapTile(zoom: 1, column: 0, row: 0)) }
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
        for path in ["style.json", "/tiles/"] {
            for (status, problem) in [(401, MapTilerProblem.refused), (403, .refused), (402, .tooMany), (429, .tooMany), (404, .nothingThere), (400, .nothingThere), (500, .away)] {
                #expect(await ask(.init(status: status, only: path)).0 == .failure(problem), "\(status) \(path)")
            }
            #expect(await ask(.init(body: Data("<!DOCTYPE html><p>Sign in".utf8), only: path)).0 == .failure(.unreadable), "a page to sign in is no map")
            #expect(await ask(.init(body: Data(count: 8_000_001), only: path)).0 == .failure(.unreadable))
            #expect(await ask(.init(status: nil, only: path)).0 == .failure(.away))
        }
        #expect(await ask(.init(status: 204, body: Data(), only: "style.json")).0 == .failure(.unreadable))
    }

    /// Those who ask at the same time wait for one answer, and no square is asked for with a refused key.
    @Test func aRefusedKeyIsSentForTheStyleAlone() async {
        let (found, asked) = await asking(.init(status: 403)) { service in
            await withTaskGroup { group in
                for column in 0..<6 { group.addTask { await Self.draw(service, MapTile(zoom: 10, column: column * 2, row: 0)) } }
                return await group.reduce(into: [Result<MapDrawing, MapTilerProblem>]()) { $0.append($1) }
            }
        }
        // A question that begins after the answer has come may ask once more.
        #expect(found.allSatisfy { $0 == .failure(.refused) } && asked.count < 6 && asked.allSatisfy { $0.url?.path().hasSuffix("/style.json") == true })
    }

    @Test func aGoodKeyIsToldFromAWrongOne() async {
        for (reason, problem) in [("403 Key usage restricted - Get your FREE key at https://cloud.maptiler.com/account/keys/", MapTilerProblem.limited),
                                  ("403 Invalid key - Get your FREE key at https://cloud.maptiler.com/account/keys/", .refused), ("", .refused),
                                  ("403 Access to rendered maps not allowed - Get your FREE key at https://cloud.maptiler.com/account/keys/", .notAllowed)] {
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

/// Answers in place of the network and notes what was asked. The style and the square are made up.
final class Recorder: URLProtocol {
    struct Answer {
        var status: Int? = 200
        var body: Data?
        var location: String?
        var reason: String?
        /// The answer counts for addresses with this in them, and all others are answered well.
        var only = ""
    }

    static let style = Data(##"{"layers": [{"type": "background", "paint": {"background-color": "#102030"}}, {"type": "fill", "source-layer": "water", "paint": {"fill-color": "#405060"}}]}"##.utf8)
    static let square = Made.layer("water", [(3, [:], [[(0, 0), (4096, 0), (4096, 4096)]])])
    static let state = Mutex<(answer: Answer, asked: [URLRequest])>((Answer(), []))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let answer = Self.state.withLock { state in
            state.asked.append(request)
            return state.answer.only.isEmpty || url.path().contains(state.answer.only) ? state.answer : Answer()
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
        client?.urlProtocol(self, didLoad: answer.body ?? (url.path().hasSuffix("/style.json") ? Self.style : Self.square))
        client?.urlProtocolDidFinishLoading(self)
    }
}
