import FoliumMapTiler
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// Gives made-up pictures and writes down what was asked.
private final class Painter: MapPictures {
    let asked = Mutex<[MapTile]>([])
    let isClosed = Mutex(false)
    let answer: @Sendable (Int, MapTile) -> Result<Data, MapTilerProblem>
    /// While it is closed, answers wait behind it.
    let gate = Mutex(true)

    init(_ answer: @escaping @Sendable (Int, MapTile) -> Result<Data, MapTilerProblem> = { _, _ in .success(Data("a picture".utf8)) }) {
        self.answer = answer
    }

    func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data {
        let number = asked.withLock { asked in
            asked.append(tile)
            return asked.count
        }
        while !gate.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(2)) }
        return try answer(number, tile).get()
    }

    func close() { isClosed.withLock { $0 = true } }
    var count: Int { asked.withLock(\.count) }
}

private final class Pocket: MapKeyPlace {
    struct Closed: Error {}
    let key: Mutex<String?>
    let locked: Mutex<Bool>
    let reads = Mutex(0)
    /// How long the Keychain takes, in milliseconds.
    let pause: Int
    /// While it is closed, macOS asks somebody.
    let gate = Mutex(true)

    init(_ key: String? = nil, isLocked: Bool = false, pause: Int = 0) {
        self.key = Mutex(key)
        locked = Mutex(isLocked)
        self.pause = pause
    }

    private var isLocked: Bool {
        usleep(UInt32(pause * 1000))
        while !gate.withLock({ $0 }) { usleep(1000) }
        return locked.withLock { $0 }
    }

    func read() throws -> String? {
        reads.withLock { $0 += 1 }
        if isLocked { throw Closed() }
        return key.withLock { $0 }
    }
    func keep(_ key: String) throws {
        if isLocked { throw Closed() }
        self.key.withLock { $0 = key }
    }
    func forget() throws {
        if isLocked { throw Closed() }
        key.withLock { $0 = nil }
    }
    var kept: String? { key.withLock { $0 } }
}

/// One after the other, because a Keychain that waits holds a thread, and there are few.
@MainActor
@Suite(.serialized)
struct OnlineMapTests {
    private let size = CGSize(width: 1093, height: 292.4)
    private let frame = MapFrame(middle: Spot(47.96, -124.02), zoom: 9.93)
    private let settings = UserDefaults(suiteName: "folium-map-\(UUID())")!

    private func map(_ pocket: Pocket, _ painter: Painter) -> OnlineMap<Data> {
        OnlineMap(place: pocket, settings: settings, connect: { $0.count < 8 ? nil : painter }, decode: { $0 })
    }

    /// Waits until everything has arrived.
    private func settle(_ map: OnlineMap<Data>, _ isDone: () -> Bool) async {
        for _ in 0..<400 where !isDone() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func nothingIsAskedForWithoutAKey() async {
        let (pocket, painter) = (Pocket(), Painter())
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        #expect(await !map.use())
        #expect(await !map.use("abc"))
        #expect(map.problem == .notAKey && !map.isOn && !map.hasKey && painter.count == 0)
    }

    @Test func theKeyIsKeptOnceItHasWorked() async {
        let (pocket, painter) = (Pocket(), Painter())
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        #expect(await map.use("  goodkey1\n"))
        await settle(map) { map.missing == 0 }
        #expect(map.isOn && map.hasKey && map.problem == nil && pocket.kept == "goodkey1")
        // Each square once, and only those on the screen.
        #expect(painter.count == 12 && Set(painter.asked.withLock { $0 }) == Set(frame.tiles(in: size)))

        // A later start needs no typing.
        let next = Painter()
        let later = self.map(pocket, next)
        await later.show(frame, in: size)
        await settle(later) { later.missing == 0 && later.isOn }
        #expect(later.isOn && later.hasKey && next.count == 12 && pocket.reads.withLock { $0 } == 2)
    }

    @Test func aRefusedKeyIsNotKept() async {
        let (pocket, painter) = (Pocket(), Painter { _, _ in .failure(.refused) })
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        #expect(await !map.use("refusedkey"))
        #expect(map.problem == .service(.refused) && !map.isOn && pocket.kept == nil && painter.count == 1 && painter.isClosed.withLock { $0 })
        // It does not ask again by itself.
        await map.show(MapFrame(middle: Spot(47, -124), zoom: 9), in: size)
        #expect(painter.count == 1)
    }

    @Test func aKeyThatIsLockedLaterEndsTheMapWithThatReason() async {
        let (pocket, painter) = (Pocket("goodkey1"), Painter { number, _ in number > 5 ? .failure(.limited) : .success(Data([1])) })
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        await settle(map) { !map.isOn }
        #expect(!map.isOn && map.problem == .service(.limited) && pocket.kept == "goodkey1")
    }

    /// The offline map shows there, and the same squares are not fetched again and again.
    @Test func squaresThatCannotBeReadAreAskedForOnceAndTheMapStays() async {
        let (pocket, painter) = (Pocket("goodkey1"), Painter { number, _ in number > 1 ? .failure(.unreadable) : .success(Data([1])) })
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        await settle(map) { !map.isBusy }
        #expect(map.isOn && map.missing == 11 && painter.count == 12)
        let elsewhere = MapFrame(middle: Spot(10, 10), zoom: 9)
        await map.show(elsewhere, in: size)
        await settle(map) { !map.isBusy }
        let count = painter.count
        #expect(map.isOn && map.problem == nil && count > 12)
        await map.show(frame, in: size)
        // Whatever is asked for has begun by then.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(map.isOn && painter.count == count)
    }

    @Test func whatCannotBeReadAtFirstIsSaid() async {
        let map = map(Pocket(), Painter { _, _ in .failure(.unreadable) })
        await map.show(frame, in: size)
        #expect(await !map.use("goodkey1"))
        #expect(!map.isOn && map.problem == .service(.unreadable))
    }

    @Test func aWrongReplacementLeavesTheMapOn() async {
        let (pocket, good, bad) = (Pocket("goodkey1"), Painter(), Painter { _, _ in .failure(.refused) })
        let map = OnlineMap<Data>(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? good : bad }, decode: { $0 })
        await map.show(frame, in: size)
        #expect(await !map.use("otherkey1"))
        #expect(map.isOn && map.problem == .service(.refused) && pocket.kept == "goodkey1")
        #expect(!good.isClosed.withLock { $0 } && bad.isClosed.withLock { $0 })
    }

    @Test func theOfflineMapComesBackWhenPicturesEnd() async {
        let painter = Painter { number, _ in number > 5 ? .failure(.tooMany) : .success(Data([1])) }
        let map = map(Pocket("goodkey1"), painter)
        await map.show(frame, in: size)
        await settle(map) { !map.isOn }
        #expect(!map.isOn && map.problem == .service(.tooMany) && map.pictures.isEmpty && map.hasKey && painter.isClosed.withLock { $0 })
    }

    @Test func oneLostPictureIsAskedForAgainWhenTheMapMoves() async {
        let lost = frame.tiles(in: size)[7]
        let painter = Painter { number, tile in tile == lost && number < 13 ? .failure(.away) : .success(Data([1])) }
        let map = map(Pocket("goodkey1"), painter)
        await map.show(frame, in: size)
        await settle(map) { painter.count == 12 && map.missing == 1 }
        #expect(map.isOn && map.missing == 1 && map.problem == nil && painter.count == 12)
        await map.show(frame, in: size)
        await settle(map) { map.missing == 0 }
        #expect(map.missing == 0)
    }

    @Test func withoutAConnectionTheOfflineMapStays() async {
        let isAway = Mutex(false)
        let painter = Painter { _, _ in isAway.withLock { $0 } ? .failure(.away) : .success(Data([1])) }
        let map = map(Pocket("goodkey1"), painter)
        await map.show(frame, in: size)
        await settle(map) { map.missing == 0 }
        isAway.withLock { $0 = true }
        await map.show(MapFrame(middle: Spot(10, 10), zoom: 9), in: size)
        await settle(map) { !map.isOn }
        #expect(!map.isOn && map.problem == .service(.away) && map.hasKey)
        // The next try waits, or somebody asks for it.
        let asked = painter.count
        await map.show(frame, in: size)
        #expect(painter.count == asked)
        isAway.withLock { $0 = false }
        #expect(await map.use() && map.isOn)
    }

    @Test func whatWasFetchedIsNotFetchedAgain() async {
        let painter = Painter()
        let map = map(Pocket("goodkey1"), painter)
        await map.show(frame, in: size)
        await settle(map) { map.isOn && map.missing == 0 }
        await map.show(MapFrame(middle: Spot(47.96, -124.02), zoom: 10.93), in: size)
        // Until the right ones are there, the others lie below them.
        #expect(map.layers.first?.tile.zoom == 10)
        await settle(map) { map.missing == 0 }
        #expect(map.layers.allSatisfy { $0.tile.zoom == 11 })
        let asked = painter.count
        await map.show(frame, in: size)
        await settle(map) { map.missing == 0 }
        #expect(map.missing == 0 && painter.count == asked)
    }

    @Test func itStaysOfflineUntilSomebodyWantsItAgain() async {
        let (pocket, painter) = (Pocket("goodkey1"), Painter())
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        map.turnOff()
        #expect(!map.isOn && map.hasKey && map.problem == nil && map.pictures.isEmpty)
        let later = self.map(pocket, painter)
        let asked = painter.count
        await later.show(frame, in: size)
        #expect(!later.isOn && painter.count == asked)
        await later.readKey()
        #expect(later.hasKey)
        #expect(await later.use() && later.isOn)
        await later.forget()
        #expect(!later.isOn && !later.hasKey && pocket.kept == nil)
    }

    @Test func aLockedKeychainIsSaid() async {
        let map = map(Pocket(isLocked: true), Painter())
        await map.show(frame, in: size)
        #expect(map.problem == .notRead && !map.isOn)
        #expect(await map.use("goodkey1"))
        #expect(map.isOn && map.problem == .notKept)
    }

    // MARK: Found by the review

    @Test func aRefusedReplacementDoesNotFreezeWhatIsOnItsWay() async {
        let (good, bad) = (Painter(), Painter { _, _ in .failure(.refused) })
        let map = OnlineMap<Data>(place: Pocket("goodkey1"), settings: settings, connect: { $0 == "goodkey1" ? good : bad }, decode: { $0 })
        await map.show(frame, in: size)
        good.gate.withLock { $0 = false }
        await map.show(MapFrame(middle: Spot(10, 10), zoom: 9), in: size)
        #expect(await !map.use("otherkey1"))
        good.gate.withLock { $0 = true }
        await settle(map) { map.missing == 0 && !map.isBusy }
        #expect(map.isOn && map.missing == 0 && !map.isBusy)
    }

    @Test func aRemovedKeyIsNotUsedAgainEvenIfItIsStillThere() async {
        let (pocket, painter) = (Pocket("goodkey1"), Painter())
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        await settle(map) { !map.isBusy }
        pocket.locked.withLock { $0 = true }
        await map.forget()
        #expect(map.problem == .notForgotten && !map.hasKey)
        pocket.locked.withLock { $0 = false }
        let next = Painter()
        let later = self.map(pocket, next)
        await later.show(frame, in: size)
        #expect(!later.isOn && next.count == 0)
    }

    @Test func aDeniedKeychainCanBeAskedAgain() async {
        let pocket = Pocket("goodkey1", isLocked: true)
        let map = map(pocket, Painter())
        await map.show(frame, in: size)
        await map.show(frame, in: size)
        // Not with each movement of the map.
        #expect(map.problem == .notRead && pocket.reads.withLock { $0 } == 1)
        pocket.locked.withLock { $0 = false }
        #expect(await map.use() && map.isOn && map.hasKey && map.problem == nil)
    }

    @Test func aMistypedKeyDoesNotChangeWhatWasSaidBefore() async {
        let painter = Painter { _, _ in .failure(.away) }
        let map = map(Pocket("goodkey1"), painter)
        await map.show(frame, in: size)
        #expect(map.problem == .service(.away))
        #expect(await !map.use("abc"))
        #expect(await !map.use("ab"))
        map.endTyping()
        #expect(map.problem == .service(.away))
        // Without another key there is nothing to go back to.
        let empty = self.map(Pocket(), Painter { _, _ in .failure(.refused) })
        #expect(await !empty.use("refusedkey"))
        empty.endTyping()
        #expect(empty.problem == .service(.refused))
    }

    @Test func aClosedDialogDropsTheKeyThatIsBeingTried() async {
        let (pocket, painter) = (Pocket(), Painter())
        let map = map(pocket, painter)
        await map.show(frame, in: size)
        painter.gate.withLock { $0 = false }
        let dialog = Task { await map.use("goodkey1") }
        await settle(map) { painter.count == 1 }
        map.endTyping()
        painter.gate.withLock { $0 = true }
        #expect(await !dialog.value)
        #expect(!map.isOn && !map.isTrying && !map.hasKey && pocket.kept == nil && painter.count == 1)
    }

    @Test func nothingMoreIsAskedForOnceThePageIsGone() async {
        let painter = Painter()
        let map = map(Pocket("goodkey1"), painter)
        painter.gate.withLock { $0 = false }
        let page = Task { await map.show(frame, in: size) }
        await settle(map) { painter.count == 1 }
        map.hide()
        painter.gate.withLock { $0 = true }
        await page.value
        await settle(map) { !map.isBusy }
        #expect(map.isOn && painter.count == 1)
        await map.show(frame, in: size)
        await settle(map) { map.missing == 0 }
        #expect(map.missing == 0 && painter.count == 12)
    }

    @Test func aRemovedKeyIsNotWrittenBack() async {
        let pocket = Pocket(pause: 20)
        let map = map(pocket, Painter())
        await map.show(frame, in: size)
        let typing = Task { await map.use("goodkey1") }
        await settle(map) { map.hasKey }
        await map.forget()
        _ = await typing.value
        #expect(pocket.kept == nil && !map.hasKey && !map.isOn)
    }

    @Test func aTypedKeyWinsOverTheKeychain() async {
        let (old, new) = (Painter(), Painter())
        let pocket = Pocket("goodkey1")
        pocket.gate.withLock { $0 = false }
        let map = OnlineMap<Data>(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? old : new }, decode: { $0 })
        let page = Task { await map.show(frame, in: size) }
        await settle(map) { pocket.reads.withLock { $0 } == 1 }
        new.gate.withLock { $0 = false }
        let dialog = Task { await map.use("otherkey1") }
        await settle(map) { map.isTrying }
        pocket.gate.withLock { $0 = true }
        await page.value
        new.gate.withLock { $0 = true }
        #expect(await dialog.value)
        #expect(map.isOn && old.count == 0 && pocket.kept == "otherkey1")
    }

    @Test func aMoveDuringTheFirstQuestionDoesNotEndIt() async {
        let map = map(Pocket("goodkey1"), Painter())
        let page = Task { await map.show(frame, in: size) }
        page.cancel()
        await page.value
        #expect(map.isOn && map.problem == nil)
    }

    // MARK: Found by the look at the repairs

    @Test func theKeychainIsAskedOnceAtATime() async {
        for isLocked in [true, false] {
            let pocket = Pocket("goodkey1", isLocked: isLocked)
            pocket.gate.withLock { $0 = false }
            let map = map(pocket, Painter())
            let page = Task { await map.show(frame, in: size) }
            await settle(map) { pocket.reads.withLock { $0 } == 1 }
            let (moved, dialog) = (Task { await map.show(frame, in: size) }, Task { await map.readKey() })
            // Both have come to the question, because this comes after them.
            try? await Task.sleep(for: .milliseconds(30))
            pocket.gate.withLock { $0 = true }
            for task in [page, moved, dialog] { await task.value }
            #expect(pocket.reads.withLock { $0 } == 1, "locked \(isLocked)")
            #expect(map.isOn == !isLocked, "locked \(isLocked) \(String(describing: map.problem)) \(map.isTrying)")
        }
    }

    @Test func aNewReasonIsNotReplacedByTheOldOne() async {
        let good = Painter { number, _ in number > 12 ? .failure(.tooMany) : .success(Data([1])) }
        let bad = Painter { _, _ in .failure(.refused) }
        let map = OnlineMap<Data>(place: Pocket("goodkey1"), settings: settings, connect: { $0 == "goodkey1" ? good : bad }, decode: { $0 })
        await map.show(frame, in: size)
        await settle(map) { !map.isBusy }
        #expect(await !map.use("otherkey1"))
        await map.show(MapFrame(middle: Spot(10, 10), zoom: 9), in: size)
        await settle(map) { !map.isOn }
        map.endTyping()
        #expect(map.problem == .service(.tooMany))
    }

    @Test func aKeychainOpenedForTheDialogBringsTheMap() async {
        let pocket = Pocket("goodkey1", isLocked: true)
        let map = map(pocket, Painter())
        await map.show(frame, in: size)
        pocket.locked.withLock { $0 = false }
        await map.readKey()
        #expect(!map.isOn && map.problem == nil)
        map.endTyping()
        await settle(map) { map.isOn }
        #expect(map.isOn)
    }

    @Test func aKeyTypedWhileMacOSAsksCounts() async {
        let (old, new) = (Painter(), Painter())
        let pocket = Pocket("goodkey1")
        pocket.gate.withLock { $0 = false }
        let map = OnlineMap<Data>(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? old : new }, decode: { $0 })
        let first = Task { await map.use() }
        await settle(map) { pocket.reads.withLock { $0 } == 1 }
        let typed = Task { await map.use("otherkey1") }
        await settle(map) { map.isOn }
        pocket.gate.withLock { $0 = true }
        #expect(await typed.value)
        #expect(await !first.value)
        #expect(map.isOn && old.count == 0 && pocket.kept == "otherkey1")
    }

    @Test func aPageLeftWhileMacOSAsksAsksForNothing() async {
        let (pocket, painter) = (Pocket("goodkey1"), Painter())
        pocket.gate.withLock { $0 = false }
        let map = map(pocket, painter)
        let page = Task { await map.show(frame, in: size) }
        await settle(map) { pocket.reads.withLock { $0 } == 1 }
        map.hide()
        pocket.gate.withLock { $0 = true }
        await page.value
        #expect(painter.count == 0 && !map.isOn)
        await map.show(frame, in: size)
        #expect(map.isOn)
    }

    @Test func aKeyThatWasNotKeptIsKeptTheNextTime() async {
        let pocket = Pocket(isLocked: true)
        let map = map(pocket, Painter())
        #expect(await map.use("goodkey1"))
        #expect(map.problem == .notKept)
        pocket.locked.withLock { $0 = false }
        #expect(await map.use("goodkey1"))
        #expect(map.problem == nil && pocket.kept == "goodkey1")
    }

    // MARK: Squares

    @Test func theSquaresCoverTheMapWithoutAGap() {
        for (middle, zoom) in [(Spot(47.96, -124.02), 9.93), (Spot(-17, 179.9), 6.4), (Spot(84, 0), 3.5), (Spot(25, 0), 1), (Spot(0, 0), 17)] {
            var frame = MapFrame(middle: middle, zoom: zoom)
            frame.drag(by: .zero, in: size)
            let tiles = frame.tiles(in: size)
            let places = tiles.flatMap { frame.places(of: $0, in: size) }
            #expect(tiles.count == Set(tiles).count)
            for x in stride(from: 1.25, to: size.width, by: 91) {
                for y in stride(from: 1.25, to: size.height, by: 48) {
                    #expect(places.count { $0.contains(CGPoint(x: x, y: y)) } == 1, "\(middle.longitude) \(zoom): \(x), \(y)")
                }
            }
        }
    }

    /// The numbers are from OpenStreetMap's page about tile names: Forks at step 10.
    @Test func aSquareIsWhereItsNumbersSay() throws {
        let frame = MapFrame(middle: Spot(47.950, -124.385), zoom: 10)
        let tile = MapTile(zoom: 10, column: 158, row: 355)
        #expect(frame.tiles(in: size).contains(tile))
        let place = try #require(frame.places(of: tile, in: size).first)
        // Its upper left corner.
        let corner = frame.point(Spot(atan(sinh(.pi * (1 - 2 * 355.0 / 1024))) * 180 / .pi, 158.0 / 1024 * 360 - 180), in: size)
        #expect(abs(place.minX - corner.x) <= 0.5 && abs(place.minY - corner.y) <= 0.5 && place.width == 256)
    }

    #if canImport(Security)
        /// Only on a machine that is thrown away afterwards.
        @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] != nil)) func theKeychainKeepsOneKey() throws {
            let place = MapKeychain(service: "Folium test \(UUID())")
            #expect(try place.read() == nil)
            try place.keep("firstkey1")
            try place.keep("secondkey")
            #expect(try place.read() == "secondkey")
            try place.forget()
            try place.forget()
            #expect(try place.read() == nil)
        }
    #endif
}
