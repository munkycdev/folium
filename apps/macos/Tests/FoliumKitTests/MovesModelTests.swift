import FoliumBindings
import FoliumKit
import Foundation
import Testing

/// ADR 020: moves on the archive drive, as the window asks for them.
@MainActor
struct MovesModelTests {
    private let english = Locale(identifier: "en_US")

    private func untidy() async throws -> (moves: MovesModel, importer: ImportModel) {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateUntidyDrive()
        folium.simulateArchive(volume: "field")
        let importer = ImportModel(folium: folium)
        importer.startWork()
        await importer.settleDrive()
        let moves = MovesModel(importer: importer)
        await moves.refresh()
        return (moves, importer)
    }

    private func names(_ folium: Folium) throws -> [String] { try folium.finishedMoves().map(\.to).sorted() }

    @Test func theListSaysWhatStaysAndWhatMoves() async throws {
        let (moves, _) = try await untidy()
        #expect(moves.identical.map(\.name) == ["DSCF6004.JPG", "DSCF6002.JPG and DSCF6002.RAF", "DSCF6003.JPG and DSCF6003.RAF"])
        let lines = moves.identical[1].lines(locale: english)
        #expect(lines.map(\.stays) == [true, false])
        #expect(lines[0].text.hasPrefix("Stays: Old laptop/Pictures · file date "))
        #expect(lines[1].text.hasPrefix("Moves: 2025/2025-08-17 · file date "))
        #expect(moves.movable.count == 5)
        #expect(moves.staying.map(\.path) == ["Phone backup/DSCF6007.JPG"])
        #expect(moves.staying.map(\.why) == [.companions])
        #expect(moves.only.map(\.path) == ["Duplicates/From before/Pier.jpg"])
        #expect(moves.only.map(\.moved) == [nil])
        #expect(moves.canMove && moves.obstacle == nil && moves.account == nil)
        #expect(moves.folium.movesState().moved == 0)
    }

    @Test func movingAndPuttingBack() async throws {
        let (moves, _) = try await untidy()
        await moves.moveAside()
        #expect(moves.account == "5 files have moved to Duplicates.")
        #expect(moves.identical.isEmpty && moves.inDuplicates == 6 && moves.proven == 5)
        #expect(moves.proof == "For 5 of the 6 files in Duplicates, Folium has read an identical file outside within the last day.")
        #expect(moves.finished.count == 3)
        let photo = try #require(moves.finished.first { $0.moves.count == 2 })
        #expect(photo.way == "2025/2025-08-17 to Duplicates/2025/2025-08-17")
        await moves.putBack(photo)
        #expect(moves.account == "2 files are back.")
        // It was wanted there, so the next move of everything leaves it alone.
        #expect(moves.identical.map(\.keepsAll) == [true])
        #expect(moves.movable.isEmpty)
        await moves.keepAll(moves.identical[0], false)
        #expect(moves.movable.count == 2)
        #expect(moves.lastRequest(aside: true).count == 3)
        await moves.putLastBack(aside: true)
        #expect(moves.account == "3 files are back.")
        #expect(moves.movable.count == 5 && moves.inDuplicates == 1 && moves.finished.isEmpty)
    }

    @Test func capitalsDoNotPartAPhotoInTheList() {
        let moves = [("Undated/U.JPG", "2019/U.JPG"), ("Undated/u.jpg.xmp", "2019/U.JPG.xmp")].enumerated().map { at, way in
            FinishedMove(id: Int64(at), request: 1, isAside: false, from: way.0, to: way.1, stays: nil, at: 0, damaged: false)
        }
        #expect(FinishedPhoto.photos(moves).map(\.moves.count) == [2])
    }

    @Test func nothingMovesWithoutTheDriveOrOnTheWrongFormat() async throws {
        let (moves, importer) = try await untidy()
        importer.simulateArchive(nil)
        await importer.settle()
        await moves.refresh()
        #expect(moves.identical.count == 3 && !moves.canMove)
        #expect(moves.obstacle == "Connect the drive to move files.")
        await moves.moveAside()
        importer.simulateArchive("field")
        moves.folium.simulateDriveWithoutMoves()
        await importer.settleDrive()
        await moves.refresh()
        #expect(moves.obstacle?.hasPrefix("Folium cannot move files safely on this drive") == true)
        #expect(moves.obstacle?.contains("changing the format erases everything on the drive") == true)
        await moves.moveAside()
        #expect(moves.folium.movesState().moved == 0)
        #expect(try names(moves.folium).isEmpty)
    }

    @Test func aDamagedFileIsNamed() async throws {
        let (moves, _) = try await untidy()
        moves.folium.simulateDamagingMove()
        await moves.moveAside()
        #expect(moves.damaged.count == 1)
        let text = try #require(moves.damage(aside: true).first?.text)
        #expect(text.contains("It came from 2025/2025-08-17.") && text.contains("Check it before you move anything else."))
        #expect(text.contains("The identical file that stayed is Old laptop/Pictures/DSCF6002.JPG."))
        #expect(text.contains("Other files of the same photo are still in 2025/2025-08-17."))
        #expect(moves.damage(aside: false).isEmpty)
        #expect(moves.wayBack.contains("Every other move can be put back, as long as"))
        #expect(moves.state?.damaged != nil)
        #expect(moves.state?.waiting == 0 && moves.state?.moved == 0, "it stops at once")
    }

    @Test func undatedPhotosShowWhatIsKnown() async throws {
        let (moves, _) = try await untidy()
        #expect(moves.undated.map(\.name) == ["IMG_20190704_153012.jpg", "IMG-20190705-WA0001.jpg", "Lake.jpg"])
        #expect(moves.undated.map(\.day) == ["2019-07-04", "2019-07-05", nil])
        #expect(moves.undated.map(\.origin) == [.name, .sent, nil])
        await moves.refuse(moves.undated[0], true)
        #expect(moves.undated[0].leftOut && moves.undated[0].viewNote == nil, "the Catalog has no date for it")
        #expect(moves.datable.map(\.name) == ["IMG-20190705-WA0001.jpg"])
        await moves.refuse(moves.undated[0], false)
        await moves.moveDated()
        #expect(moves.account == "2 files have moved to the folders of their date.")
        #expect(try names(moves.folium) == ["2019/2019-07-04/IMG_20190704_153012.jpg", "2019/2019-07-05/IMG-20190705-WA0001.jpg"])
        #expect(moves.undated.map(\.name) == ["Lake.jpg"])
        await moves.putBack(moves.finished[0])
        #expect(moves.undated.count == 2 && moves.datable.isEmpty)
        #expect(moves.undated.map(\.viewNote).filter { $0 != nil }.count == 1, "the Catalog shows its date")
        // It is wanted there until somebody says otherwise.
        #expect(moves.undated[0].leftOut && moves.undated[0].day != nil)
        await moves.refuse(moves.undated[0], false)
        #expect(moves.datable.count == 1)
        await moves.putLastBack(aside: false)
        #expect(moves.datable.count == 2)
    }

    @Test func aTypedDateMovesAtOnceAndShowsNoTime() async throws {
        let (moves, _) = try await untidy()
        let lake = moves.undated[2].capture
        #expect(await moves.dates(of: [lake, moves.identical[0].capture]).missing == [lake])
        #expect(await moves.effect(of: [lake]).map(moves.consequence)?.hasPrefix("1 file will move from Undated") == true)
        let date = try #require(TypedDate(day: "2019-07-05"))
        #expect(await moves.addDate(date, to: [lake]) == nil)
        #expect(try names(moves.folium) == ["2019/2019-07-05/Lake.jpg"])
        #expect(try moves.folium.libraryDetails(capture: lake).captured == "2019-07-05")
        var filter = LibraryFilter()
        filter.name = "Lake.jpg"
        #expect(try moves.folium.libraryPageInOrder(filter: filter, order: .newest, skip: 0, limit: 1).map(\.captured) == ["2019-07-05"])
        let future = try #require(TypedDate(day: "2099-01-01"))
        #expect(await moves.addDate(future, to: [lake])?.contains("in the future") == true)
        // It can be corrected.
        let timed = try #require(TypedDate(day: "2019-07-06", time: "15:30"))
        #expect(await moves.addDate(timed, to: [lake]) == nil)
        #expect(try moves.folium.libraryDetails(capture: lake).captured == "2019-07-06T15:30:00")
        #expect(moves.account == nil, "its file is not in Undated any more, so nothing moved")
        #expect(await moves.effect(of: [lake]).map(moves.consequence) == "The files stay where they are.")
        // And taken back.
        #expect(await moves.dates(of: [lake]).given == [lake])
        await moves.removeDate(of: [lake])
        #expect(await moves.dates(of: [lake]).missing == [lake])
        #expect(try names(moves.folium) == ["2019/2019-07-05/Lake.jpg"])
    }

    @Test func aDateTypedWithoutTheDriveWaitsForIt() async throws {
        let (moves, importer) = try await untidy()
        let lake = moves.undated[2].capture
        importer.simulateArchive(nil)
        await importer.settle()
        #expect(await moves.addDate(TypedDate(day: "2019-07-05")!, to: [lake]) == nil)
        #expect(moves.undated.first { $0.capture == lake }?.explanation == "You typed it. The files move as soon as Folium can move them.")
        #expect(try names(moves.folium).isEmpty)
        importer.simulateArchive("field")
        await importer.settleDrive()
        #expect(try names(moves.folium) == ["2019/2019-07-05/Lake.jpg"])
    }

    @Test func anOlderChangeIsNotTakenBackInsteadOfAMove() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateUntidyDrive()
        folium.simulateArchive(volume: "field")
        let importer = ImportModel(folium: folium)
        importer.startWork()
        await importer.settleDrive()
        let library = LibraryModel(folium: folium, shrink: { $0 })
        let last = LastChange(library: library, albums: AlbumsModel(folium: folium, changes: library.changes))
        await library.refresh()
        library.select(0)
        await library.rate(3)
        #expect(last.title != nil)
        let moves = MovesModel(importer: importer, changes: library.changes)
        await moves.refresh()
        await moves.moveAside()
        #expect(last.title == nil)
    }

    @Test func theListSaysWhyOneStaysIfTheDatesDoNot() {
        func photo(_ stays: Int64, _ moves: Int64) -> [String] {
            let group = IdenticalPictures(asset: 1, capture: 1, size: 1, stays: .init(copy: 1, path: "A/P.JPG", modified: stays),
                                          others: [.init(copy: 2, path: "B/P.JPG", modified: moves)], keepAll: false)
            return IdenticalPhoto(capture: 1, groups: [group]).lines(locale: english).map(\.text)
        }
        #expect(photo(0, 864_000).count == 2)
        #expect(photo(1, 2)[0] != photo(1, 2)[1].replacingOccurrences(of: "Moves: B", with: "Stays: A"), "the time shows which is older")
        #expect(photo(5, 5).last?.hasPrefix("They have the same date.") == true)
    }

    @Test func aPhotoThatIsOnlyInDuplicatesSaysSo() async throws {
        let (moves, _) = try await untidy()
        func files(_ name: String) throws -> [LibraryFile] {
            var filter = LibraryFilter()
            filter.name = name
            let photos = try moves.folium.libraryPageInOrder(filter: filter, order: .newest, skip: 0, limit: 5)
            return try photos.flatMap { try moves.folium.libraryDetails(capture: $0.capture).files }
        }
        let pier = try files("Pier")
        #expect(pier.count == 1 && !pier[0].archived)
        #expect(pier[0].warning?.hasPrefix("Only in Duplicates") == true)
        await moves.moveAside()
        let moved = try files("DSCF6002")
        #expect(moved.count == 2 && moved.allSatisfy { $0.archived && $0.warning == nil })
        #expect(moved.allSatisfy { $0.places.contains { $0.state == .aside } })
    }

    @Test(arguments: [
        ("2019-07-05", "2019-07-05"), ("7/5/2019", "2019-07-05"), ("Jul 5, 2019", "2019-07-05"), ("5 July 2019", "2019-07-05"),
        ("2019 jul 5", "2019-07-05"), ("2019-02-30", nil), ("5/7/19", nil), ("yesterday", nil), ("", nil), ("13/1/2019", nil),
        ("0019-07-05", nil), ("julia 5 2019", nil), ("sept 5 2019", "2019-09-05"),
    ] as [(String, String?)])
    func daysCanBeTypedInManyWays(_ text: String, _ day: String?) {
        #expect(TypedDate(day: text, locale: english)?.day == day)
    }

    @Test func timesAndCountries() {
        #expect(TypedDate(day: "7/5/2019", locale: Locale(identifier: "en_GB"))?.day == "2019-05-07")
        #expect(TypedDate(day: "7.5.2019", locale: Locale(identifier: "de_DE"))?.day == "2019-05-07")
        func time(_ text: String) -> String? { TypedDate(day: "2019-07-05", time: text)?.time }
        #expect(time("15:30") == "15:30" && time("9:05") == "09:05" && time("3:30 pm") == "15:30")
        #expect(time("12:10 am") == "00:10" && time("12 pm") == "12:00")
        #expect(["25:00", "9:75", "noon", "15", "13 pm"].allSatisfy { TypedDate(day: "2019-07-05", time: $0) == nil })
        #expect(TypedDate(day: "2019-07-05", time: "15:30")?.written(locale: english) == "Friday, July 5, 2019, 15:30")
        #expect(TypedDate(day: "2019-07-05")?.written(locale: english) == "Friday, July 5, 2019")
    }
}
