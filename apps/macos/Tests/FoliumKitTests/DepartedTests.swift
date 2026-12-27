import Foundation
import FoliumKit
import Testing

/// Photos that were deleted at their source and are nowhere else (ADR 022), without a window.
@MainActor
struct DepartedTests {
    private func library() async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.scanAndRead()
        return model
    }

    private func files(_ name: String, in model: LibraryModel) async throws -> [LibraryFile] {
        await model.find(name)
        await model.look(at: 0..<model.total)
        try #require(model.total == 1)
        model.select(0)
        return try #require(model.details).files
    }

    @Test func theyHaveAViewOfTheirOwnAndNoOther() async throws {
        let model = try await library()
        #expect(model.archive?.gone == nil)
        let before = model.total
        try model.folium.simulateDeletedAtSource()
        await model.reload()
        // The new version of Market, and Lake.
        let tally = try #require(model.tally)
        #expect(model.total == before + 2 && Int(tally.photos) == model.total)
        await model.find("Bridge")
        #expect(model.total == 0 && model.matchesGone == 1, "and it says where it is")
        let gone = try #require(model.archive?.gone)
        #expect(gone.count == "3 photos")
        #expect(gone.detail == "1 has no file left. 1 still has another file. 1 has a newer version. 1 more file was deleted or moved before Folium could read it")
        #expect(model.archive?.known.contains("files that are left verified on the archive") == true)
        #expect(model.archive?.trouble == 0 && model.archive.map { $0.files == $0.verified } == true)

        await model.show(LibraryView(.section(.departed)))
        #expect(model.total == 3 && !model.view.canBeRule)
        await model.look(at: 0..<3)
        #expect((0..<3).compactMap { model.item(at: $0)?.fate }.sorted() == ["Gone", "Partly gone", "Replaced"])
        let bridge = try await files("Bridge", in: model)[0]
        #expect(bridge.places.contains { $0.state == .deleted } && bridge.departed != nil)
        #expect(bridge.places.allSatisfy { !$0.onArchive }, "there is no copy to look for")
        #expect(bridge.warning?.hasPrefix("It was deleted at its source before it was archived. Folium noticed on ") == true)
        let market = try await files("Market", in: model)[0]
        #expect(market.places.contains { $0.state == .replaced } && market.warning?.hasPrefix("Its source has a newer version.") == true)
        #expect(model.details?.deleted == nil)

        await model.show(.all)
        let lake = try await files("Lake.JPG", in: model).sorted { $0.name > $1.name }
        #expect(lake.map(\.archived) == [false, true] && lake[0].places.contains { $0.state == .deleted })
        #expect(model.item(at: 0)?.archived == true, "what is gone is no gap")
        #expect(model.item(at: 0)?.copies == "Verified" && model.details?.deleted == "Lake.RAF was deleted at its source.")
        #expect(model.item(at: 0)?.badge == "JPG", "a RAW that is gone is not offered")
    }

    @Test func aGoodCopySpeaksForTheFileAndNotAnAttemptBesideIt() {
        func place(_ state: PlaceState) -> FilePlace {
            FilePlace(storage: "Field SSD", onArchive: true, lasting: true, path: "a.JPG", state: state, at: nil)
        }
        #expect([place(.unusable), place(.aside), place(.verified)].telling.map(\.state) == [.verified])
        #expect([place(.unusable), place(.missing)].telling.map(\.state) == [.unusable, .missing])
        #expect([place(.verified), place(.missing)].telling.map(\.state) == [.verified, .missing])
    }

    @Test func oneThatIsAtASourceAgainIsBack() async throws {
        let model = try await library()
        try model.folium.simulateDeletedAtSource()
        await model.show(LibraryView(.section(.departed)))
        #expect(model.total == 3)
        model.folium.simulateBackAtSource(all: false)
        let sources = SourcesModel(folium: model.folium)
        await sources.check()
        await model.reload()
        #expect(model.total == 2)
        await model.show(.all)
        await model.find("Bridge")
        await model.look(at: 0..<model.total)
        #expect(model.item(at: 0)?.rating == 4 && model.item(at: 0)?.archived == true)
    }

    @Test func theViewIsEmptyWhenAllAreBack() async throws {
        let model = try await library()
        try model.folium.simulateDeletedAtSource()
        await model.show(LibraryView(.section(.departed)))
        #expect(model.archive?.nothingListed.detail.contains("not deleted at its source") == true)
        model.folium.simulateBackAtSource(all: true)
        let sources = SourcesModel(folium: model.folium)
        await sources.check()
        await model.reload()
        #expect(model.total == 0)
        #expect(model.archive?.departed == 0 && model.archive?.trouble == 0)
        #expect(model.archive?.gone?.count == "1 file", "nobody has read that one")
    }
}
