import FoliumBindings
import Foundation
@testable import FoliumKit
import Synchronization
import Testing

/// A Mac with folders, of which each can move, go away and make room for another.
private final class FakeMac: Sendable {
    struct Inside {
        var folders: [Data: FoundFolder] = [:]
        var picks: [FoundFolder?] = []
        var known: [KnownFolder] = []
        var kept: [String: KeptWork] = [:]
        var opened: [String] = []
        var restored: [String] = []
        var refusal: String?
        /// Whether macOS lets Folium read something at the moment.
        var isIn = false
    }

    let inside = Mutex(Inside())

    static func folder(_ name: String, _ identity: String? = nil, at path: String? = nil) -> FoundFolder {
        FoundFolder(path: path ?? "/Volumes/\(name)", name: name, identity: identity ?? name.lowercased(), bookmark: Data(name.utf8))
    }

    func change<T: Sendable>(_ change: @Sendable (inout Inside) -> sending T) -> T { inside.withLock { change(&$0) } }
    func pick(_ folder: FoundFolder?) {
        change { $0.picks.append(folder); if let folder { $0.folders[folder.bookmark] = folder } }
    }

    var system: FolderSystem {
        var system = FolderSystem(
            pick: { self.change { $0.picks.isEmpty ? nil : $0.picks.removeFirst() } },
            find: { bookmark in self.change { $0.folders[bookmark] } },
            enter: { bookmark in self.change { $0.isIn = $0.folders[bookmark] != nil; return $0.folders[bookmark] } },
            leave: { self.change { $0.isIn = false } },
            load: { self.change { $0.known } }, save: { known in self.change { $0.known = known } }, place: { "/own/" + $0 })
        system.kept = { place in self.change { $0.kept[place] ?? .nothing } }
        system.restore = { copy, place in self.change { $0.restored.append(copy); $0.kept[place] = .catalog } }
        system.open = { place, name, path in
            if let refusal = self.change({ $0.refusal }) { throw FoliumError.Refused(message: refusal) }
            self.change { $0.opened.append("\(place) \(name) \(path ?? "-")"); $0.kept[place] = .catalog }
            let folium = try Folium.syntheticOwn()
            folium.simulateArchive(volume: "field")
            return folium
        }
        return system
    }

    var opened: [String] { change { $0.opened } }
}

@MainActor
struct OwnFolderTests {
    private let mac = FakeMac()

    private func started() async -> OwnFolder {
        let own = OwnFolder(system: mac.system)
        await own.start()
        return own
    }

    private func opened(_ name: String = "Holidays") async -> OwnFolder {
        let own = await started()
        mac.pick(FakeMac.folder(name))
        await own.choose()
        return own
    }

    @Test func aFolderIsPickedOnceAndOpensAgainByItself() async {
        let own = await started()
        #expect(own.page == .welcome && mac.opened.isEmpty)
        // Somebody closes the dialog.
        mac.pick(nil)
        await own.choose()
        #expect(own.page == .welcome)
        mac.pick(FakeMac.folder("Holidays"))
        await own.choose()
        #expect(own.page == .open && own.seat == .here && own.name == "Holidays")
        let again = await started()
        #expect(again.page == .open && again.seat == .here)
        #expect(mac.opened == ["/own/holidays Holidays /Volumes/Holidays", "/own/holidays Holidays /Volumes/Holidays"])
    }

    @Test func withoutItsDiskTheCatalogIsThereAndTheFolderComesBack() async {
        _ = await opened()
        mac.change { $0.folders = [:] }
        let own = await started()
        #expect(own.page == .open && own.seat == .away && mac.opened.last == "/own/holidays Holidays -")
        var changes = 0
        own.onChange = { changes += 1 }
        await own.tend(isIdle: false)
        #expect(own.seat == .away && changes == 0)
        // It comes back under another path.
        let back = FakeMac.folder("Holidays", at: "/Volumes/Holidays 1")
        mac.change { $0.folders[back.bookmark] = back }
        await own.tend(isIdle: false)
        #expect(own.seat == .here && changes == 1 && mac.change { $0.isIn })
        // Another disk is where it was.
        mac.change { $0.folders[back.bookmark] = FakeMac.folder("Holidays", "another") }
        let other = await started()
        #expect(other.page == .open && other.seat == .other && !mac.change { $0.isIn })
        #expect(mac.opened.last == "/own/holidays Holidays -")
    }

    @Test func anEjectedDiskIsLetGo() async throws {
        let own = await opened()
        own.willUnmount("/Volumes/Holi")
        #expect(own.seat == .here)
        own.willUnmount("/Volumes/Holidays")
        #expect(own.seat == .away && !mac.change { $0.isIn })
        await own.tend(isIdle: false)
        #expect(own.seat == .away, "it does not hold the disk while macOS ejects it")
        await own.tend(isIdle: false, now: .now + .seconds(11))
        #expect(own.seat == .here)
        // A disk that is pulled out is noticed.
        try #require(own.folium).simulateArchive(volume: nil)
        await own.tend(isIdle: false)
        #expect(own.seat == .away)
    }

    @Test func itLooksThroughTheFolderNowAndThen() async {
        let own = await opened()
        var changes = 0
        own.onChange = { changes += 1 }
        own.cameToFront()
        await own.tend(isIdle: false)
        #expect(changes == 0)
        own.cameToFront(now: .now + .seconds(61))
        #expect(changes == 1)
        await own.tend(isIdle: false, now: .now + .seconds(601))
        #expect(changes == 1, "it has just looked")
        await own.tend(isIdle: false, now: .now + .seconds(700))
        #expect(changes == 2)
    }

    @Test func aFolderThatMayHaveMovedIsAskedAbout() async {
        _ = await opened()
        mac.change { $0.folders = [:] }
        var own = await started()
        mac.pick(FakeMac.folder("Travels"))
        await own.choose()
        #expect(own.question == .init(known: "Holidays", picked: "Travels"))
        await own.answer(isSame: true)
        #expect(own.question == nil && own.seat == .here && own.next == nil && own.name == "Travels")
        own = await started()
        #expect(mac.opened.last == "/own/holidays Travels /Volumes/Travels")
        // Its former number is another folder now, which must not get the same catalog.
        mac.change { $0.folders = [:] }
        mac.pick(FakeMac.folder("Holidays"))
        own = await started()
        await own.choose()
        await own.answer(isSame: false)
        #expect(own.next == "Holidays" && own.name == "Travels")
        _ = await started()
        #expect(mac.opened.last == "/own/holidays-2 Holidays /Volumes/Holidays")
    }

    @Test func anotherFolderWaitsForTheNextStart() async {
        let own = await opened()
        mac.pick(FakeMac.folder("Lakes"))
        await own.choose()
        #expect(own.question == nil && own.next == "Lakes" && own.name == "Holidays" && mac.opened.count == 1)
        // A bookmark that changed meanwhile does not put the old one first again.
        own.willUnmount("/Volumes/Holidays")
        await own.tend(isIdle: false, now: .now + .seconds(11))
        #expect(mac.change { $0.known.map(\.name) } == ["Lakes", "Holidays"])
        let next = await started()
        #expect(next.name == "Lakes" && next.page == .open)
        // And back again, to the catalog it had.
        mac.pick(FakeMac.folder("Holidays"))
        await next.choose()
        #expect(next.next == "Holidays")
        _ = await started()
        #expect(mac.opened.last == "/own/holidays Holidays /Volumes/Holidays")
    }

    @Test func aFolderThatCannotBeOpenedIsForgotten() async {
        let own = await started()
        mac.change { $0.refusal = "This folder is on another computer." }
        mac.pick(FakeMac.folder("Server"))
        await own.choose()
        #expect(own.page == .welcome && own.remark == "This folder is on another computer." && mac.change { $0.known.isEmpty && !$0.isIn })
        mac.change { $0.refusal = nil }
        mac.pick(FakeMac.folder("Holidays"))
        await own.choose()
        #expect(own.page == .open && own.remark == nil)
        // One that was open before has work of somebody. Folium does not go back to the beginning.
        mac.change { $0.refusal = "Folium is open already, and only one can keep your work." }
        #expect(await started().page == .refused("Folium is open already, and only one can keep your work."))
    }

    @Test func aLostCatalogIsNotBegunAnewByItself() async {
        _ = await opened()
        mac.change { $0.kept["/own/holidays"] = .onlyCopy(path: "/copy", taken: 1_700_000_000) }
        let own = await started()
        #expect(own.page == .restore(taken: Date(timeIntervalSince1970: 1_700_000_000)) && mac.opened.count == 1)
        await own.startAnew()
        #expect(mac.opened.count == 1, "there is a copy")
        await own.restore()
        #expect(own.page == .open && mac.change { $0.restored } == ["/copy"])
        for state in [KeptWork.nothing, .damaged] {
            mac.change { $0.kept["/own/holidays"] = state }
            let own = await started()
            #expect(own.page == .lost)
            await own.startAnew()
            #expect(own.page == .open)
        }
    }

    @Test func aFolderIsKnownByItsDiskAndNotByItsPath() {
        func facts(_ volume: String?, _ number: UInt64?, _ below: String, _ name: String = "Disk") -> String {
            FolderFacts(volume: volume, volumeName: name, volumeSize: 5, number: number, below: below).identity
        }
        #expect(facts("AB-1", 2, "") == "ab-1" && facts("AB-1", 77, "a/b") == "ab-1.n77")
        #expect(facts("AB-1", 77, "a/b") == facts("AB-1", 77, "moved"))
        #expect(facts("AB-1", nil, "a/b") != facts("AB-1", nil, "a/c"))
        // The two ways to write an accent are one name.
        #expect(facts("AB-1", nil, "e\u{301}") == facts("AB-1", nil, "\u{e9}"))
        #expect(facts(nil, nil, "") != facts(nil, nil, "", "Other"))
        let odd = facts("../x", nil, "../../y")
        #expect(!odd.contains("/") && !odd.contains(".."))
    }
}
