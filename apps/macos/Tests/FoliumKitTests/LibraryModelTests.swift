import Foundation
import FoliumKit
import Testing

@MainActor
struct LibraryModelTests {
    /// A scanned sample library. The drive is disconnected again unless asked.
    func library(connected: Bool = false, shrink: @escaping @Sendable (Data) -> Data? = { $0 }) async throws
        -> LibraryModel
    {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: shrink)
        await model.scanArchive()
        if !connected { folium.simulateArchive(volume: nil) }
        await model.reload()
        return model
    }

    func names(_ model: LibraryModel) async -> [String] {
        await model.look(at: 0..<model.total)
        return (0..<model.total).compactMap { model.item(at: $0)?.name }
    }

    @Test func everythingIsFoundWithTheDriveDisconnected() async throws {
        let model = try await library()
        #expect(model.archive?.connected == false)
        #expect(model.archive.map { $0.files == $0.verified } == true)
        let all = await names(model)
        #expect(all.count == model.total && model.total > 100)
        #expect(model.item(at: 0)?.captured?.hasPrefix("2026-12-20") == true)
        #expect(model.marks.first?.period == "2026-12-20")
        #expect(model.marks.last?.period == "")
        #expect(all.suffix(2).allSatisfy { $0.hasPrefix("Harbour") })
        // Every visible photo has its picture, made while the drive was here.
        let stills = (0..<model.total).compactMap { model.item(at: $0) }.filter { !$0.hasVideo }
        #expect(stills.allSatisfy { model.thumbnails[$0.capture] != nil })
    }

    @Test func everyMarkLeadsToItsFirstPhoto() async throws {
        let model = try await library()
        #expect(model.marks.reduce(0) { $0 + $1.captures } == model.total)
        for mark in model.marks {
            await model.look(at: mark.index..<mark.index + 1)
            #expect(model.currentMark == mark)
            let item = try #require(model.item(at: mark.index))
            #expect(item.captured?.hasPrefix(mark.period) ?? mark.period.isEmpty)
        }
    }

    @Test func searchAndSectionsNarrowTheGrid() async throws {
        let model = try await library()
        let everything = model.total
        await model.find("harbour")
        #expect(await names(model) == ["Harbour 1988.jpg", "Harbour 1987.jpg"])
        await model.find("no such name")
        #expect(model.total == 0 && model.marks.isEmpty)
        await model.find("")
        #expect(model.total == everything)
        await model.show(.videos)
        #expect(await names(model).allSatisfy { $0.hasSuffix(".MOV") })
        #expect(model.total > 0)
        await model.show(.notArchived)
        #expect(model.total == 0)
    }

    @Test func pairsAreSuggestedAndTheGridFollowsTheAnswer() async throws {
        let model = try await library()
        let (before, waiting) = (model.total, model.waitingPairs)
        #expect(waiting > 20)
        await model.look(at: 0..<model.total)
        let index = try #require((0..<model.total).first { model.item(at: $0)?.hasRaw == true })
        model.select(index)
        let pair = try #require(model.details?.pairs.first)
        #expect(pair.together == nil)
        await model.answer(pair, together: true)
        #expect(model.total == before - 1 && model.waitingPairs == waiting - 1)
        #expect(model.details?.files.count == 2, "the selection stays and shows both files")
        #expect(model.selectedIndex.flatMap { model.item(at: $0)?.badge } == "RAW + JPG")
        await model.answer(pair, together: false)
        #expect(model.total == before && model.waitingPairs == waiting - 1)
        await model.confirmPairs()
        #expect(model.waitingPairs == 0 && model.total == before - waiting + 1)
    }

    @Test func aVanishedFileIsReportedAndStaysInTheLibrary() async throws {
        let model = try await library(connected: true)
        await model.look(at: 0..<1)
        model.select(0)
        let file = try #require(model.details?.files.first)
        #expect(file.archived)
        model.folium.simulateFileVanished(path: try #require(file.places.first).path)
        await model.scanArchive()
        #expect(model.archive?.gaps == ["1 known copy not found."])
        #expect(model.details?.files.first?.archiveStatus == "Not on the archive")
        await model.show(.notArchived)
        #expect(await names(model) == [file.name])
    }

    @Test func theWrongDriveOrNoDriveChangesNothing() async throws {
        let model = try await library()
        let before = model.archive
        await model.scanArchive()
        #expect(model.message == ScanOutcome.noArchive.explanation)
        model.folium.simulateArchive(volume: "other")
        await model.scanArchive()
        #expect(model.message == ScanOutcome.wrongDrive.explanation)
        #expect(model.archive?.verified == before?.verified)
        #expect(model.archive?.gaps == ["The last scan did not finish."])
    }

    @Test func aPictureThatCannotBeMadeIsNotTriedForever() async throws {
        let model = try await library(connected: true, shrink: { _ in nil })
        await model.look(at: 0..<model.total)
        #expect(model.thumbnails.isEmpty)
        await model.makeThumbnails()
        #expect(try model.folium.nextThumbnail(visible: []) == nil)
    }

    @Test func arrowKeysMoveAndStopAtTheEnds() async throws {
        let model = try await library()
        #expect(await model.moveSelection(by: 1) == 0)
        #expect(await model.moveSelection(by: -5) == 0)
        #expect(await model.moveSelection(by: 1_000_000) == model.total - 1)
        #expect(model.details?.files.first?.name.hasPrefix("Harbour") == true)
    }

    @Test func importedPhotosAppearWithoutAskingAgain() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.refresh()
        #expect(model.total == 0)
        let importer = ImportModel(folium: folium)
        importer.simulateCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settle()
        await model.refresh()
        #expect(model.total == 271 && model.waitingPairs == 134)
    }

    @Test func wordsForSettingsAndDates() {
        let english = Locale(identifier: "en_US")
        func mark(_ period: String) -> DateMark {
            DateMark(period: period, index: 0, captures: 7, videos: 1)
        }
        #expect(mark("2025-10-08").title(locale: english) == "Oct 8, 2025")
        #expect(mark("2025-10").title(locale: english) == "October 2025")
        #expect(mark("2025").title(locale: english) == "2025")
        #expect(mark("").title(locale: english) == "No date")
        #expect(mark("").contents == "6 photos · 1 video")
        var file = LibraryFile(
            name: "a", kind: .raw, size: 1, archived: false, places: [], camera: nil, lens: nil,
            width: nil, height: nil, exposure: 1 / 250, aperture: 2.8, iso: 400, focalLength: 23)
        #expect(file.settings == "23 mm · ƒ/2.8 · 1/250 s · ISO 400")
        (file.exposure, file.aperture, file.iso, file.focalLength) = (1.2, nil, nil, nil)
        #expect(file.settings == "1.2 s")
        file.exposure = nil
        #expect(file.settings == nil)
    }
}
