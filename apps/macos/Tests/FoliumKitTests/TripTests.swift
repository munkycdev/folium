import Foundation
import FoliumKit
import Testing

/// A card is read while the drive is away (ADR 018, part 3).
@MainActor
struct TripTests {
    private func models(archive: String? = nil) throws -> (ImportModel, LibraryModel) {
        let importer = ImportModel(folium: try Folium.synthetic(catalogPath: nil))
        importer.folium.simulateArchive(volume: archive)
        let library = LibraryModel(folium: importer.folium, shrink: { $0.isEmpty ? nil : $0 },
                                   poster: { _, content in content.read(at: 0, count: 100) }, enlarge: { $0 })
        return (importer, library)
    }

    private func importTrip(_ importer: ImportModel) async {
        importer.simulateTripCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settle()
    }

    @Test func photosComeWithTheirPicturesAndSayWhichCardToKeep() async throws {
        let (importer, library) = try models()
        importer.simulateTripCardInserted()
        await importer.settle()
        #expect(importer.folium.simulatedTrace() == "[]", "nothing is read before the answer")
        importer.importNew()
        await importer.settle()
        #expect(importer.phase == .waiting(.archive))
        #expect(importer.shown?.shown == 22 && importer.lastImport?.verified == 0)
        #expect(importer.warnings == ["Not archived yet: 12 photos and videos. Keep X-T5 card C.",
                                      "Leave the card in. 12 pictures are still being made."])
        await library.reload()
        await library.makeThumbnails()
        await library.makePreviews()
        importer.refresh()
        #expect(importer.warnings.count == 1 && importer.picturesLeft == 0)
        #expect(library.total == 12)
        await library.look(at: 0..<12)
        for photo in library.visibleCaptures {
            #expect(try library.folium.thumbnail(capture: photo) != nil)
        }
        let photo = try #require(library.item(at: 0))
        #expect(await library.largePicture(photo.capture)?.isSmall == false)
        guard case .picture(_, let name) = await library.actualSize(photo.capture) else { return #expect(Bool(false)) }
        #expect(name.file == "DSCF8012.JPG")
        let file = try #require(try library.folium.libraryDetails(capture: photo.capture).files.first)
        #expect(file.warning == "Not archived yet. Keep X-T5 card C.")
    }

    @Test func onceTheDriveHasThemNobodyKeepsTheCard() async throws {
        let (importer, library) = try models()
        await importTrip(importer)
        importer.simulateArchive("field")
        await importer.settle()
        #expect(importer.phase == .finished && importer.warnings.isEmpty && importer.shown == nil)
        #expect(importer.lastImport?.verified == 22)
        await library.reload()
        await library.look(at: 0..<1)
        let photo = try #require(library.item(at: 0))
        #expect(try library.folium.libraryDetails(capture: photo.capture).files.allSatisfy { $0.warning == nil })
    }

    @Test func aCardThatLeavesTakesItsPicturesWithIt() async throws {
        let (importer, library) = try models()
        await importTrip(importer)
        let request = try #require(try importer.folium.nextThumbnail(visible: []))
        #expect(!request.image.isEmpty)
        importer.simulateCardRemoved()
        #expect(importer.phase == .needsCard(files: 22) && importer.shown != nil)
        #expect(importer.warnings == ["Not archived yet: 12 photos and videos. Keep X-T5 card C."])
        #expect(try importer.folium.nextThumbnail(visible: []) == nil)
        await library.reload()
        await library.look(at: 0..<1)
        let photo = try #require(library.item(at: 0))
        #expect(try importer.folium.readOriginal(capture: photo.capture) == .notArchived)
        // Not now, and then the rest of the same import.
        importer.simulateTripCardInserted()
        await importer.settle()
        #expect(try importer.folium.nextThumbnail(visible: []) == nil, "it is asked about again first")
        importer.leaveAlone()
        #expect(try importer.folium.nextThumbnail(visible: []) == nil)
        importer.resumeImport()
        await importer.settle()
        #expect(try importer.folium.nextThumbnail(visible: []) != nil)
    }

    @Test func anEmptiedCardIsSaidToBeEmptied() async throws {
        let (importer, library) = try models()
        await importTrip(importer)
        importer.simulateCardRemoved()
        importer.simulateEmptiedCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settle()
        #expect(importer.warnings.prefix(2) == [
            "Not archived yet: 1 photo. Keep X-T5 card C.",
            "12 photos and videos are not archived, and were not on X-T5 card C when it was last read.",
        ])
        await library.reload()
        await library.look(at: 0..<13)
        let photo = try #require(library.item(at: 5))
        #expect(try library.folium.libraryDetails(capture: photo.capture).files.first?.warning
            == "Not archived. It was not on X-T5 card C when that was last read.")
    }

    @Test func aVideoThatTheCardCannotGiveIsPassedOver() async throws {
        let (importer, _) = try models()
        let library = LibraryModel(folium: importer.folium, shrink: { $0 }, poster: { _, content in content.read(at: 0, count: 10) }, enlarge: { $0 })
        await importTrip(importer)
        let movie = Movie(path: "DCIM/100_FUJI/DSCF8010.MOV", size: 1, card: MovieCard(import: importer.lastImport?.id ?? 0, modified: 0))
        #expect(MovieContent(folium: importer.folium, movie: movie).read(at: 0, count: 10) == nil, "another date is another file")
        await library.makeThumbnails()
        #expect(try importer.folium.picturesFromCard(free: 0) == 0)
    }
}
