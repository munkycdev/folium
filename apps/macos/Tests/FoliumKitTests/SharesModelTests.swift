import Foundation
@testable import FoliumKit
import Synchronization
import Testing

/// Shared albums without a window, with a site that exists in memory only (ADR 030).
@MainActor
struct SharesModelTests {
    let library: LibraryModel
    let shares: SharesModel
    let clock = Clock()
    var folium: Folium { library.folium }

    /// What time it is, and whether photos can be drawn.
    final class Clock: Sendable {
        let ahead = Mutex<Int64>(0)
        let draws = Mutex(true)
        var now: Int64 { Int64(Date.now.timeIntervalSince1970) + ahead.withLock { $0 } }
    }

    init() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanAndRead()
        await library.look(at: 0..<library.total)
        let root = URL(filePath: #filePath).appending(path: "../../../../../crates/folium-domain/src/fixtures/guests/guest.jpg").standardizedFileURL
        let picture = try #require(FileManager.default.contents(atPath: root.path))
        shares = SharesModel(folium: folium, now: { [clock] in clock.now }) { [clock] _, _ in
            clock.draws.withLock { $0 } ? GuestDrawing(small: picture, large: picture) : nil
        }
    }

    private func select(_ count: Int, where fits: (GridPhoto) -> Bool = { !$0.isVideo }) -> [Int64] {
        let some = (0..<library.total).compactMap { library.item(at: $0) }.filter(fits).prefix(count).map(\.capture)
        library.select(capture: some[0])
        for photo in some.dropFirst() { library.toggle((0..<library.total).first { library.item(at: $0)?.capture == photo }!) }
        return some
    }

    /// While the dialog is on the screen.
    private func whileMaking(_ done: @escaping @MainActor () -> Bool) async throws {
        let work = Task { await shares.makePictures() }
        defer { work.cancel() }
        try await wait(done)
    }

    private func wait(_ done: @MainActor () -> Bool) async throws {
        for _ in 0..<500 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("it never happens")
    }

    /// While the window is on the screen.
    private func whileSending(_ run: @MainActor () async throws -> Void) async throws {
        let work = Task { await shares.keepSending() }
        defer { work.cancel() }
        try await run()
    }

    private func draftReady() async throws { try await whileMaking { shares.draft?.obstacle == nil || shares.draft?.title == "" && shares.draft?.ready == shares.draft?.approved.count } }

    @Test func aSelectionIsMadeReadyApprovedAndSent() async throws {
        let some = select(3)
        #expect(await shares.begin(from: library, named: nil))
        #expect(shares.draft?.items.map(\.id) == some && shares.draft?.approved.count == 3)
        #expect(shares.draft?.obstacle == "Making pictures: 0 of 3")
        await shares.publish()
        #expect(shares.albums.isEmpty && shares.draft != nil, "nothing is approved before everything can be seen")
        try await draftReady()
        #expect(shares.draft?.obstacle == "The album needs a title.")
        shares.draft?.title = " Coast "
        shares.makeCover(some[1])
        shares.draft?.title = String(repeating: "a", count: 201)
        #expect(shares.draft?.obstacle == "This title is too long. It can have 200 characters.")
        shares.draft?.title = " Coast "
        #expect(shares.draft?.obstacle == nil && shares.draft?.guestAlbum.cover == 1 && shares.draft?.guestAlbum.title == "Coast")
        await shares.publish()
        let waiting = try #require(shares.shown)
        #expect(shares.draft == nil && waiting.title == "Coast" && waiting.cover == 1 && waiting.photos.count == 3)
        #expect(waiting.standing == "On its way" && waiting.access == "Nobody sees it yet" && shares.isBusy)
        let code = try #require(waiting.mainCode?.code)
        #expect(folium.simulatedGuestSees(code: code) == nil)
        try await whileSending {
            try await wait { !shares.isBusy }
            #expect(shares.shown?.standing == "Live" && shares.shown?.access == "View only")
            #expect(folium.simulatedGuestSees(code: code) == "Coast")
            #expect(await shares.guestPicture(shares.shown!.photos[0].large) != nil)
            // Without a code nobody comes in, and that is said.
            await shares.revoke(shares.shown!.codes[0].id)
            #expect(shares.shown?.mainCode?.standing == "Still works until the site confirms")
            try await wait { !shares.isBusy }
            #expect(folium.simulatedGuestSees(code: code) == nil)
            clock.ahead.withLock { $0 = 60 }
            await shares.refresh()
            #expect(shares.shown?.mainCode?.standing == "Revoked" && shares.shown?.needsCode == true && shares.shown?.access == "Nobody has a code")
            // However often somebody clicks, there is one code.
            let id = shares.shown!.id
            async let one: Void = shares.makeCode(id)
            async let two: Void = shares.makeCode(id)
            _ = await (one, two)
            await shares.makeCode(id)
            #expect(shares.shown?.codes.count == 2)
            try await wait { !shares.isBusy }
            #expect(shares.shown?.needsCode == false && shares.shown?.mainCode?.code != code)
        }
    }

    @Test func anAlbumIsOfferedAsAWhole() async throws {
        let some = select(4)
        let album = try folium.createAlbum(name: "Coast", captures: some)
        await library.show(.album(album))
        await library.look(at: 0..<library.total)
        library.select(0)
        #expect(await shares.begin(from: library, named: "Coast"))
        #expect(shares.draft?.title == "Coast" && shares.draft?.album == album && shares.draft?.approved.count == 4)
        // Whoever selects some of them means these, and can add the others.
        library.toggle(1)
        #expect(await shares.begin(from: library, named: "Coast"))
        #expect(shares.draft?.items.count == 4 && shares.draft?.approved.count == 2)
        // Whoever leaves and comes back finds the choices again, and other photos begin anew.
        shares.toggle(shares.draft!.items[3].id)
        shares.draft?.introduction = "Not lost"
        #expect(await shares.begin(from: library, named: "Coast"))
        #expect(shares.draft?.approved.count == 3 && shares.draft?.introduction == "Not lost")
        #expect(await shares.begin(from: library, named: "Coast", onlySelection: true))
        #expect(shares.draft?.items.count == 2 && shares.draft?.approved.count == 2 && shares.draft?.introduction == "")
        #expect(shares.draft?.title == "" && shares.draft?.album == nil)
        #expect(await shares.begin(from: library, named: "Coast"))
        shares.chooseAll(false)
        #expect(shares.draft?.obstacle == "Choose at least one photo." && shares.draft?.cover == nil)
        shares.toggle(shares.draft!.items[2].id)
        #expect(shares.draft?.cover == shares.draft?.items[2].id)
        shares.chooseAll(true)
        #expect(shares.draft?.approved.count == 4)
    }

    @Test func videosStayOutAndDamagedPhotosAreNamed() async throws {
        _ = select(1)
        let video = try #require((0..<library.total).first { library.item(at: $0)?.isVideo == true })
        library.toggle(video)
        clock.draws.withLock { $0 = false }
        #expect(await shares.begin(from: library, named: "Two"))
        try await whileMaking { shares.draft?.videos == 1 && shares.draft?.items.first?.picture == .impossible }
        #expect(shares.draft?.items.count == 1)
        #expect(shares.draft?.obstacle == "The marked photos can't be read. Leave them out.")
        library.select(video)
        #expect(await shares.begin(from: library, named: "None"))
        try await whileMaking { shares.draft?.videos == 1 }
        #expect(shares.draft?.obstacle == "Albums for guests show photos only. There is none here.")
    }

    @Test func nothingIsLostWithoutANetwork() async throws {
        _ = select(1)
        folium.simulateSite(site: .offline)
        #expect(await shares.begin(from: library, named: "Late"))
        try await draftReady()
        await shares.publish()
        try await whileSending {
            try await wait { !shares.isBusy }
            #expect(shares.trouble == .noAnswer && shares.shown?.state == .waiting)
            #expect(shares.mayQuit(), "nobody can get in")
            folium.simulateSite(site: .answers)
            await shares.tryAgain()
            try await wait { !shares.isBusy }
            #expect(shares.trouble == nil && shares.shown?.state == .live)
            // It was closed, and the site does not know yet.
            folium.simulateSite(site: .offline)
            folium.simulateSite(site: .refusesEntries)
            await shares.close(shares.shown!.id)
            try await wait { !shares.isBusy }
            #expect(shares.shown?.remark(nil) == "The site did not take it, and guests can still get in: this entry is at fault")
            folium.simulateSite(site: .offline)
            await shares.tryAgain()
            try await wait { !shares.isBusy }
            #expect(shares.shown?.access == "Guests can still get in")
            #expect(!shares.mayQuit() && shares.asksBeforeQuit)
            shares.quitsAnyway = true
            #expect(shares.mayQuit())
            shares.quitsAnyway = false
            folium.simulateSite(site: .answers)
            await shares.tryAgain()
            try await wait { !shares.isBusy }
            clock.ahead.withLock { $0 = 60 }
            await shares.refresh()
            #expect(shares.shown?.standing == "Closed" && shares.mayQuit())
            // Shared again as it was, and then without its words.
            let id = shares.shown!.id
            await shares.publishAgain(id)
            try await wait { !shares.isBusy }
            #expect(shares.shown?.state == .live && shares.shown?.title == "Late")
            await shares.eraseWords(id)
            #expect(shares.shown?.isErased == false && shares.notice?.isTrouble == true)
            await shares.close(id)
            try await wait { !shares.isBusy }
            clock.ahead.withLock { $0 = 120 }
            await shares.eraseWords(id)
            #expect(shares.shown?.name == "Title erased" && shares.shown?.photos.count == 1)
        }
    }

    @Test func whatWasNotSentCanBeStopped() async throws {
        _ = select(1)
        folium.simulateSite(site: .offline)
        #expect(await shares.begin(from: library, named: "Regretted"))
        try await draftReady()
        await shares.publish()
        let id = try #require(shares.shown?.id)
        await shares.stop(id)
        #expect(shares.shown?.standing == "Never published" && shares.shown?.mainCode?.standing == "Never worked")
        folium.simulateSite(site: .answers)
        try await whileSending { try await wait { !shares.isBusy } }
        #expect(shares.shown?.state == .stopped)
    }

    @Test func withoutASelectionNothingIsShared() async throws {
        #expect(shares.canShare)
        library.keepFirst()
        library.select(nil as Int?)
        #expect(await !shares.begin(from: library, named: nil))
        #expect(shares.notice?.text.hasPrefix("Select the photos") == true)
    }
}
