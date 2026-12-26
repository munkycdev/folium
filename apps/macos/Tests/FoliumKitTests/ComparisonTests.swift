import FoliumKit
import Testing

/// ADR 017: Compare picks the winner of a burst, and nothing is marked by itself.
@MainActor
struct ComparisonTests {
    private func compared(_ chosen: [Int]) async throws -> (LibraryModel, Navigator, [Int64], Comparison) {
        let library = try await CatalogTests().library()
        let navigator = Navigator(library: library)
        let all = await CatalogTests().captures(library)
        library.select(chosen[0])
        for index in chosen.dropFirst() { library.toggle(index) }
        await navigator.toggleCompare()
        return (library, navigator, all, try #require(navigator.comparison))
    }

    @Test func theWinnerStaysAndTheNextOneComes() async throws {
        let (library, _, all, pair) = try await compared([7, 2, 4, 5])
        #expect(pair.photos == [2, 4, 5, 7].map { all[$0] })
        #expect((pair.kept, pair.challenger) == (all[2], all[4]) && pair.place(.challenger) == "2 of 4")
        #expect(!pair.canStep(-1), "the kept one does not challenge itself")
        pair.keepChallenger()
        #expect((pair.kept, pair.challenger) == (all[4], all[5]) && pair.side == .challenger)
        pair.step(1)
        #expect((pair.kept, pair.challenger) == (all[4], all[7]))
        pair.step(1)
        #expect(pair.challenger == all[7] && library.notice?.text == "That was the last photo to compare.")
        pair.step(-1)
        pair.step(-1)
        #expect(pair.challenger == all[2], "it goes past the kept one")
        pair.step(1)
        pair.step(1)
        pair.keepChallenger()
        #expect((pair.kept, pair.challenger, pair.side) == (all[7], all[4], .kept), "the winner gets the marks")
        #expect(library.tally?.flagged == 0 && library.tally?.rejected == 0 && library.selected.count == 4)
    }

    @Test func marksGoToTheSideThatIsMeant() async throws {
        let (library, navigator, all, pair) = try await compared([3])
        library.goesOn = true
        #expect((pair.kept, pair.challenger) == (all[3], all[4]) && pair.photos == all)
        func marks(_ photo: Int64) throws -> [String] {
            let details = try library.folium.libraryDetails(capture: photo)
            return ["\(details.rating)"] + (details.flagged ? ["flagged"] : []) + (details.rejected ? ["rejected"] : [])
        }
        await pair.toggleRejection()
        pair.side = .kept
        await pair.toggleFlag()
        await pair.rate(4)
        await pair.rate(2, .challenger)
        #expect(try marks(all[3]) == ["4", "flagged"] && marks(all[4]) == ["2", "rejected"])
        #expect(library.selection == all[3] && navigator.overlay == .compare, "the grid behind stays")
        await pair.rate(4)
        #expect(try marks(all[3]) == ["0", "flagged"], "the same star again takes it off")
        await library.undoLast()
        #expect(try marks(all[3]) == ["4", "flagged"] && navigator.comparison === pair)
    }

    @Test func aPhotoThatLeavesTheViewStillTakesPart() async throws {
        let library = try await CatalogTests().library()
        let navigator = Navigator(library: library)
        await library.show(.unrated)
        library.select(0)
        await navigator.toggleCompare()
        let pair = try #require(navigator.comparison)
        let (kept, total) = (pair.kept, library.total)
        await pair.rate(3, .kept)
        #expect(library.total == total - 1 && pair.kept == kept && pair.place(.kept) == "1 of \(total)")
    }
}
