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
        _ = try folium.scanArchive()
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
}
