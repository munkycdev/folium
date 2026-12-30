import FoliumBindings
import FoliumMapTiler
import Foundation
import Testing

@testable import FoliumKit

/// The map with relief from Folium's side: what it tells the page, what it believes of it, and where the pins stand (ADR 033).
@MainActor
struct ReliefTests {
    private let size = CGSize(width: 1000, height: 400)
    private let settings = UserDefaults(suiteName: "folium-relief-\(UUID())")!

    /// A camera of its own, so that the formulas of Folium are not proved by themselves: looks from `away` screens over
    /// the middle, tilted towards the south. Gives the matrix that the engine would.
    private func matrix(_ latitude: Double, _ longitude: Double, zoom: Double, tilt: Double) -> [Double] {
        let (x0, y0) = ((longitude + 180) / 360, (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2)
        let (scale, far, angle) = (256 * pow(2, zoom), 600.0, tilt * .pi / 180)
        // Right, down and up in points of the screen, from the middle: sx = X, sy = Y cos - Z sin, depth = far - Y sin - Z cos.
        let up = scale
        let (wide, high) = (2 * far / Double(size.width), 2 * far / Double(size.height))
        let columns: [[Double]] = [
            [wide * scale, 0, 0, 0],
            [0, -high * scale * cos(angle), 0, -scale * sin(angle)],
            [0, high * up * sin(angle), 0, -up * cos(angle)],
            [-wide * scale * x0, high * scale * cos(angle) * y0, 0, far + scale * sin(angle) * y0],
        ]
        return columns.flatMap { $0 }
    }

    private func camera(_ latitude: Double, _ longitude: Double, zoom: Double = 11, turn: Double = 0, tilt: Double = 0) -> String {
        let words: [String: Any] = ["kind": "camera", "longitude": longitude, "latitude": latitude, "zoom": zoom, "turn": turn, "tilt": tilt,
                                    "width": 1000, "height": 400, "matrix": matrix(latitude, longitude, zoom: zoom, tilt: tilt)]
        return String(decoding: try! JSONSerialization.data(withJSONObject: words), as: UTF8.self)
    }

    /// The same height everywhere around a spot.
    private func heights(_ height: Double, around latitude: Double, _ longitude: Double, reach: Double = 0.02) -> String {
        let (x, y) = ((longitude + 180) / 360, (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2)
        return #"{"kind":"heights","nets":[{"left":\#(x - reach),"top":\#(y - reach),"right":\#(x + reach),"bottom":\#(y + reach),"side":2,"heights":[\#(height),\#(height),\#(height),\#(height)]}]}"#
    }

    private func pin(_ number: Int, _ latitude: Double, _ longitude: Double, photos: Int = 5) -> MapPin {
        MapPin(number: number, place: PlaceInfo(id: Int64(number + 1), name: "Place \(number)", region: "", country: "", latitude: latitude, longitude: longitude, isNear: false), photos: photos, capture: 1)
    }

    private final class Said { var orders: [[String: Any]] = [] }

    /// A page that is there, over a map with these pins.
    private func session(_ pins: [MapPin], pieces: MapRelayTests.Maker = .init(), patience: Duration = .seconds(20)) async throws -> (PlacesModel, OnlineMap, ReliefSession, Said) {
        let places = PlacesModel(folium: try Folium.synthetic(catalogPath: nil))
        places.replacePins(pins)
        places.place(in: size)
        let online = OnlineMap(place: Nowhere(), settings: settings, connect: { _ in pieces })
        #expect(await online.use("goodkey1"))
        let said = Said()
        let session = ReliefSession(places: places, online: online, patience: patience) { text in
            said.orders.append((try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:])
        }
        return (places, online, session, said)
    }

    private struct Nowhere: MapKeyPlace {
        func read() -> String? { nil }
        func keep(_ key: String) {}
        func forget() {}
    }

    private func settle(_ isDone: () -> Bool) async { for _ in 0..<400 where !isDone() { try? await Task.sleep(for: .milliseconds(5)) } }

    private func draw(_ session: ReliefSession, _ online: OnlineMap, _ latitude: Double, _ longitude: Double, tilt: Double = 35, height: Double = 0) async {
        session.hear(#"{"kind":"ready"}"#)
        _ = await MapRelayTests.ask(online.pieces!, MapRelayTests.square(1))
        session.hear(heights(height, around: latitude, longitude))
        session.hear(camera(latitude, longitude, tilt: tilt))
        session.hear(#"{"kind":"drawn","hasGround":true}"#)
        await settle { session.isDrawn }
    }

    @Test func thePageBeginsWhereTheOfflineMapIs() async throws {
        let (places, _, session, said) = try await session([pin(0, 47, -123)])
        #expect(said.orders.isEmpty)
        session.hear(#"{"kind":"ready"}"#)
        let begin = try #require(said.orders.first)
        #expect(begin["name"] as? String == "begin" && begin["turn"] == nil && begin["tilt"] == nil)
        #expect(abs((begin["latitude"] as! Double) - 47) < 1e-6 && begin["zoom"] as? Double == places.frame?.zoom)
        // Until it is drawn, both maps move.
        places.zoom(by: 1)
        #expect(said.orders.count == 2 && said.orders[1]["name"] as? String == "show" && said.orders[1]["zoom"] as? Double == places.frame?.zoom)
        #expect(!session.isDrawn && places.relief == nil)
    }

    @Test func pinsStandOnTheMountains() async throws {
        let (places, online, session, _) = try await session([pin(0, 47, -123), pin(1, 47.05, -123)])
        await draw(session, online, 47, -123, tilt: 0)
        #expect(places.relief != nil && places.frame?.zoom == 11)
        // Straight from above, and at the height of the sea, both maps agree.
        let flat = places.labels(chosen: nil)
        #expect(flat.count == 2 && flat[0].spot.distance(to: CGPoint(x: 500, y: 200)) < 0.01)
        #expect(flat[1].spot.distance(to: places.frame!.point(Spot(47.05, -123), in: size)) < 0.01)
        // From the side, 1,000 metres lift a pin by what they are wide, times the sine, and a little for being closer.
        session.hear(camera(47, -123, tilt: 45))
        session.hear(heights(1000, around: 47, -123))
        let points = 1000 / (40_075_016.68 * cos(47 * .pi / 180)) * 256 * 2048
        let lifted = points * sin(.pi / 4) * 600 / (600 - points * cos(.pi / 4))
        let found = try #require(places.labels(chosen: nil).first)
        #expect(abs(found.spot.x - 500) < 0.01 && abs(found.spot.y - (200 - lifted)) < 0.05, "\(found.spot) \(lifted)")
    }

    @Test func aPinKeepsItsHeightBesideTheNetAndIsNotShownBeforeItHasOne() async throws {
        let (places, online, session, _) = try await session([pin(0, 47, -123), pin(1, 47.05, -122.95)])
        await draw(session, online, 47, -123, tilt: 45, height: 500)
        let before = places.labels(chosen: nil).map(\.spot)
        #expect(before.count == 2)
        session.hear(heights(9, around: 10, 10))
        #expect(places.labels(chosen: nil).map(\.spot) == before)
        places.replacePins([pin(2, 47, -123)])
        #expect(places.labels(chosen: nil).isEmpty)
        session.hear(heights(500, around: 47, -123))
        #expect(places.labels(chosen: nil).map(\.spot) == [before[0]])
    }

    @Test func whatIsBehindTheOneWhoLooksIsNotOnTheMap() async throws {
        let (places, online, session, _) = try await session([pin(0, 47, -123), pin(1, 40, -123)])
        await draw(session, online, 47, -123, tilt: 70)
        #expect(places.labels(chosen: nil).map(\.id) == [1] && places.outside(chosen: nil).map(\.id) == [2])
    }

    /// The date line is in the middle of the map, and the engine counts on.
    @Test func pinsStandOnBothSidesOfTheDateLine() async throws {
        let (places, online, session, _) = try await session([pin(0, 0, 179.95), pin(1, 0, -179.95)])
        for middle in [180.0, -180, 540] {
            await draw(session, online, 0, middle, tilt: 0)
            #expect(places.labels(chosen: nil).count == 2, "\(middle)")
        }
    }

    @Test func theButtonsMoveThePageAndNotFolium() async throws {
        let (places, online, session, said) = try await session([pin(0, 47, -123), pin(1, 47.3, -122.5)])
        await draw(session, online, 47, -123)
        said.orders = []
        let before = places.frame
        places.zoom(by: 1, at: CGPoint(x: 10, y: 20))
        places.showAll()
        places.order(.north)
        places.order(.tilt(to: places.otherTilt))
        places.order(.press(CGPoint(x: 1, y: 2), isTurning: true))
        #expect(places.frame == before)
        #expect(said.orders.map { $0["name"] as? String } == ["closer", "fit", "turn", "tilt", "press"])
        #expect(said.orders[0]["by"] as? Double == 1 && said.orders[0]["x"] as? Double == 10)
        #expect(said.orders[1]["west"] as! Double == -123 && abs(said.orders[1]["north"] as! Double - 47.3) < 1e-9)
        #expect(said.orders[3]["to"] as? Double == 0 && said.orders[4]["isTurning"] as? Bool == true)
        session.hear(camera(48, -120, zoom: 13, turn: 20, tilt: 5))
        #expect(places.frame?.zoom == 13 && abs(places.frame!.middle.latitude - 48) < 1e-9 && places.otherTilt == 55)
    }

    @Test func theOfflineMapGoesOnWhereThePageEndedAndThePageComesBackTheSameWay() async throws {
        let (places, online, session, _) = try await session([pin(0, 47, -123)])
        await draw(session, online, 47, -123)
        session.hear(camera(47.2, -123, zoom: 12, turn: 80, tilt: 50))
        session.end()
        #expect(places.relief == nil && places.frame?.zoom == 12 && online.isOn, "to leave the page is no trouble")
        let said = Said()
        let next = ReliefSession(places: places, online: online) { said.orders.append(try! JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]) }
        next.hear(#"{"kind":"ready"}"#)
        #expect(said.orders.first?["turn"] as? Double == 80 && said.orders.first?["tilt"] as? Double == 50 && said.orders.first?["zoom"] as? Double == 12)
        // The one that has ended no longer has a say.
        session.hear(camera(10, 10))
        #expect(places.relief == nil && places.frame?.zoom == 12)
    }

    /// The engine says that it is done also when nothing came.
    @Test func anEmptyMapIsNotShown() async throws {
        for (answer, problem) in [(MapTilerProblem.notAllowed, OnlineMapProblem.service(.notAllowed)), (.nothingThere, .service(.nothingThere)), (.away, .service(.away))] {
            let maker = MapRelayTests.Maker { _, piece in piece == .style ? .success(Data([1])) : .failure(answer) }
            let (places, online, session, _) = try await session([pin(0, 47, -123)], pieces: maker)
            session.hear(#"{"kind":"ready"}"#)
            _ = await MapRelayTests.ask(online.pieces!, MapRelayTests.square(1))
            session.hear(camera(47, -123))
            session.hear(#"{"kind":"drawn"}"#)
            await settle { !online.isOn }
            #expect(!online.isOn && online.problem == problem && !session.isDrawn && places.relief == nil)
        }
    }

    @Test func aPageThatGivesUpOrFallsSilentBringsTheOfflineMap() async throws {
        for word in ["lost", "failed"] {
            let (places, online, session, _) = try await session([pin(0, 47, -123)])
            await draw(session, online, 47, -123)
            session.hear(#"{"kind":"\#(word)"}"#)
            #expect(!online.isOn && online.problem == .stopped && places.relief == nil && !session.isDrawn)
        }
        let (places, online, session, said) = try await session([pin(0, 47, -123)], patience: .milliseconds(200))
        await draw(session, online, 47, -123)
        session.hear(#"{"kind":"heard","number":1}"#)
        // The answer takes a moment, and some of these orders come just before somebody looks.
        for _ in 0..<40 {
            places.zoom(by: 0.1)
            let number = try #require(said.orders.last?["number"] as? Int)
            try? await Task.sleep(for: .milliseconds(20))
            session.hear(#"{"kind":"heard","number":\#(number)}"#)
        }
        #expect(online.isOn && session.isDrawn, "it has heard everything")
        places.zoom(by: 1)
        await settle { !online.isOn }
        #expect(online.problem == .stopped)
    }

    @Test func theLastWordsOfAPageThatIsGoneAreNotThoseOfTheNextOne() async throws {
        let (places, online, session, _) = try await session([pin(0, 47, -123)], patience: .milliseconds(20))
        session.startAgain = { true }
        session.hear(#"{"kind":"ready"}"#)
        _ = await MapRelayTests.ask(online.pieces!, MapRelayTests.square(1))
        // While Folium looks whether anything has come, the page ends.
        session.hear(camera(47, -123))
        session.hear(#"{"kind":"drawn"}"#)
        session.fail()
        session.hear(camera(47, -123))
        session.hear(#"{"kind":"drawn"}"#)
        try? await Task.sleep(for: .milliseconds(10))
        #expect(!session.isDrawn && places.relief == nil)
        session.startAgain = { false }
        await settle { !online.isOn }
        #expect(online.problem == .stopped)
    }

    /// A page that is new has nothing to answer to, so its silence is told by what it does not say and what does not come.
    @Test func aMapThatNeverComesIsNotWaitedForWithoutEnd() async throws {
        for (words, problem) in [([], OnlineMapProblem.notStarted), ([#"{"kind":"ready"}"#, #"{"kind":"heard","number":1}"#, #"{"kind":"trouble","text":"x"}"#], .stopped)] {
            let (_, online, session, _) = try await session([pin(0, 47, -123)], patience: .milliseconds(20))
            words.forEach(session.hear)
            await settle { !online.isOn }
            #expect(online.problem == problem)
        }
    }

    @Test func aPageThatNobodySeesMayRest() async throws {
        let (_, online, session, _) = try await session([pin(0, 47, -123)], patience: .milliseconds(10))
        session.isVisible = { false }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(online.isOn)
        session.end()
    }

    @Test func aPageThatFailsIsStartedAgainAndTheOfflineMapShowsMeanwhile() async throws {
        let (places, online, session, said) = try await session([pin(0, 47, -123)])
        var starts = 0
        session.startAgain = { starts += 1; return starts < 2 }
        await draw(session, online, 47, -123, tilt: 50)
        session.hear(#"{"kind":"lost"}"#)
        #expect(starts == 1 && online.isOn && !session.isDrawn && places.relief == nil)
        said.orders = []
        places.zoom(by: 1)
        #expect(said.orders.isEmpty, "nobody is there to hear it")
        await draw(session, online, 47, -123, tilt: 50)
        #expect(session.isDrawn && said.orders.first?["name"] as? String == "begin" && said.orders.first?["tilt"] as? Double == 50)
        session.hear(#"{"kind":"failed"}"#)
        #expect(!online.isOn && online.problem == .stopped)
    }

    @Test func withoutAnyPlaceThereIsTheWorldUntilTheFirstPlaceComes() async throws {
        let (places, online, session, said) = try await session([])
        session.hear(#"{"kind":"ready"}"#)
        #expect(said.orders.first?["name"] as? String == "begin" && said.orders.first?["zoom"] as? Double == 1.6)
        await draw(session, online, 25, 0, tilt: 0)
        #expect(session.isDrawn && places.frame == nil && places.canComeCloser)
        places.replacePins([pin(0, 47, -123)])
        places.place(in: size)
        #expect(said.orders.last?["name"] as? String == "show" && abs((said.orders.last?["latitude"] as! Double) - 47) < 1e-6)
    }

    @Test func thePageThatMacOSStartedAgainBeginsAnew() async throws {
        let (places, online, session, said) = try await session([pin(0, 47, -123)])
        await draw(session, online, 47, -123)
        said.orders = []
        session.hear(#"{"kind":"ready"}"#)
        #expect(!session.isDrawn && places.relief == nil && said.orders.map { $0["name"] as? String } == ["begin"] && said.orders[0]["tilt"] as? Double == 35)
    }

    @Test func nothingStrangeIsBelieved() {
        let good = camera(47, -123)
        #expect(MapReport(good) != nil)
        for text in ["", "{}", "[]", #"{"kind":"other"}"#, good.replacingOccurrences(of: "\"width\":1000", with: "\"width\":0"), good.replacingOccurrences(of: "\"latitude\":47", with: "\"latitude\":470"),
                     good.replacingOccurrences(of: "\"matrix\":[", with: "\"matrix\":[1,"), String(repeating: " ", count: 300_000) + good] {
            #expect(MapReport(text) == nil, "\(text.prefix(80))")
        }
        let net = #"{"left":0,"top":0,"right":1,"bottom":1,"side":2,"heights":[1,2,3,4]}"#
        guard case .heights(let taken) = MapReport(#"{"kind":"heights","nets":[\#(Array(repeating: net, count: 50).joined(separator: ","))]}"#) else { return #expect(Bool(false)) }
        #expect(taken.count == 2, "each of them costs time for every place")
        for nets in [#"{"left":0,"top":0,"right":1,"bottom":1,"side":2,"heights":[1,2,3]}"#, #"{"left":1,"top":0,"right":0,"bottom":1,"side":2,"heights":[1,2,3,4]}"#, #"{"left":0,"top":0,"right":1,"bottom":1,"side":2,"heights":[1,2,3,1e9]}"#] {
            #expect(MapReport(#"{"kind":"heights","nets":[\#(nets)]}"#) == .heights([]))
        }
    }

    @Test func aHeightLiesBetweenItsFourPoints() {
        let net = HeightNet(left: 0.2, top: 0.4, right: 0.4, bottom: 0.6, side: 3, heights: [0, 10, 20, 0, 10, 20, 100, 110, 120])
        for (x, y, height) in [(0.2, 0.4, 0.0), (0.4, 0.4, 20), (0.25, 0.45, 5), (0.3, 0.55, 60), (0.4, 0.6, 120), (1.3, 0.4, 10)] {
            #expect(abs((net.height(x, y) ?? -1) - height) < 1e-9, "\(x) \(y)")
        }
        #expect(net.height(0.19, 0.5) == nil && net.height(0.3, 0.61) == nil)
    }
}
