@testable import FoliumKit
import Testing

/// Taking back never reaches past the last change.
@MainActor
struct LastChangeTests {
    private func models() async throws -> (LibraryModel, AlbumsModel, LastChange) {
        let library = try await CatalogTests().library()
        let albums = AlbumsModel(folium: library.folium, changes: library.changes)
        return (library, albums, LastChange(library: library, albums: albums))
    }

    @Test func aChangeWithoutAWayBackEndsTheList() async throws {
        let (library, _, last) = try await models()
        #expect(last.title == nil)
        await last.takeBack()
        #expect(library.notice?.text == "There is nothing to take back.")

        library.select(0)
        await library.toggleFlag()
        #expect(last.title == "Undo Flag" && library.notice?.change == library.changes.last?.id)
        await library.confirmPairs()
        #expect(last.title == nil)
        await last.takeBack()
        #expect(library.notice?.text == "The last change cannot be taken back.")
        #expect(library.tally?.flagged == 1)

        await library.toggleFlag()
        #expect(last.title == "Undo Unflag")
        await last.takeBack()
        await last.takeBack()
        #expect(library.tally?.flagged == 1, "it stops where the list begins")
    }

    /// ADR 017: photos and albums share one way back.
    @Test func itGoesBackStepByStep() async throws {
        let (library, albums, last) = try await models()
        library.select(0)
        await library.rate(3)
        let id = try #require(await albums.createAlbum("Harbour"))
        #expect(last.title == "Undo New Album")
        await albums.changeName(of: try #require(albums.album(id)), to: "Pier")
        library.select(2)
        await library.toggleRejection()
        library.select(5)

        await last.takeBack()
        #expect(library.tally?.rejected == 0 && library.selectedIndex == 2, "it returns to the photo")
        await last.takeBack()
        #expect(albums.album(id)?.name == "Harbour")
        await last.takeBack()
        #expect(albums.albums.isEmpty && albums.putAway.map(\.id) == [id], "it is put away, not gone")
        await last.takeBack()
        #expect(library.details?.rating == 0 && library.selectedIndex == 0 && last.title == nil)
        await last.takeBack()
        #expect(library.notice?.text == "There is nothing to take back.")
    }

    @Test func manyQuickStepsBackAreTakenInOrder() async throws {
        let (library, _, last) = try await models()
        library.select(0)
        for turn in 0..<(ChangeLog.kept + 5) { await library.rate(turn % 5 + 1) }
        async let first: Void = last.takeBack()
        async let second: Void = last.takeBack()
        _ = await (first, second)
        #expect(library.details.map { Int($0.rating) } == (ChangeLog.kept + 2) % 5 + 1)
        for _ in 0..<(ChangeLog.kept - 2) { await last.takeBack() }
        #expect(last.title == nil && library.details?.rating == 5, "the oldest five are forgotten")
    }

    /// ADR 017: a mark can go on to the next photo.
    @Test func aMarkGoesOnToTheNextPhoto() async throws {
        let (library, _, last) = try await models()
        library.select(0)
        await library.rate(3)
        #expect(library.selectedIndex == 0, "it is off at first")
        library.goesOn = true
        let name = try #require(library.item(at: 0)?.stem)
        await library.toggleFlag()
        #expect(library.selectedIndex == 1 && library.notice?.text == "Flagged \(name)")
        await library.toggleRejection()
        await library.rate(4)
        #expect(library.selectedIndex == 3 && library.item(at: 2)?.rating == 4)
        #expect(library.item(at: 1)?.rejected == true && library.destination?.index == 3)
        await last.takeBack()
        #expect(library.selectedIndex == 2 && library.details?.rating == 0, "taking it back returns")

        // Taking a mark off is a correction, and stays.
        library.select(0)
        await library.rate(3)
        #expect(library.selectedIndex == 0 && library.details?.rating == 0)
        // Neither do several photos go on, nor the last one, nor stars on a tile.
        library.toggle(1)
        await library.rate(2)
        #expect(library.selected.count == 2)
        library.select(library.total - 1)
        await library.rate(2)
        #expect(library.selectedIndex == library.total - 1)
        #expect(library.notice?.text.hasSuffix("rated 2 / 5 · That was the last photo") == true)
        library.select(4)
        await library.rate(5, only: 4)
        #expect(library.selectedIndex == 4)

        // Two quick keys go to two photos, once each.
        await library.show(.unrated)
        library.select(1)
        let (first, second) = (library.item(at: 1)?.capture, library.item(at: 2)?.capture)
        let total = library.total
        async let one: Void = library.rate(1)
        async let two: Void = library.rate(1)
        _ = await (one, two)
        #expect(library.total == total - 2 && library.selectedIndex == 1)
        await library.show(.all)
        for photo in [first, second] {
            #expect(try photo.map { try library.folium.libraryDetails(capture: $0).rating } == 1)
        }
    }

    @Test func aMarkThatMovesAPhotoStillGoesOnToTheOneAfterIt() async throws {
        let (library, _, _) = try await models()
        await library.sort(.rating)
        library.goesOn = true
        library.select(3)
        let next = try #require(library.item(at: 4)?.capture)
        await library.rate(5)
        #expect(library.selection == next && library.selectedIndex == 4, "it went to the top")
        library.select(0)
        let second = try #require(library.item(at: 1)?.capture)
        await library.rate(1)
        #expect(library.selection == second)
    }

    /// The next photo is on a page that nobody has read, and moves away before it is.
    @Test func itGoesOnPastTheEndOfAPageDuringAScan() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        let card = ImportModel(folium: folium)
        card.simulateCardInserted()
        card.importNew()
        // Behind the import a reader goes on, and while it reads the drive no other one can.
        await card.settleDrive()
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.sort(.oldest)
        library.goesOn = true
        let edge = LibraryModel.pageSize - 1
        try #require(library.total > edge + 1)
        library.select(edge)
        try #require(library.item(at: edge) != nil && library.item(at: edge + 1) == nil)
        let next = try folium.libraryCaptures(
            filter: library.view.filter, order: library.view.order, skip: UInt32(edge + 1), limit: 1)
        folium.simulateSampleLibrary()
        try folium.scanAndRead()
        await library.toggleFlag()
        #expect(library.selection == next.first)
        #expect(library.selectedIndex.map { $0 > edge + 1 } == true, "older photos came before it")
    }

    /// New photos can arrive above between two keys.
    @Test func itGoesOnToTheNextPhotoDuringAnImport() async throws {
        let (library, _, _) = try await models()
        library.goesOn = true
        library.select(5)
        let next = try #require(library.item(at: 6)?.capture)
        let card = ImportModel(folium: library.folium)
        library.folium.simulateArchive(volume: "field")
        card.simulateCardInserted()
        card.importNew()
        await card.settle()
        await library.toggleFlag()
        #expect(library.selection == next)
    }

    @Test func theMessageSaysWhatAMarkHasReplaced() async throws {
        let (library, _, last) = try await models()
        library.select(1)
        await library.toggleFlag()
        library.select(2)
        await library.toggleRejection()
        library.select(1)
        await library.extend(to: 3)
        await library.toggleRejection()
        #expect(library.notice?.text == "Rejected 3 items · 1 flag taken off" && library.tally?.rejected == 3)
        await last.takeBack()
        #expect(library.notice?.text == "Taken back: Reject" && library.selected.count == 3)
        #expect(library.tally?.flagged == 1 && library.tally?.rejected == 1)
        await library.toggleFlag()
        #expect(library.notice?.text == "Flagged 3 items · 1 rejection taken back")
    }

    @Test func aStepBackThatFailsCanBeTriedAgain() async throws {
        struct Trouble: Error {}
        let (library, _, last) = try await models()
        for isAboutAlbums in [false, true] {
            library.changes.add(Change(title: "Undo Something", isAboutAlbums: isAboutAlbums) { _ in throw Trouble() })
            await last.takeBack()
            #expect(last.title == "Undo Something" && library.changes.changes.count == (isAboutAlbums ? 2 : 1))
        }
    }

    @Test func aMessageIsNoChange() async throws {
        let (library, albums, last) = try await models()
        library.select(0)
        let photo = try #require(library.selection)
        await library.toggleFlag()
        let id = try #require(await albums.createAlbum("Harbour"))
        let album = try #require(albums.album(id))
        await albums.choose(.include, for: [photo], in: album)
        library.say("Nothing on that day.")
        await last.takeBack()
        #expect(albums.counts[album.id]?.photos == 0 && library.tally?.flagged == 1)
    }

    @Test func whatIsInTheAlbumAlreadyIsNoChange() async throws {
        let (library, albums, last) = try await models()
        library.select(0)
        let photo = try #require(library.selection)
        let id = try #require(await albums.createAlbum("Harbour", with: [photo]))
        await library.toggleFlag()
        await albums.choose(.include, for: [photo], in: try #require(albums.album(id)))
        #expect(albums.notice?.text == "Already in Harbour" && last.title == "Undo Flag")
    }

    @Test func itCountsBeforeThePhotosHaveBeenReadAgain() async throws {
        let (library, albums, last) = try await models()
        let id = try #require(await albums.createAlbum("Harbour"))
        let album = try #require(albums.album(id))
        library.select(0)
        let photo = try #require(library.selection)
        await albums.choose(.include, for: [photo], in: album)
        async let flagged: Void = library.toggleFlag()
        while last.title != "Undo Flag" { await Task.yield() }
        await last.takeBack()
        await flagged
        await library.reload()
        #expect(library.tally?.flagged == 0 && albums.counts[album.id]?.photos == 1)
    }
}
