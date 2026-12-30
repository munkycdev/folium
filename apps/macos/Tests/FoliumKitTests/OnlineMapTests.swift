import FoliumMapTiler
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

private typealias Maker = MapRelayTests.Maker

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
    private let settings = UserDefaults(suiteName: "folium-map-\(UUID())")!

    private func map(_ pocket: Pocket, _ maker: Maker) -> OnlineMap {
        OnlineMap(place: pocket, settings: settings, connect: { $0.count < 8 ? nil : maker })
    }

    /// Waits until everything has arrived.
    private func settle(_ map: OnlineMap, _ isDone: () -> Bool) async {
        for _ in 0..<400 where !isDone() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func nothingIsAskedForWithoutAKey() async {
        let (pocket, maker) = (Pocket(), Maker())
        let map = map(pocket, maker)
        await map.look()
        #expect(await !map.use())
        #expect(await !map.use("abc"))
        #expect(map.problem == .notAKey && !map.isOn && !map.hasKey && maker.count == 0)
    }

    @Test func theKeyIsKeptOnceItHasWorked() async {
        let (pocket, maker) = (Pocket(), Maker())
        let map = map(pocket, maker)
        await map.look()
        #expect(await map.use("  goodkey1\n"))
        #expect(map.isOn && map.hasKey && map.problem == nil && pocket.kept == "goodkey1")
        // What the map looks like is enough to know that, and the page asks for the rest.
        #expect(maker.asked.withLock { $0 } == [.style])

        // A later start needs no typing.
        let next = Maker()
        let later = self.map(pocket, next)
        await later.look()
        #expect(later.isOn && later.hasKey && next.count == 1 && pocket.reads.withLock { $0 } == 2)
    }

    @Test func aRefusedKeyIsNotKept() async {
        let (pocket, maker) = (Pocket(), Maker { _, _ in .failure(.refused) })
        let map = map(pocket, maker)
        await map.look()
        #expect(await !map.use("refusedkey"))
        #expect(map.problem == .service(.refused) && !map.isOn && pocket.kept == nil && maker.count == 1 && maker.isClosed.withLock { $0 })
        // It does not ask again by itself.
        await map.look()
        #expect(maker.count == 1)
    }

    @Test func whatCannotBeReadAtFirstIsSaid() async {
        let map = map(Pocket(), Maker { _, _ in .failure(.unreadable) })
        await map.look()
        #expect(await !map.use("goodkey1"))
        #expect(!map.isOn && map.problem == .service(.unreadable))
    }

    @Test func aWrongReplacementLeavesTheMapOn() async {
        let (pocket, good, bad) = (Pocket("goodkey1"), Maker(), Maker { _, _ in .failure(.refused) })
        let map = OnlineMap(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? good : bad })
        await map.look()
        #expect(await !map.use("otherkey1"))
        #expect(map.isOn && map.problem == .service(.refused) && pocket.kept == "goodkey1")
        #expect(!good.isClosed.withLock { $0 } && bad.isClosed.withLock { $0 })
    }

    @Test func itStaysOfflineUntilSomebodyWantsItAgain() async {
        let (pocket, maker) = (Pocket("goodkey1"), Maker())
        let map = map(pocket, maker)
        await map.look()
        map.turnOff()
        #expect(!map.isOn && map.hasKey && map.problem == nil)
        let later = self.map(pocket, maker)
        let asked = maker.count
        await later.look()
        #expect(!later.isOn && maker.count == asked)
        await later.readKey()
        #expect(later.hasKey)
        #expect(await later.use() && later.isOn)
        await later.forget()
        #expect(!later.isOn && !later.hasKey && pocket.kept == nil)
    }

    @Test func aLockedKeychainIsSaid() async {
        let map = map(Pocket(isLocked: true), Maker())
        await map.look()
        #expect(map.problem == .notRead && !map.isOn)
        #expect(await map.use("goodkey1"))
        #expect(map.isOn && map.problem == .notKept)
    }

    // MARK: Found by the review

    @Test func aRemovedKeyIsNotUsedAgainEvenIfItIsStillThere() async {
        let (pocket, maker) = (Pocket("goodkey1"), Maker())
        let map = map(pocket, maker)
        await map.look()
        pocket.locked.withLock { $0 = true }
        await map.forget()
        #expect(map.problem == .notForgotten && !map.hasKey)
        pocket.locked.withLock { $0 = false }
        let next = Maker()
        let later = self.map(pocket, next)
        await later.look()
        #expect(!later.isOn && next.count == 0)
    }

    @Test func aDeniedKeychainCanBeAskedAgain() async {
        let pocket = Pocket("goodkey1", isLocked: true)
        let map = map(pocket, Maker())
        await map.look()
        await map.look()
        // Not with each movement of the map.
        #expect(map.problem == .notRead && pocket.reads.withLock { $0 } == 1)
        pocket.locked.withLock { $0 = false }
        #expect(await map.use() && map.isOn && map.hasKey && map.problem == nil)
    }

    @Test func aMistypedKeyDoesNotChangeWhatWasSaidBefore() async {
        let maker = Maker { _, _ in .failure(.away) }
        let map = map(Pocket("goodkey1"), maker)
        await map.look()
        #expect(map.problem == .service(.away))
        #expect(await !map.use("abc"))
        #expect(await !map.use("ab"))
        map.endTyping()
        #expect(map.problem == .service(.away))
        // Without another key there is nothing to go back to.
        let empty = self.map(Pocket(), Maker { _, _ in .failure(.refused) })
        #expect(await !empty.use("refusedkey"))
        empty.endTyping()
        #expect(empty.problem == .service(.refused))
    }

    @Test func aClosedDialogDropsTheKeyThatIsBeingTried() async {
        let (pocket, maker) = (Pocket(), Maker())
        let map = map(pocket, maker)
        await map.look()
        maker.gate.withLock { $0 = false }
        let dialog = Task { await map.use("goodkey1") }
        await settle(map) { maker.count == 1 }
        map.endTyping()
        maker.gate.withLock { $0 = true }
        #expect(await !dialog.value)
        #expect(!map.isOn && !map.isTrying && !map.hasKey && pocket.kept == nil && maker.count == 1)
    }

    @Test func aRemovedKeyIsNotWrittenBack() async {
        let pocket = Pocket(pause: 20)
        let map = map(pocket, Maker())
        await map.look()
        let typing = Task { await map.use("goodkey1") }
        await settle(map) { map.hasKey }
        await map.forget()
        _ = await typing.value
        #expect(pocket.kept == nil && !map.hasKey && !map.isOn)
    }

    @Test func aTypedKeyWinsOverTheKeychain() async {
        let (old, new) = (Maker(), Maker())
        let pocket = Pocket("goodkey1")
        pocket.gate.withLock { $0 = false }
        let map = OnlineMap(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? old : new })
        let page = Task { await map.look() }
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
        let map = map(Pocket("goodkey1"), Maker())
        let page = Task { await map.look() }
        page.cancel()
        await page.value
        #expect(map.isOn && map.problem == nil)
    }

    // MARK: Found by the look at the repairs

    @Test func theKeychainIsAskedOnceAtATime() async {
        for isLocked in [true, false] {
            let pocket = Pocket("goodkey1", isLocked: isLocked)
            pocket.gate.withLock { $0 = false }
            let map = map(pocket, Maker())
            let page = Task { await map.look() }
            await settle(map) { pocket.reads.withLock { $0 } == 1 }
            let (moved, dialog) = (Task { await map.look() }, Task { await map.readKey() })
            // Both have come to the question, because this comes after them.
            try? await Task.sleep(for: .milliseconds(30))
            pocket.gate.withLock { $0 = true }
            for task in [page, moved, dialog] { await task.value }
            #expect(pocket.reads.withLock { $0 } == 1, "locked \(isLocked)")
            #expect(map.isOn == !isLocked, "locked \(isLocked) \(String(describing: map.problem)) \(map.isTrying)")
        }
    }

    @Test func aNewReasonIsNotReplacedByTheOldOne() async {
        let good = Maker { _, piece in piece == .style ? .success(Data([1])) : .failure(.tooMany) }
        let bad = Maker { _, _ in .failure(.refused) }
        let map = OnlineMap(place: Pocket("goodkey1"), settings: settings, connect: { $0 == "goodkey1" ? good : bad })
        await map.look()
        #expect(await !map.use("otherkey1"))
        _ = await MapRelayTests.ask(map.pieces!, .squares(set: "v4"))
        await settle(map) { !map.isOn }
        map.endTyping()
        #expect(map.problem == .service(.tooMany))
    }

    @Test func aKeychainOpenedForTheDialogBringsTheMap() async {
        let pocket = Pocket("goodkey1", isLocked: true)
        let map = map(pocket, Maker())
        await map.look()
        pocket.locked.withLock { $0 = false }
        await map.readKey()
        #expect(!map.isOn && map.problem == nil)
        map.endTyping()
        await settle(map) { map.isOn }
        #expect(map.isOn)
    }

    @Test func aKeyTypedWhileMacOSAsksCounts() async {
        let (old, new) = (Maker(), Maker())
        let pocket = Pocket("goodkey1")
        pocket.gate.withLock { $0 = false }
        let map = OnlineMap(place: pocket, settings: settings, connect: { $0 == "goodkey1" ? old : new })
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
        let (pocket, maker) = (Pocket("goodkey1"), Maker())
        pocket.gate.withLock { $0 = false }
        let map = map(pocket, maker)
        let page = Task { await map.look() }
        await settle(map) { pocket.reads.withLock { $0 } == 1 }
        map.hide()
        pocket.gate.withLock { $0 = true }
        await page.value
        #expect(maker.count == 0 && !map.isOn)
        await map.look()
        #expect(map.isOn)
    }

    @Test func aKeyThatWasNotKeptIsKeptTheNextTime() async {
        let pocket = Pocket(isLocked: true)
        let map = map(pocket, Maker())
        #expect(await map.use("goodkey1"))
        #expect(map.problem == .notKept)
        pocket.locked.withLock { $0 = false }
        #expect(await map.use("goodkey1"))
        #expect(map.problem == nil && pocket.kept == "goodkey1")
    }

    // MARK: What the page asks for

    @Test func aRefusalInTheMiddleBringsTheOfflineMapWithItsReason() async {
        for problem in [MapTilerProblem.tooMany, .limited, .refused] {
            let (pocket, maker) = (Pocket("goodkey1"), Maker { _, piece in piece == .style ? .success(Data([1])) : .failure(problem) })
            let map = map(pocket, maker)
            await map.look()
            #expect(map.isOn)
            _ = await MapRelayTests.ask(map.pieces!, .squares(set: "v4"))
            await settle(map) { !map.isOn }
            #expect(!map.isOn && map.problem == .service(problem) && map.hasKey && pocket.kept == "goodkey1" && maker.isClosed.withLock { $0 })
            #expect(map.pieces == nil)
        }
    }

    @Test func withoutAConnectionTheNextTryWaitsOrSomebodyAsksForIt() async {
        let isAway = Mutex(false)
        let maker = Maker { _, _ in isAway.withLock { $0 } ? .failure(.away) : .success(Data([1])) }
        let map = map(Pocket("goodkey1"), maker)
        await map.look()
        isAway.withLock { $0 = true }
        _ = await MapRelayTests.ask(map.pieces!, (0..<6).map(MapRelayTests.square))
        await settle(map) { !map.isOn }
        #expect(!map.isOn && map.problem == .service(.away) && map.hasKey)
        let asked = maker.count
        await map.look()
        #expect(maker.count == asked)
        isAway.withLock { $0 = false }
        #expect(await map.use() && map.isOn)
    }

    /// The old relay may still have answers on their way when a new key was typed.
    @Test func troubleWithTheOldKeyDoesNotEndTheMapOfTheNewOne() async {
        let (old, new) = (Maker { _, piece in piece == .style ? .success(Data([1])) : .failure(.tooMany) }, Maker())
        let map = OnlineMap(place: Pocket("goodkey1"), settings: settings, connect: { $0 == "goodkey1" ? old : new })
        await map.look()
        let before = map.pieces!
        #expect(await map.use("otherkey1"))
        _ = await MapRelayTests.ask(before, .squares(set: "v4"))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(map.isOn && map.problem == nil && map.run == 2)
    }
}
