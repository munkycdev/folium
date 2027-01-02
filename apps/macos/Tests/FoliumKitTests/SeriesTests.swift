import Foundation
import FoliumKit
import Testing

/// Photos in a row that look alike (ADR 042).
@MainActor
struct SeriesTests {
    /// The sample library and a series of six, whose first is DSCF5401. The end of a picture stands for what it looks like.
    private func library() async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        let model = LibraryModel(folium: folium, shrink: { Data($0.suffix(81)) }, poster: { _, _ in Data(count: 81) }, open: { picture in
            OpenedPixels(pixels: Data(picture.flatMap { [$0, $0, $0, 255] }), width: 9)
        })
        folium.simulateArchive(volume: "field")
        folium.simulateSampleLibrary()
        folium.simulateSeries()
        await model.scanAndRead()
        await model.makeThumbnails()
        await model.measureColours()
        await model.reload()
        return model
    }

    private func names(_ library: LibraryModel) -> [String] {
        (0..<7).compactMap { library.item(at: $0) }.filter { library.selected.contains($0.capture) }.map(\.stem)
    }

    @Test func everyPhotoSaysWhereItIsInItsSeries() async throws {
        let library = try await library()
        #expect((0..<9).map { library.item(at: $0)?.seriesPlace } == [nil, "6 of 6", "5 of 6", "4 of 6", "3 of 6", "2 of 6", "1 of 6", nil, nil])
        #expect((1...6).contains { library.item(at: $0)?.badge == "RAW + JPG" })
    }

    @Test func aSeriesIsSelectedAndCompared() async throws {
        let library = try await library()
        let navigator = Navigator(library: library)
        library.select(3)
        // Two keys, one right after the other.
        let keys = [Task { await library.selectSeries() }, Task { await navigator.toggleCompare() }]
        for key in keys { await key.value }
        #expect(names(library).count == 6 && library.selectedIndex == 3, "the selected photo stays it")
        #expect(navigator.overlay == .compare && navigator.comparison?.photos.count == 6)
    }

    @Test func compareBeginsWithTheSelectedPhotoAndSelectsNoOther() async throws {
        let library = try await library()
        let navigator = Navigator(library: library)
        for (place, next) in [(3, 4), (6, 5)] {
            library.select(place)
            await navigator.compareSeries()
            #expect(navigator.comparison?.kept == library.item(at: place)?.capture)
            #expect(navigator.comparison?.challenger == library.item(at: next)?.capture)
            #expect(library.selected.count == 1 && navigator.comparison?.photos.count == 6)
            navigator.close()
        }
    }

    @Test func aFilterLeavesItsPlaceAndSelectsOnlyWhatIsThere() async throws {
        let library = try await library()
        await library.narrow { $0.search = "DSCF5402" }
        #expect(library.total == 1 && library.item(at: 0)?.seriesPlace?.hasSuffix(" of 6") == true)
        library.select(0)
        await library.selectSeries()
        #expect(library.notice?.text == "Widen your filters to see more of this series.")
    }

    @Test func aPhotoAloneStaysAlone() async throws {
        let library = try await library()
        let navigator = Navigator(library: library)
        library.select(0)
        await navigator.compareSeries()
        #expect(library.selected.count == 1 && navigator.overlay == nil)
        #expect(library.notice?.text == "This photo is in no series.")
    }
}
