import FoliumKit
import Foundation
import Testing

/// What the strip beside the photos says.
@MainActor
struct TimelineStripTests {
    private func years(_ periods: [String], below head: String) -> [String?] {
        let marks = periods.enumerated().map { DateMark(period: $1, index: $0, captures: 1, videos: 0) }
        let timeline = Timeline(marks: marks, total: marks.count, height: 600)
        return marks.indices.map { timeline.newYear(at: $0, below: head) }
    }

    @Test func aNewYearIsNamedOnce() {
        #expect(years(["2026-12-20", "2026-07-19", "2025-12-21", "2023-12-19", ""], below: "2026")
            == [nil, nil, "2025", "2023", nil])
        // Further down, the head has another year than the first date.
        #expect(years(["2026-12", "2026-07", "2025-12"], below: "2025") == ["2026", nil, "2025"])
        #expect(years(["", "2026-12-20"], below: "–") == [nil, "2026"])
        #expect(years(["2026", "2025"], below: "2026") == [nil, nil])
        #expect(years(["2026-12-20T09", "2026-12-20T10"], below: "2026") == [nil, nil])
    }

    @Test func aPreviewWaitsForItsPictures() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        try folium.scanAndRead()
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.reload()
        let mark = try #require(library.marks.first)
        #expect(await library.preview(of: mark).isEmpty, "the photos are known before their pictures")
        async let pictures = library.previewWhenReady(of: mark, every: .milliseconds(5))
        try await Task.sleep(for: .milliseconds(30))
        await library.makeThumbnails()
        #expect(await !pictures.isEmpty)
        let nobody = Task { await library.previewWhenReady(of: DateMark(period: "", index: 9999, captures: 1, videos: 0)) }
        nobody.cancel()
        #expect(await nobody.value.isEmpty)
    }

    private func library() async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        try folium.scanAndRead()
        let library = LibraryModel(folium: folium, shrink: { $0 })
        // So few that the library shows its years.
        library.marksShown = 4
        await library.reload()
        return library
    }

    private func mark(_ period: String, _ library: LibraryModel) throws -> DateMark {
        try #require(library.marks.first { $0.period == period })
    }

    @Test func aPeriodIsOpenedDownToItsHoursAndClosedAgain() async throws {
        let library = try await library()
        let years = library.marks
        #expect(years.map(\.period) == ["2026", "2025", "2024", "2023", ""])
        await library.look(at: 0..<5)
        library.select(0)
        let (year, chosen) = (try mark("2025", library), library.selection)
        await library.open(year)
        #expect(library.marks.map(\.period) == ["2025-12", "2025-10", "2025-09", "2025-08"])
        #expect(library.marks.first?.index == year.index && library.marks.reduce(0) { $0 + $1.captures } == year.captures)
        let month = try mark("2025-10", library)
        await library.open(month)
        #expect(library.marks.map(\.period) == ["2025-10-11", "2025-10-10", "2025-10-09", "2025-10-08"])
        let day = try mark("2025-10-09", library)
        await library.open(day)
        #expect(library.marks.allSatisfy { $0.period.hasPrefix("2025-10-09T") } && library.marks.count > 1)
        #expect(library.marks.first?.index == day.index && library.marks.reduce(0) { $0 + $1.captures } == day.captures)
        #expect(!library.canOpen(library.marks[0]), "nothing is finer than an hour")
        // What changes in the catalog leaves it open.
        await library.reload()
        #expect(library.opened == ["2025", "2025-10", "2025-10-09"] && library.marks.first?.index == day.index)
        for marks in [4, 4, years.count] {
            #expect(library.closePeriod() && library.marks.count == marks)
        }
        #expect(!library.closePeriod() && library.marks == years && library.selection == chosen)
    }

    @Test func scrollingAwayOrAnotherViewShowsTheWholeTimelineAgain() async throws {
        let library = try await library()
        let years = library.marks
        let year = try mark("2025", library)
        await library.look(at: 0..<5)
        await library.open(year)
        // The photos are still on their way.
        await library.look(at: 0..<5)
        #expect(library.opened == ["2025"])
        await library.look(at: year.index..<year.index + 5)
        await library.look(at: 0..<5)
        #expect(library.opened.isEmpty && library.marks == years)
        await library.open(year)
        await library.narrow { $0.filters.period = "2026" }
        #expect(library.opened.isEmpty && !library.marks.isEmpty)
    }

    @Test func photosThatComeInLeaveAPeriodOpen() async throws {
        let library = try await library()
        let year = try mark("2024", library)
        await library.open(year)
        await library.look(at: year.index..<year.index + 3)
        library.folium.simulateSeries()
        library.folium.simulateHomePhotos()
        try library.folium.scanAndRead()
        await library.reload()
        #expect(library.opened == ["2024"] && library.marks.reduce(0) { $0 + $1.captures } == year.captures)
        let moved = try #require(library.marks.first).index
        #expect(moved > year.index + 3)
        // The grid first says where it was, and then goes after its photos.
        await library.look(at: year.index..<year.index + 3)
        await library.look(at: moved..<moved + 3)
        #expect(library.opened == ["2024"])
    }

    @Test func aDayThatIsOpenedDuringAReloadHasItsHours() async throws {
        let library = try await library()
        await library.open(try mark("2025", library))
        await library.open(try mark("2025-10", library))
        let day = try mark("2025-10-09", library)
        async let reading: Void = library.reload()
        async let opening: Void = library.open(day)
        _ = await (reading, opening)
        for _ in 0..<200 where library.marks.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(library.marks.count > 1 && library.marks.allSatisfy { $0.period.hasPrefix("2025-10-09T") })
    }

    @Test func escapeClosesAPeriodBeforeItLeavesTheTimeline() async throws {
        let library = try await library()
        let navigator = Navigator(library: library)
        navigator.steersTimeline = true
        await library.open(try mark("2025", library))
        #expect(navigator.escape() && library.opened.isEmpty && navigator.steersTimeline)
        #expect(navigator.escape() && !navigator.steersTimeline)
    }
}
