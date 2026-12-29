import FoliumBindings
import Foundation
@testable import FoliumKit
import Testing

@MainActor
struct OwnFolderTests {
    private let mac = PretendFolders { let folium = try Folium.syntheticOwn(); folium.simulateArchive(volume: "field"); return folium }

    private func started() async -> OwnFolder {
        let own = OwnFolder(system: mac.system)
        await own.start()
        return own
    }

    private func opened(_ name: String = "Holidays") async -> OwnFolder {
        let own = await started()
        mac.pick(PretendFolders.folder(name))
        await own.choose()
        return own
    }

    @Test func aFolderIsPickedOnceAndOpensAgainByItself() async {
        let own = await started()
        #expect(own.page == .welcome && mac.opened.isEmpty)
        // Somebody closes the dialog.
        mac.pick(nil)
        await own.choose()
        #expect(own.page == .welcome && own.remark == nil)
        // macOS never shows it.
        mac.change { $0.hasDialog = false }
        await own.choose()
        #expect(own.page == .welcome && own.remark == "macOS did not show its window for picking a folder. Try again." && !own.isBusy)
        mac.change { $0.hasDialog = true }
        mac.pick(PretendFolders.folder("Holidays"))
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
        await own.tend(.nothing)
        #expect(own.seat == .away && changes == 0)
        // It comes back under another path.
        let back = PretendFolders.folder("Holidays", at: "/Volumes/Holidays 1")
        mac.change { $0.folders[back.bookmark] = back }
        await own.tend(.nothing)
        #expect(own.seat == .here && changes == 1 && mac.change { $0.isIn })
        // Another disk is where it was.
        mac.change { $0.folders[back.bookmark] = PretendFolders.folder("Holidays", "another") }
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
        await own.tend(.nothing)
        #expect(own.seat == .away, "it does not hold the disk while macOS ejects it")
        await own.tend(.nothing, now: .now + .seconds(11))
        #expect(own.seat == .here)
        // A disk that is pulled out is noticed.
        try #require(own.folium).simulateArchive(volume: nil)
        await own.tend(.nothing)
        #expect(own.seat == .away)
    }

    @Test func itLooksThroughTheFolderNowAndThen() async {
        let own = await opened()
        var changes = 0
        own.onChange = { changes += 1 }
        own.cameToFront(.nothing)
        await own.tend(.nothing)
        #expect(changes == 0)
        own.cameToFront(.nothing, now: .now + .seconds(61))
        #expect(changes == 1)
        await own.tend(.nothing, now: .now + .seconds(601))
        #expect(changes == 1, "it has just looked")
        // A look would end what is being read, and a long video would begin again each time.
        for work in [OwnFolder.Work.reading, .listing] {
            own.cameToFront(work, now: .now + .seconds(700))
            await own.tend(work, now: .now + .seconds(700))
        }
        #expect(changes == 1)
        await own.tend(.nothing, now: .now + .seconds(700))
        #expect(changes == 2)
    }

    @Test func aFolderThatMayHaveMovedIsAskedAbout() async {
        _ = await opened()
        mac.change { $0.folders = [:] }
        var own = await started()
        mac.pick(PretendFolders.folder("Travels"))
        await own.choose()
        #expect(own.question == .init(known: "Holidays", picked: "Travels"))
        await own.answer(isSame: true)
        #expect(own.question == nil && own.seat == .here && own.next == nil && own.name == "Travels")
        own = await started()
        #expect(mac.opened.last == "/own/holidays Travels /Volumes/Travels")
        // Its former number is another folder now, which must not get the same catalog.
        mac.change { $0.folders = [:] }
        mac.pick(PretendFolders.folder("Holidays"))
        own = await started()
        await own.choose()
        await own.answer(isSame: false)
        #expect(own.next == "Holidays" && own.name == "Travels")
        _ = await started()
        #expect(mac.opened.last == "/own/holidays-2 Holidays /Volumes/Holidays")
    }

    @Test func aWrongAnswerCanBeTakenBack() async {
        // The other folder was taken for the known one.
        _ = await opened()
        let holidays = mac.change { $0.folders.removeValue(forKey: Data("Holidays".utf8)) }
        var own = await started()
        mac.pick(PretendFolders.folder("Lakes"))
        await own.choose()
        await own.answer(isSame: true)
        mac.pick(holidays)
        await own.choose()
        #expect(own.question == .init(known: "Lakes", picked: "Holidays"))
        await own.answer(isSame: true)
        #expect(own.name == "Holidays" && own.seat == .here && mac.change { $0.known.count } == 1)
        // The known one was taken for another.
        mac.change { $0.folders = [:] }
        own = await started()
        mac.pick(PretendFolders.folder("Travels"))
        await own.choose()
        await own.answer(isSame: false)
        own = await started()
        #expect(mac.opened.last == "/own/travels Travels /Volumes/Travels")
        mac.pick(PretendFolders.folder("Travels"))
        await own.choose()
        #expect(own.question == .init(known: "Holidays", picked: "Travels"))
        await own.answer(isSame: true)
        _ = await started()
        #expect(mac.opened.last == "/own/holidays Travels /Volumes/Travels")
        #expect(mac.change { $0.known.map(\.identity) } == ["travels", ""], "nothing is forgotten")
        // And once more the other way. Both have the catalogs they had.
        own = await started()
        mac.pick(PretendFolders.folder("Travels"))
        await own.choose()
        #expect(own.question == .init(known: "Holidays", picked: "Travels"))
        await own.answer(isSame: false)
        #expect(own.name == "Holidays" && own.seat == .away && own.next == "Travels" && mac.change { !$0.isIn })
        own = await started()
        #expect(mac.opened.last == "/own/travels Travels /Volumes/Travels")
        #expect(mac.change { $0.known.map(\.identity) } == ["travels", "holidays"])
        // Who says it twice is not asked again.
        for question in [OwnFolder.Question(known: "Lakes", picked: "Holidays"), nil] {
            mac.pick(PretendFolders.folder("Holidays"))
            await own.choose()
            #expect(own.question == question)
            await own.answer(isSame: true)
            #expect(own.next == "Holidays")
        }
    }

    @Test func aSecondStartOpensNothingTwice() async {
        let own = await opened()
        await own.start()
        #expect(own.page == .open && mac.opened.count == 1)
    }

    @Test func aDamagedCatalogLeadsToItsCopy() async {
        _ = await opened()
        mac.change { $0.isDamaged = true }
        #expect(await started().page == .lost)
        mac.change { $0.copies["/own/holidays"] = .onlyCopy(path: "/copy", taken: 1_700_000_000) }
        let own = await started()
        #expect(own.page == .restore(taken: Date(timeIntervalSince1970: 1_700_000_000)))
        mac.change { $0.isDamaged = false }
        await own.restore()
        #expect(own.page == .open && mac.change { $0.restored } == ["/copy"])
    }

    @Test func aFolderThatCannotBeReadDoesNotTakeThePlaceOfOneThatCan() async {
        let own = await opened()
        mac.change { $0.refusal = "This folder is on another computer." }
        mac.pick(PretendFolders.folder("Server"))
        await own.choose()
        #expect(own.next == nil && own.remark == "This folder is on another computer." && own.page == .open)
        mac.change { $0.refusal = nil }
        #expect(await started().name == "Holidays")
    }

    @Test func anotherFolderWaitsForTheNextStart() async {
        let own = await opened()
        mac.pick(PretendFolders.folder("Lakes"))
        await own.choose()
        #expect(own.question == nil && own.next == "Lakes" && own.name == "Holidays" && mac.opened.count == 1)
        // A bookmark that changed meanwhile does not put the old one first again.
        own.willUnmount("/Volumes/Holidays")
        await own.tend(.nothing, now: .now + .seconds(11))
        #expect(mac.change { $0.known.map(\.name) } == ["Lakes", "Holidays"])
        let next = await started()
        #expect(next.name == "Lakes" && next.page == .open)
        // And back again, to the catalog it had.
        mac.pick(PretendFolders.folder("Holidays"))
        await next.choose()
        #expect(next.next == "Holidays")
        _ = await started()
        #expect(mac.opened.last == "/own/holidays Holidays /Volumes/Holidays")
    }

    @Test func aFolderThatCannotBeOpenedIsForgotten() async {
        let own = await started()
        mac.change { $0.refusal = "This folder is on another computer." }
        mac.pick(PretendFolders.folder("Server"))
        await own.choose()
        #expect(own.page == .welcome && own.remark == "This folder is on another computer." && mac.change { $0.known.isEmpty && !$0.isIn })
        mac.change { $0.refusal = nil }
        mac.pick(PretendFolders.folder("Holidays"))
        await own.choose()
        #expect(own.page == .open && own.remark == nil)
        // One that was open before has work of somebody. Folium does not go back to the beginning.
        mac.change { $0.refusal = "Folium is open already, and only one can keep your work." }
        let second = await started()
        #expect(second.page == .refused("Folium is open already, and only one can keep your work.") && second.isSecond)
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

@MainActor
struct OwnFolderWordingTests {
    private func scan(finished: Int64? = 1, media: UInt64 = 0, unread: UInt64 = 0, other: UInt64 = 0, unreadable: [String] = [],
                      libraries: [String] = []) -> ScanAccount {
        ScanAccount(finished: finished, media: media, unread: unread, other: other, unreadable: unreadable, libraries: libraries,
                    missing: 0, restored: 0, interrupted: false)
    }

    @Test func whatWasLeftOutHasItsReason() {
        let left = scan(other: 2, unreadable: ["a/.x (it is hidden, left out)", "b (c).txt (it is hidden, left out)", "d (it cannot be read)"],
                        libraries: ["Old.photoslibrary"]).leftOut
        #expect(left.map(\.count) == [2, 2, 1, 1])
        #expect(left.contains(.init(why: "It is hidden", what: ".x, b (c).txt", count: 2)))
        #expect(left.contains(.init(why: "It cannot be read", what: "d", count: 1)))
        let many = scan(unreadable: (1...1200).map { "n\($0) (it cannot be read)" }).leftOut
        #expect(many.map(\.what) == ["n1, n2, n3, \(1197.formatted()) more"])
    }

    @Test func theCardSaysHowFarItIs() async throws {
        let folium = try Folium.syntheticOwn()
        let mac = PretendFolders { folium }
        mac.rememberOne()
        let own = OwnFolder(system: mac.system)
        await own.start()
        var report = try folium.archiveReport()
        func line() -> String { own.summary(report, isListing: false).line }
        report.scan = nil
        #expect(line() == "Looking through it")
        report.scan = scan(media: 10, unread: 4)
        #expect(line() == "4 files to read" && own.summary(report, isListing: false).share == 0.6)
        report.scan = scan(media: 10, other: 2)
        #expect(line() == "10 files read · 2 left out")
        report.scan = scan(media: 10)
        #expect(own.summary(report, isListing: false, waiting: .looksEmpty).line == "It looks empty now")
        #expect(line() == "10 files read" && own.summary(report, isListing: false).state == "Here")
    }

    @Test func aFolderIsNotCalledAnArchive() throws {
        let home = Home(try Folium.syntheticOwn())
        let archive = Home(try Folium.synthetic(catalogPath: nil))
        #expect(home == .folder("Photos") && archive == .archive)
        let said = [home.away("a").title, home.away("a").text, home.nowhere("a").title, home.nowhere("a").text, home.changed("a").text,
                    home.missing("a", isNowhere: true), home.missing("a", isNowhere: false), home.toPlay("this video", drive: "x"),
                    home.noOriginal(isAway: true, drive: "x"), home.noOriginal(isAway: false, drive: nil),
                    home.smallPreview, home.positionUnknown, home.departed, home.nothingDeparted, home.empty(nil)]
        #expect(said.allSatisfy { !$0.localizedCaseInsensitiveContains("archive") && !$0.contains("drive") }, "\(said)")
    }
}
