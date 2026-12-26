import Foundation
import FoliumBindings
@testable import FoliumKit
import Testing

/// Choosing from a card by looking at its photos (ADR 018, part 3).
@MainActor
struct PickerTests {
    func open(insert: (ImportModel) -> Void = { $0.simulateMixedCardInserted() }) async throws -> (ImportModel, PickerModel) {
        let model = ImportModel(folium: try Folium.synthetic(catalogPath: nil), poster: { _, content in
            content.read(at: 0, count: 8)
        })
        model.folium.simulateArchive(volume: "field")
        insert(model)
        await model.settle()
        model.chooseItems()
        return (model, try #require(model.picker))
    }

    @Test func photosStandUnderTheirDayWithTheirFiles() async throws {
        let (model, picker) = try await open()
        #expect(picker.count == 14 && picker.isReading && picker.contents == "14 photos and videos")
        await picker.settle()
        #expect(!picker.isReading)
        #expect(picker.tiles.map(\.title) == ["DSCF8012", "DSCF8011", "DSCF8010", "DSCF8009", "DSCF8008", "DSCF8021",
                                              "DSCF8007", "DSCF8006", "DSCF8005", "DSCF8004", "DSCF8003", "DSCF8002", "DSCF8001",
                                              "DSCF8020"])
        #expect(picker.days.map(\.places) == [0..<6, 6..<13, 13..<14])
        #expect(picker.days.map { picker.title(of: $0, locale: Locale(identifier: "en_US")) }
            == ["Dec 25, 2026", "Dec 24, 2026", "No date"])
        #expect(picker.tiles[0].formats == "RAW + JPG" && picker.tiles[2].formats == "MOV" && picker.tiles[8].formats == "RAW")
        #expect(picker.others.map(\.name) == ["DCIM/100_FUJI/DSCF8003.XMP", "DCIM/100_FUJI/SPOT.GPX"])
        // Looking is no import, and nothing is kept.
        #expect(model.folium.simulatedTrace() == "[]" && model.lastImport == nil)
        #expect(try model.folium.libraryFileCount(filter: LibraryFilter()) == 0)
    }

    @Test func onlyThePicturesOnTheScreenAreRead() async throws {
        let (model, picker) = try await open()
        await picker.settle()
        let forDates = model.folium.simulatedLookedAt().count
        picker.appear(picker.tiles[1].id)
        picker.appear(picker.tiles[2].id)
        #expect(picker.picturesMissing == 2)
        await picker.settle()
        #expect(picker.picturesMissing == 0 && Set(picker.pictures.keys) == [picker.tiles[1].id, picker.tiles[2].id])
        #expect(model.folium.simulatedLookedAt().count == forDates + 2)
        // The picture inside the RAW, and the beginning of the video.
        #expect(picker.pictures[picker.tiles[1].id]?.starts(with: [0xFF, 0xD8]) == true)
        #expect(picker.pictures[picker.tiles[2].id]?.count == 8)
        let raw = picker.tiles[1].id
        model.cancelPicker()
        #expect(throws: FoliumError.self) { try model.folium.pickerDate(mount: picker.mount, name: raw) }
    }

    @Test func aChoiceTakesAllFilesOfAPhoto() async throws {
        let (model, picker) = try await open()
        await picker.settle()
        #expect(picker.importTitle == "Import selected")
        picker.toggle(0)
        #expect(picker.importTitle == "Import 1 photo (2 files)" && picker.isChosen(0) && !picker.isChosen(1))
        picker.toggle(0)
        #expect(picker.selection.isEmpty)
        picker.toggle(2)
        #expect(picker.importTitle == "Import 1 video (1 file)")
        picker.extend(to: 5)
        #expect(picker.importTitle == "Import 4 photos and videos (6 files)")
        picker.toggle(picker.days[1])
        #expect(picker.isChosen(picker.days[1]) && !picker.isChosen(picker.days[0]))
        picker.toggleAll()
        #expect(picker.importTitle == "Import 14 photos and videos (24 files)")
        picker.toggleAll()
        picker.toggle(10)
        #expect(picker.missingCompanions == ["DCIM/100_FUJI/DSCF8003.XMP"])
        picker.addCompanions()
        #expect(picker.missingCompanions.isEmpty && picker.importTitle == "Import 1 photo (3 files)")
        model.importSelected()
        await model.settle()
        #expect(model.picker == nil && model.phase == .finished && model.lastImport?.files == 3)
        #expect(model.folium.simulatedFilesOn(volume: "field") == 3)
    }

    @Test func theKeysReachEverything() async throws {
        let (_, picker) = try await open()
        await picker.settle()
        picker.move(.up, columns: 5)
        #expect(picker.lead == 0)
        var places: [Int?] = []
        for step in [.right, .right, .right, .down, .down, .down, .down, .down, .down, .up] as [PickerModel.Step] {
            picker.move(step, columns: 5)
            places.append(picker.lead)
        }
        #expect(places == [1, 2, 3, 5, 6, 11, 13, 14, 15, 14])
        picker.toggleLead()
        #expect(picker.selection == ["DCIM/100_FUJI/DSCF8003.XMP"] && picker.importTitle == "Import 1 file")
        picker.move(.first, columns: 5)
        picker.move(.left, columns: 5)
        #expect(picker.lead == 0)
    }

    @Test func aCardThatLeavesClosesItsPicker() async throws {
        let (model, picker) = try await open()
        await picker.settle()
        try model.folium.simulateCardRemoved(mount: picker.mount)
        model.refresh()
        #expect(model.picker == nil && model.phase == .noCard)
    }

    /// The list of this card already has the dates, so its files are not read for them.
    @Test func whatTheListSaysIsNotReadAgain() async throws {
        let (model, picker) = try await open { $0.simulateCardInserted() }
        #expect(!picker.isReading && picker.tiles.count == 137 && picker.days.count == 1)
        #expect(model.folium.simulatedLookedAt().isEmpty)
        picker.appear(picker.tiles[0].id)
        await picker.settle()
        #expect(picker.picturesMissing == 0 && picker.tiles[0].id == "DSCF0134.RAF")
        picker.toggle(0)
        model.importSelected()
        await model.settle()
        #expect(model.lastImport?.files == 2)
    }

    /// Found by a review: a photo that came to the place of another one stayed without a picture.
    @Test func daysFillWhileTheyAreLookedAt() async throws {
        let (model, picker) = try await open {
            $0.folium.simulateSlowCard(milliseconds: 60)
            $0.simulateMixedCardInserted()
        }
        while picker.tiles.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let first = "DCIM/100_FUJI/DSCF8021.JPG"
        let before = try #require(picker.tiles.firstIndex { $0.id == first })
        #expect(picker.isReading && before < 5)
        // It is at its new place before it leaves the old one.
        picker.appear(first)
        picker.appear(first)
        picker.disappear(first)
        await picker.settle()
        #expect(picker.tiles[5].id == first && !picker.isWaiting(5) && picker.isWaiting(0))
        picker.disappear(first)
        picker.appear(picker.tiles[0].id)
        await picker.settle()
        #expect(!picker.isWaiting(0) && picker.pictures.count == 2)
        model.cancelPicker()
    }
}
