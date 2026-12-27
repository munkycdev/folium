import FoliumBindings
import FoliumKit
import Testing

/// What happens when somebody is faster than the catalog, or has more photos than fit on a page.
@MainActor
@Suite(.serialized)
struct HasteTests {
    private func library(withCard: Bool = false) async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanArchive()
        if withCard {
            let card = ImportModel(folium: folium)
            card.simulateCardInserted()
            card.importNew()
            await card.settle()
        }
        await library.reload()
        return library
    }

    private func shown(_ library: LibraryModel) async -> [Int64] {
        await library.look(at: 0..<library.total)
        return (0..<library.total).compactMap { library.item(at: $0)?.capture }
    }

    @Test func aClickOnRowsOfTheLastPlaceSelectsNothingUnseen() async throws {
        let library = try await library()
        let all = await shown(library)
        let album = try library.folium.createAlbum(name: "Harbour", captures: Array(all.suffix(3)))
        let opening = Task { await library.show(.album(album)) }
        while library.scope != .album(album) { await Task.yield() }
        library.select(1)
        library.toggle(2)
        await library.rate(4)
        await opening.value
        let now = await shown(library)
        #expect(now.count == 3 && !library.selected.isEmpty && library.selected.isSubset(of: Set(now)))
        #expect(try library.folium.libraryDetails(capture: all[1]).rating == 0)
    }

    @Test func aRefreshWhileAPlaceOpensLeavesNoOldRows() async throws {
        let library = try await library()
        let all = await shown(library)
        let album = try library.folium.createAlbum(name: "Harbour", captures: Array(all.suffix(3)))
        let opening = Task {
            await library.show(.album(album))
            library.select(1)
        }
        while library.scope != .album(album) { await Task.yield() }
        await library.refresh()
        await opening.value
        #expect(library.selected.isSubset(of: Set(await shown(library))))
    }

    @Test func eachOfTwoQuickRatingsGetsItsOwnPhoto() async throws {
        let library = try await library()
        await library.show(.section(.unrated))
        let all = await shown(library)
        library.select(5)
        // Two keys, in their order.
        let keys = [Task { await library.rate(3) }, Task { await library.rate(4) }]
        for key in keys { await key.value }
        #expect(try library.folium.libraryDetails(capture: all[5]).rating == 3)
        #expect(try library.folium.libraryDetails(capture: all[6]).rating == 4)
    }

    @Test func aClickDuringSelectAllCounts() async throws {
        let library = try await library()
        let everything = Task { await library.selectAll() }
        await Task.yield()
        library.select(3)
        await everything.value
        #expect(library.selected.count == 1 && library.selectedIndex == 3)
    }

    @Test func aRatingAfterSelectAllWaitsForIt() async throws {
        let library = try await library()
        // Two keys, in their order. `async let` promises none, and on a busy Mac the rating came first.
        let keys = [Task { await library.selectAll() }, Task { await library.rate(2) }]
        for key in keys { await key.value }
        #expect(library.selected.count == library.total && library.tally?.unrated == 0)
    }

    @Test func anotherOrderKeepsWhatIsSelectedFarAway() async throws {
        let library = try await library(withCard: true)
        try #require(library.total > 2 * LibraryModel.pageSize)
        library.select(1)
        library.toggle(3)
        let (photos, lead) = (library.selected, library.selection)
        await library.sort(.oldest)
        #expect(library.selected == photos && library.selection == lead)
        #expect(library.selectedIndex.map { $0 > LibraryModel.pageSize } == true)
        // A search without matches lets go of nothing while somebody is still typing.
        await library.find("no such photo")
        #expect(library.selected.isEmpty)
        await library.find("")
        #expect(library.selected == photos && library.selection == lead)
    }

    @Test func backKeepsThePlaceInASearch() async throws {
        let library = try await library()
        let navigator = Navigator(library: library)
        await library.find("dscf")
        await library.look(at: 40..<60)
        await navigator.show(.section(.videos))
        await navigator.goBack()
        await library.look(at: 40..<60)
        // The window looks for what is in the field after a pause, also if nobody typed it.
        await library.find(library.searchText)
        #expect(library.destination?.index == 40)
    }

    @Test func starsOfOnePhotoLeaveTheOthersSelected() async throws {
        let library = try await library()
        let all = await shown(library)
        library.select(0)
        await library.extend(to: 2)
        await library.rate(5, only: 1)
        #expect(library.selected == Set(all.prefix(3)))
        #expect(try library.folium.libraryDetails(capture: all[1]).rating == 5)
        #expect(try library.folium.libraryDetails(capture: all[0]).rating == 0)
        // The same star again takes it off, as it does for a selected photo.
        await library.rate(5, only: 1)
        #expect(try library.folium.libraryDetails(capture: all[1]).rating == 0)
        await library.rate(3, only: 7)
        #expect(library.selected == [all[7]])
    }

    @Test func aMarkThatFailsIsSaidLikeAnyTrouble() async throws {
        let library = try await library()
        library.select(capture: 987_654)
        await library.addKeywords(["harbour"])
        #expect(library.notice?.isTrouble == true && library.message != nil)
        library.select(1)
        #expect(library.message != nil)
        await library.toggleFlag()
        #expect(library.message == nil && library.notice?.isTrouble == false)
    }

    @Test func aNewCameraCanBeChosenAtOnce() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        let albums = AlbumsModel(folium: folium)
        await albums.refresh()
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        await LibraryModel(folium: folium, shrink: { $0 }).scanArchive()
        await albums.refresh()
        #expect(!albums.choices.cameras.isEmpty)
    }

    @Test func nothingIsCalledCompleteWhileACardWaits() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: nil)
        let card = ImportModel(folium: folium)
        card.simulateCardInserted()
        card.importNew()
        await card.settle()
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.show(.section(.notArchived))
        // Its photos can be seen at once (ADR 018, part 3). Until they are read, only words can say it.
        #expect(library.total == 137)
        let words = try #require(library.archive?.nothingListed)
        #expect(words.title == "Files are still waiting" && words.detail.contains("271 files"))
    }
}
