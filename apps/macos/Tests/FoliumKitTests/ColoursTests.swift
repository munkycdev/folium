import Foundation
import FoliumKit
import Testing

/// The colours of photos (ADR 041).
@MainActor
struct ColoursTests {
    private nonisolated static let teal = OpenedPixels(pixels: Data([0, 128, 128, 255]), width: 1)
    private nonisolated static let blue = OpenedPixels(pixels: Data([32, 80, 192, 255]), width: 1)

    /// A library whose small pictures are measured as this says.
    private func library(_ open: @escaping @Sendable (Data) -> OpenedPixels?) async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        let model = LibraryModel(folium: folium, shrink: { Data($0.prefix(40)) }, poster: { _, _ in Data("movie".utf8) }, open: open)
        folium.simulateArchive(volume: "field")
        folium.simulateSampleLibrary()
        await model.scanAndRead()
        return model
    }

    @Test func thePageHasTheColoursOfTheLibrary() async throws {
        let library = try await library { $0 == Data("movie".utf8) ? Self.blue : Self.teal }
        let albums = AlbumsModel(folium: library.folium)
        #expect(await albums.facets(of: .colours, in: LibraryView()).isEmpty)
        #expect(await albums.photosWithoutColours() == library.total)
        await library.makeThumbnails()
        let before = library.folium.libraryRevision()
        await library.measureColours()
        #expect(library.folium.libraryRevision() != before, "the window hears of it")
        #expect(await albums.photosWithoutColours() == 0)
        let facets = await albums.facets(of: .colours, in: LibraryView())
        #expect(facets.map(\.title) == ["Teal", "Blue"] && facets.map(\.colour) == [.teal, .blue])
        #expect(facets.allSatisfy { $0.cover != nil } && Int(facets.reduce(0) { $0 + $1.photos }) == library.total)
        await library.narrow { $0.filters.choose(Finding(page: .colours, title: "Blue", rule: PhotoColour.blue.rule), on: .colours) }
        #expect(library.total == Int(facets[1].photos))
        // The other colours can be chosen in its place.
        #expect(await albums.facets(of: .colours, in: library.view).map(\.photos) == facets.map(\.photos))
    }

    @Test func aPictureThatCannotBeOpenedIsAskedForOnce() async throws {
        let library = try await library { _ in nil }
        await library.makeThumbnails()
        await library.measureColours()
        #expect(try library.folium.picturesToMeasure().isEmpty)
        #expect(await AlbumsModel(folium: library.folium).facets(of: .colours, in: LibraryView()).isEmpty)
    }

    @Test func theyAreMeasuredByThemselves() async throws {
        let library = try await library { _ in Self.teal }
        let albums = AlbumsModel(folium: library.folium)
        let following = Task { await library.follow(every: .milliseconds(5), makesPreviews: false) }
        var photos = 0
        for _ in 0..<1000 where photos < library.total || photos == 0 {
            try await Task.sleep(for: .milliseconds(10))
            photos = await albums.facets(of: .colours, in: LibraryView()).first.map { Int($0.photos) } ?? 0
        }
        #expect(photos == library.total)
        following.cancel()
        await following.value
    }

    @Test func aRuleAsFiltersIsTheSameChoice() {
        var view = LibraryView(filtering: PhotoColour.teal.rule, .none)
        #expect(view.filters.finding(on: .colours)?.title == "Teal" && view.filters.finding(on: .home) == nil)
        view.filters.choose(Finding(page: .colours, title: "Blue", rule: PhotoColour.blue.rule), on: .colours)
        #expect(view.filters.finding(on: .colours)?.rule == PhotoColour.blue.rule, "another one takes its place")
    }

    @Test func everyColourHasItsOwnWordsAndPaint() {
        #expect(Set(PhotoColour.all.map(\.title)).count == 7 && Set(PhotoColour.all.map(\.paint)).count == 7)
        #expect(RuleCriterion.colour(colour: .teal).phrase() == "Colour is Teal")
    }
}
