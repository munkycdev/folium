import Foundation
import FoliumKit
import Observation
import Testing

@MainActor
struct LibraryModelTests {
    /// A scanned sample library. The drive is disconnected again unless asked.
    func library(connected: Bool = false, shrink: @escaping @Sendable (Data) -> Data? = { $0 },
                 of folium: Folium? = nil, poster: @escaping Poster = { _, _ in nil }) async throws
        -> LibraryModel
    {
        let folium = try folium ?? Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: shrink, poster: poster)
        await model.scanAndRead()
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
        #expect(all.count == model.total && model.total > 90)
        #expect(model.item(at: 0)?.captured?.hasPrefix("2026-12-20") == true)
        #expect(model.marks.first?.period == "2026-12-20")
        #expect(model.marks.last?.period == "")
        #expect(all.suffix(2).allSatisfy { $0.hasPrefix("Harbour") })
        // Every visible photo has its picture, made while the drive was here.
        let stills = (0..<model.total).compactMap { model.item(at: $0) }.filter { !$0.hasVideo }
        #expect(stills.allSatisfy { model.thumbnails[$0.capture] != nil })
    }

    /// The page of an empty library lost a click when its buttons went for a moment.
    @Test func whatIsOnTheScreenStaysWhileTheSameIsReadAgain() async throws {
        let model = LibraryModel(folium: try Folium.synthetic(catalogPath: nil), shrink: { $0 }, poster: { _, _ in nil })
        #expect(!model.isCurrent)
        await model.reload()
        #expect(model.isCurrent && model.total == 0)
        let again = await whileReading(model) { await model.reload() }
        #expect(again == [true])
        let other = await whileReading(model) { await model.show(LibraryView(.section(.lightbox))) }
        #expect(other == [false])
        #expect(model.isCurrent)
    }

    /// Whether the rows on the screen belong to the question, at the moment the reading begins.
    private func whileReading(_ model: LibraryModel, _ ask: () async -> Void) async -> [Bool] {
        final class Seen: @unchecked Sendable { var current: [Bool] = [] }
        let seen = Seen()
        withObservationTracking { _ = model.isLoading } onChange: {
            MainActor.assumeIsolated { seen.current.append(model.isCurrent) }
        }
        await ask()
        return seen.current
    }

    @Test func aPhotoStaysSharpWithoutTheDrive() async throws {
        let sharp: @Sendable (Data) -> Data? = { _ in Data("sharp".utf8) }
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: { _ in Data("small".utf8) }, enlarge: sharp)
        await model.scanAndRead()
        await model.look(at: 0..<model.total)
        let photos = (0..<model.total).compactMap { model.item(at: $0) }.filter { !$0.hasVideo }.map(\.capture)

        // One that is opened is made at once and kept.
        let first = try #require(await model.largePicture(photos[0]))
        #expect(first.data == Data("sharp".utf8) && !first.isSmall)
        folium.simulateArchive(volume: nil)
        #expect(await model.largePicture(photos[0])?.isSmall == false)
        let second = try #require(await model.largePicture(photos[1]))
        #expect(second.data == Data("small".utf8) && second.isSmall)

        // The rest follow while the drive is there.
        await model.makePreviews()
        #expect(await model.largePicture(photos[1])?.isSmall == true)
        folium.simulateArchive(volume: "field")
        await model.makePreviews()
        folium.simulateArchive(volume: nil)
        for photo in photos { #expect(await model.largePicture(photo)?.isSmall == false) }
    }

    @Test func aFullDiskKeepsNoPreviews() async throws {
        let model = try await library(connected: true)
        #expect(try model.folium.nextPreview(free: 0) == nil)
        await model.look(at: 0..<model.total)
        let photo = try #require((0..<model.total).compactMap { model.item(at: $0) }.first { !$0.hasVideo }).capture
        let request = try #require(try model.folium.requestPreview(capture: photo))
        try model.folium.storePreview(asset: request.asset, jpeg: request.image, free: 0)
        #expect(try model.folium.preview(capture: photo) == nil)
        try model.folium.storePreview(asset: request.asset, jpeg: request.image, free: 1 << 40)
        #expect(try model.folium.preview(capture: photo) == request.image)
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

    /// The first photo with a pair that `wanted` accepts, selected.
    func selectPair(_ model: LibraryModel, _ wanted: (PossiblePair) -> Bool) async throws -> PossiblePair {
        await model.look(at: 0..<model.total)
        for index in 0..<model.total {
            model.select(index)
            if let pair = model.details?.pairs.first(where: wanted) { return pair }
        }
        throw CancellationError()
    }

    @Test func anExactMatchIsOnePhotoUntilThePhotographerSaysOtherwise() async throws {
        let model = try await library()
        let before = model.total
        let pair = try await selectPair(model) { $0.automatic }
        #expect(pair.together == true && pair.basis == "same place, name and capture time")
        #expect(model.details?.files.count == 2)
        #expect(model.selectedIndex.flatMap { model.item(at: $0)?.badge } == "RAW + JPG")
        await model.rate(3)
        #expect(model.undo != nil)
        await model.answer(pair, together: false)
        #expect(model.undo == nil, "an answer has no way back, and nothing older takes its place")
        #expect(model.total == before + 1)
        #expect(model.details?.pairs.first?.automatic == false)
        await model.answer(pair, together: true)
        #expect(model.total == before)
    }

    /// An export beside the camera's own two files makes it a question.
    @Test func anUnclearMatchIsSuggestedAndTheGridFollowsTheAnswer() async throws {
        let model = try await library()
        let (before, waiting) = (model.total, model.waitingPairs)
        #expect(waiting == 2)
        let pair = try await selectPair(model) { $0.together == nil }
        await model.answer(pair, together: true)
        #expect(model.total == before - 1 && model.waitingPairs == waiting - 1)
        #expect(model.details?.files.count == 2, "the selection stays and shows both files")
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
        await model.scanAndRead()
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
        #expect(model.archive?.gaps == [])
    }

    @Test func theGridFollowsTheChosenVersion() async throws {
        let model = try await library()
        let folium = model.folium
        await model.look(at: 0..<model.total)
        let photo = try #require((0..<model.total).compactMap { model.item(at: $0) }.first { $0.hasRaw }).capture
        let original = try #require(model.thumbnails[photo])
        let others = model.thumbnails.filter { $0.key != photo }
        let file = try #require(try folium.filesToEdit(capture: photo).first).asset
        let state = NewPhotoEdit(format: 1, adjustments: "{}", instructions: "{}", release: "greycard 0",
                                 isPlain: false)
        func version(_ picture: String?) async throws -> Int64 {
            let edit = try #require(try folium.storeEdit(asset: file, state: state).edit).id
            try folium.preferEdit(asset: file, edit: edit)
            await model.refresh()
            if let picture {
                try folium.keepFinished(picture: FinishedPicture(edit: edit, release: "greycard 0", width: 3, height: 2,
                                                                 jpeg: Data(picture.utf8)))
                await model.makeSmallEdits()
            }
            return edit
        }
        _ = try await version(nil)
        #expect(model.thumbnails[photo] == original, "until its picture is finished")
        let first = try await version("first")
        #expect(model.thumbnails[photo] == Data("first".utf8))
        _ = try await version("second")
        #expect(model.thumbnails[photo] == Data("second".utf8))
        try folium.preferEdit(asset: file, edit: first)
        await model.refresh()
        #expect(model.thumbnails[photo] == Data("first".utf8))
        #expect(await model.largePicture(photo)?.data == Data("first".utf8))
        #expect(await model.actualSize(photo) == .version(Data("first".utf8), "The version that you chose"))
        try folium.preferEdit(asset: file, edit: nil)
        await model.refresh()
        #expect(model.thumbnails[photo] == original)
        #expect(model.thumbnails.filter { $0.key != photo } == others)
    }

    @Test func aPictureThatCannotBeMadeIsNotTriedForever() async throws {
        let model = try await library(connected: true, shrink: { _ in nil })
        await model.look(at: 0..<model.total)
        #expect(model.thumbnails.isEmpty)
        await model.makeThumbnails()
        #expect(try model.folium.nextThumbnail(visible: []) == nil)
    }

    @Test func aVideoGetsItsPictureFromPartsOfTheFile() async throws {
        let model = try await library(connected: true, shrink: { _ in nil }) { movie, content in
            #expect(movie.path.hasSuffix(".MOV"))
            // The kind of the file stands at its start, and nothing follows its end.
            #expect(content.read(at: 4, count: 4) == Data("ftyp".utf8))
            #expect(content.read(at: movie.size - 3, count: 99)?.count == 3)
            #expect(content.read(at: movie.size, count: 1) == nil && !content.hasFailed)
            return Data("poster".utf8)
        }
        await model.show(.section(.videos))
        await model.look(at: 0..<model.total)
        await model.makeThumbnails()
        #expect(model.total > 3 && model.thumbnails.count == model.total)
        #expect(model.item(at: 0)?.badge == "0:12")
    }

    @Test func aVideoIsTriedAgainAfterTheDriveLeft() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        let model = try await library(connected: true, of: folium) { _, content in
            folium.simulateArchive(volume: nil)
            #expect(content.read(at: 0, count: 9) == nil && content.hasFailed)
            return nil
        }
        await model.makeThumbnails()
        folium.simulateArchive(volume: "field")
        #expect(try folium.nextThumbnail(visible: [])?.movie != nil)
    }

    @Test func aSlowAnswerNeverMixesWithANewerOne() async throws {
        let folium = try await library(connected: true).folium
        let importer = ImportModel(folium: folium)
        importer.simulateCardInserted()
        importer.importNew()
        await importer.settle()
        let first = LibraryModel(folium: folium, shrink: { $0 })
        // The quickest of a few, or one slow moment of a busy computer would stretch every round.
        var usual = Duration.seconds(1)
        for _ in 0..<5 { usual = min(usual, await ContinuousClock().measure { await first.reload() }) }
        for round in 0..<150 {
            let model = LibraryModel(folium: folium, shrink: { $0 })
            // Without the videos, so later positions mean other photos.
            await model.find("DSCF")
            try #require(model.total > 200)
            async let change: Void = model.find("")
            // The window asks for more rows at some moment of the change.
            let moment = ContinuousClock.now + usual * round / 100
            while ContinuousClock.now < moment { await Task.yield() }
            await model.look(at: 200..<201)
            let (total, seen) = (model.total, model.item(at: 200)?.capture)
            await change
            let shown = await names(model)
            #expect(shown.count == model.total && Set(shown).count == shown.count, "round \(round)")
            #expect(total != model.total || seen == nil || seen == model.item(at: 200)?.capture, "round \(round)")
        }
    }

    @Test func aSearchShowsItsPicturesWithoutScrolling() async throws {
        let folium = try await library().folium
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.reload()
        await model.look(at: 0..<20)
        await model.find("harbour")
        let found = try #require(model.item(at: 0))
        #expect(model.thumbnails[found.capture] != nil)
    }

    @Test func newPhotosAppearWhilePicturesAreBeingMade() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        try folium.scanAndRead()
        let model = LibraryModel(folium: folium, shrink: { _ in
            Thread.sleep(forTimeInterval: 0.05)
            return nil
        })
        let following = Task { await model.follow(every: .milliseconds(5)) }
        while !model.isMakingThumbnails || model.total == 0 {
            try await Task.sleep(for: .milliseconds(1))
        }
        let before = model.total
        let importer = ImportModel(folium: folium)
        importer.simulateCardInserted()
        importer.importNew()
        await importer.settle()
        for _ in 0..<500 where model.total == before { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.isMakingThumbnails, "there is still much to do")
        #expect(model.total > before)
        following.cancel()
        await following.value
    }

    @Test func aFileThatCannotBeReadNowGetsItsPictureLater() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "folium-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appending(path: "catalog.db").path
        do {
            let folium = try Folium.synthetic(catalogPath: place)
            folium.simulateSampleLibrary()
            folium.simulateArchive(volume: "field")
            try folium.scanAndRead()
            let model = LibraryModel(folium: folium, shrink: { $0 })
            await model.reload()
            model.select((0..<model.total).first { model.item(at: $0)?.hasVideo == false })
            folium.simulateFileVanished(path: try #require(model.details?.files.first?.places.first).path)
            await model.makeThumbnails()
            #expect(try folium.nextThumbnail(visible: []) == nil)
        }

        // The same catalog later, with the file back where it was.
        let again = try Folium.synthetic(catalogPath: place)
        again.simulateSampleLibrary()
        again.simulateArchive(volume: "field")
        #expect(try again.nextThumbnail(visible: []) != nil)
    }

    @Test func arrowKeysMoveAndStopAtTheEnds() async throws {
        let model = try await library()
        #expect(model.selectedIndex == 0, "the first photo is selected from the start")
        model.select(nil)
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
        #expect(model.total == 137 && model.waitingPairs == 0, "134 of the 271 files are the other half of a pair")
    }

    @Test func theDriveIsNeverSaidToBeFullerThanItIs() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        let card = ImportModel(folium: folium)
        card.simulateCardInserted()
        await card.settle()
        card.chooseItems()
        card.picker?.selection = ["DSCF0007.RAF", "DSCF0007.JPG"]
        card.importSelected()
        await card.settle()
        #expect(try folium.archiveReport().queue == "2 verified" && folium.archiveReport().share == 1)
        // The drive is away, so the rest of the card waits. Its photos are in the catalog already.
        card.simulateArchive(nil)
        await card.settle()
        card.importNew()
        await card.settle()
        let report = try folium.archiveReport()
        #expect(report.files == 271 && report.verified == 2 && report.queued == 269)
        #expect(report.queue == "2 verified · 269 queued" && report.share < 0.01)
        #expect(report.account == "2 files verified, 269 queued")
        // The card was the only other place, and it does not count as one.
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.reload()
        await model.look(at: 0..<model.total)
        let archived = (0..<model.total).filter { model.item(at: $0)?.archived == true }
        #expect(archived.count == 1 && model.item(at: archived[0])?.single == true)
        model.select(archived[0])
        #expect(model.details?.files.allSatisfy { $0.onlyCopy && $0.archiveStatus == "Verified · only copy" } == true)
        #expect(await model.photosOnlyOnArchive() == 1)
    }

    /// ADR 018: what the drive shows is said in full, and nothing is left out in silence.
    @Test func whatALookAtTheDriveFoundIsSaid() {
        var report = ArchiveReport(
            files: 30, verified: 20, companions: 2, queued: 0, missing: 0, unchecked: 10, attention: 0,
            name: "Field Archive", connected: true,
            scan: ScanAccount(finished: 1_798_000_000, media: 30, unread: 1, other: 2,
                              unreadable: ["locked (no permission)"], libraries: ["Old.photoslibrary"], missing: 0, restored: 1, interrupted: false))
        let english = Locale(identifier: "en_US")
        #expect(report.queue == "20 verified · 10 to check" && report.trouble == 0)
        #expect(report.account == "20 files verified, 10 to be read again")
        #expect(report.scanned(locale: english)?.hasSuffix("1 file on it has not been read yet.") == true)
        #expect(report.scanned(isReading: true, locale: english)?
            .hasSuffix("Folium is reading what is on it. 1 file to go.") == true)
        #expect(ArchiveReport.verified(found: 0) == "Read back and matched")
        #expect(ArchiveReport.verified(found: 1)
            == "Read back and matched. 1 file is known only from the drive, with nothing to match")
        #expect(report.gaps == ["Could not be read: locked (no permission)."])
        #expect(report.remarks == [
            "2 companion files, such as settings of other programs and voice notes, are in the catalog and not shown as photos. The filter Format finds them.",
            "1 file that had gone from the drive was copied to it again within the last 30 days.",
            "1 photo library of another program is left out: Old.photoslibrary. Photos that are only in there are not in Folium.",
            "2 other files on it are hidden or of an unknown type, and left out.",
        ])
        report.scan?.unreadable = ["a (x)", "b (x)", "c (x)", "d (x)", "e (x)"]
        report.scan?.interrupted = true
        report.scan?.unread = 0
        #expect(report.scanned(locale: english)?.hasSuffix(
            "only on the drive, but none in 1 library of another program.") == true)
        #expect(report.gaps == ["The latest look at the drive did not finish.",
                                "Could not be read: a (x), b (x), c (x), and 2 more."])
        #expect(Waiting.looksEmpty.answer == "Look again" && Waiting.closed(places: 1).answer == "Go on")
    }

    @Test func aLostCopyIsNotCalledQueued() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        let model = try await library(connected: true, of: folium)
        await model.look(at: 0..<model.total)
        model.select(0)
        let path = try #require(model.details?.files.first?.places.first { $0.onArchive }?.path)
        folium.simulateFileVanished(path: path)
        await model.scanAndRead()
        let report = try #require(model.archive)
        #expect(report.missing == 1 && report.queued == 0 && report.trouble == 1)
        #expect(report.queue == "\(report.verified) verified · 1 needs attention" && report.share < 1)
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
            name: "a", kind: .raw, size: 1, archived: false, onlyCopy: false, needsItsCard: false, places: [], camera: nil, lens: nil,
            width: nil, height: nil, exposure: 1 / 250, aperture: 2.8, iso: 400, focalLength: 23)
        #expect(file.settings == "23 mm · ƒ/2.8 · 1/250 s · ISO 400")
        (file.exposure, file.aperture, file.iso, file.focalLength) = (1.2, nil, nil, nil)
        #expect(file.settings == "1.2 s")
        file.exposure = nil
        #expect(file.settings == nil)
    }
}
