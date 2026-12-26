@testable import FoliumKit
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
        #expect(pair.challenger == all[7] && pair.side == .kept && pair.isDecided, "the last one has lost too")
        #expect(library.notice?.text == "That was the last photo to compare. The winner is on the left.")
        pair.step(-1)
        pair.step(-1)
        #expect(pair.challenger == all[2], "it goes past the kept one")
        pair.step(1)
        pair.step(1)
        pair.keepChallenger()
        #expect((pair.kept, pair.challenger, pair.side) == (all[7], all[4], .kept), "the winner gets the marks")
        pair.pick()
        #expect((pair.kept, pair.challenger, pair.side) == (all[7], all[4], .kept), "Return once too often")
        #expect(library.tally?.flagged == 0 && library.tally?.rejected == 0 && library.selected.count == 4)
    }

    @Test func aPhotoThatLostDoesNotComeAgainByItself() async throws {
        let (_, _, all, pair) = try await compared([5])
        pair.step(-1)
        #expect((pair.kept, pair.challenger) == (all[5], all[4]))
        pair.pick()
        #expect((pair.kept, pair.challenger) == (all[4], all[6]), "5 has just lost")
        pair.step(-1)
        #expect(pair.challenger == all[5], "but it can be brought back")
        pair.pick()
        #expect((pair.kept, pair.challenger) == (all[5], all[6]))
    }

    @Test func thePhotoAfterTheLastOneIsTheOneBeforeIt() async throws {
        let library = try await CatalogTests().library()
        let (_, _, all, pair) = try await compared([library.total - 1])
        #expect((pair.kept, pair.challenger) == (all[all.count - 1], all[all.count - 2]))
    }

    /// Command-Z takes back what was done last, a pick or a mark.
    @Test func picksAreTakenBackLikeMarks() async throws {
        let (library, navigator, all, pair) = try await compared([2, 4, 5])
        let last = LastChange(library: library, albums: AlbumsModel(folium: library.folium, changes: library.changes))
        pair.pick()
        await pair.toggleFlag(.kept).value
        pair.pick()
        #expect((pair.kept, pair.challenger) == (all[5], all[4]) && pair.isDecided)
        await last.takeBack(in: pair)
        #expect((pair.kept, pair.challenger, pair.side) == (all[4], all[5], .challenger) && !pair.isDecided)
        #expect(library.tally?.flagged == 1)
        await last.takeBack(in: pair)
        #expect(library.tally?.flagged == 0 && pair.kept == all[4])
        await last.takeBack(in: pair)
        #expect((pair.kept, pair.challenger) == (all[2], all[4]) && !pair.hasWinner)
        await last.takeBack(in: pair)
        #expect(library.notice?.text == "There is nothing to take back." && navigator.comparison === pair)
    }

    @Test func whoeverPicksAWinnerGoesOnWithIt() async throws {
        let (library, navigator, all, pair) = try await compared([2, 4, 5])
        navigator.close()
        await library.inTurn {}
        #expect(library.selected.count == 3, "nothing was picked")
        await navigator.toggleCompare()
        navigator.comparison?.pick()
        navigator.close()
<<<<<<< HEAD
        await library.toggleRejection()
=======
        await Task { await library.toggleRejection() }.value
>>>>>>> claude/sorting-tools
        #expect(library.selected == [all[4]] && library.tally?.rejected == 1, "the others are not meant any more")
        #expect(pair.photos.count == 3)
    }

<<<<<<< HEAD
=======
    /// ADR 017: whoever goes on after Compare never marks a photo that has lost.
    @Test func aWinnerThatHasLeftTheViewLeavesNothingSelected() async throws {
        for others in [[], [4, 5]] {
            let library = try await CatalogTests().library()
            let navigator = Navigator(library: library)
            await library.show(.unrated)
            library.select(3)
            for index in others { library.toggle(index) }
            await navigator.toggleCompare()
            let pair = try #require(navigator.comparison)
            pair.pick()
            let winner = pair.kept
            pair.rate(5, .kept)
            navigator.close()
            await Task { await library.toggleRejection() }.value
            #expect(library.selected.isEmpty && library.tally?.rejected == 0)
            #expect(try library.folium.libraryDetails(capture: winner).rating == 5)
        }
    }

    @Test func aStepBackDoesNotHideTheWinner() async throws {
        let (library, navigator, all, pair) = try await compared([2, 4, 5])
        let last = LastChange(library: library, albums: AlbumsModel(folium: library.folium, changes: library.changes))
        await pair.toggleFlag().value
        pair.pick()
        await pair.toggleFlag().value
        let back = Task { await last.takeBack(in: pair) }
        await Task.yield()
        navigator.close()
        await back.value
        await Task { await library.inTurn {} }.value
        #expect(library.selected == [all[4]] && library.tally?.flagged == 1)
    }

    @Test func aMarkOnItsWayComesBeforeThePick() async throws {
        let (library, _, all, pair) = try await compared([2, 4, 5])
        let last = LastChange(library: library, albums: AlbumsModel(folium: library.folium, changes: library.changes))
        let mark = pair.toggleFlag()
        pair.pick()
        await mark.value
        await Task { await last.takeBack(in: pair) }.value
        #expect(library.tally?.flagged == 1 && pair.kept == all[2], "the pick was the last thing")
        #expect(library.notice?.change == nil, "no message offers to take back the flag")
    }

    @Test func theLastOneCanStillWinAfterAStepBack() async throws {
        let (_, _, all, pair) = try await compared([2, 4])
        pair.step(1)
        pair.pick()
        #expect(pair.kept == all[2])
        pair.step(-1)
        pair.pick()
        #expect(pair.kept == all[4])
    }

>>>>>>> claude/sorting-tools
    @Test func aMarkGoesToThePhotoThatWasShown() async throws {
        let (library, _, all, pair) = try await compared([3])
        let mark = pair.toggleRejection()
        pair.step(1)
        await mark.value
        #expect(try library.folium.libraryDetails(capture: all[4]).rejected)
        #expect(try !library.folium.libraryDetails(capture: all[5]).rejected)
    }

    @Test func marksGoToTheSideThatIsMeant() async throws {
        let (library, navigator, all, pair) = try await compared([3])
        library.goesOn = true
        #expect((pair.kept, pair.challenger) == (all[3], all[4]) && pair.photos == all)
        func marks(_ photo: Int64) throws -> [String] {
            let details = try library.folium.libraryDetails(capture: photo)
            return ["\(details.rating)"] + (details.flagged ? ["flagged"] : []) + (details.rejected ? ["rejected"] : [])
        }
        await pair.toggleRejection().value
        pair.side = .kept
        await pair.toggleFlag().value
        await pair.rate(4).value
        await pair.rate(2, .challenger).value
        #expect(try marks(all[3]) == ["4", "flagged"] && marks(all[4]) == ["2", "rejected"])
        #expect(library.selection == all[3] && navigator.overlay == .compare, "the grid behind stays")
        await pair.rate(4).value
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
        await pair.rate(3, .kept).value
        #expect(library.total == total - 1 && pair.kept == kept && pair.place(.kept) == "1 of \(total)")
    }
}
