import Foundation
import FoliumKit
import Testing

@MainActor
struct ImportModelTests {
    func model(archive: String? = "field") throws -> ImportModel {
        let model = ImportModel(folium: try Folium.synthetic(catalogPath: nil))
        model.folium.simulateArchive(volume: archive)
        return model
    }

    @Test func aCardAsksAndNothingHappensUntilAnswered() async throws {
        let model = try model()
        #expect(model.phase == .noCard)
        model.simulateCardInserted()
        await model.settle()
        #expect(model.phase == .asking)
        model.leaveAlone()
        await model.settle()
        #expect(model.phase == .leftAlone)
        #expect(model.lastImport == nil)
        #expect(model.folium.simulatedTrace() == "[]")
    }

    @Test func importNewEndsWithAnHonestSummary() async throws {
        let model = try model()
        let known = try contractCases().first { $0.name == "import" }!.existing
        try model.folium.simulateAlreadyArchived(names: known)
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        #expect(model.phase == .finished)
        let summary = try #require(model.lastImport)
        #expect(summary.shoot == "134 photos · 3 videos")
        #expect(summary.account == "259 files copied, 12 already on the archive. All 271 files verified.")

        model.importNew()
        await model.settle()
        #expect(model.lastImport?.account == "0 files copied, 271 already on the archive. All 271 files verified.")
        #expect(model.folium.simulatedFilesOn(volume: "field") == 271)
    }

    /// ADR 018: most of a drive disappears. Nothing is written until the photographer goes on.
    @Test func aDriveThatHasLostManyFilesIsAskedAbout() async throws {
        let model = try model()
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        for number in 1...15 {
            for kind in ["RAF", "JPG"] {
                let path = "2026/2026-12-20/DSCF\(String(format: "%04d", number)).\(kind)"
                model.folium.simulateFileVanished(path: path)
            }
        }
        #expect(model.folium.simulatedFilesOn(volume: "field") == 241)
        model.importNew()
        await model.settle()
        #expect(model.phase == .waiting(.manyGone(files: 30)) && model.waiting.isQuestion)
        #expect(model.folium.simulatedFilesOn(volume: "field") == 241)
        #expect(try model.folium.archiveReport().verified == 241)
        model.goOn()
        await model.settle()
        #expect(model.phase == .finished && model.waiting == .nothing)
        #expect(model.lastImport?.account == "30 files copied, 241 already on the archive. All 271 files verified.")
        #expect(model.folium.simulatedFilesOn(volume: "field") == 271)
    }

    @Test func thePickerImportsOnlyWhatWasChosen() async throws {
        let model = try model()
        model.simulateCardInserted()
        await model.settle()
        model.chooseItems()
        #expect(model.picker?.files.count == 271)
        model.cancelPicker()
        #expect(model.phase == .asking && model.lastImport == nil)
        #expect(model.folium.simulatedTrace() == "[]")

        model.chooseItems()
        model.importSelected()
        #expect(model.picker != nil, "an empty selection is not a decision")
        model.picker?.selection = ["DSCF0007.RAF"]
        #expect(model.picker?.missingCompanions == ["DSCF0007.JPG"])
        model.picker?.addCompanions()
        model.importSelected()
        await model.settle()
        #expect(model.phase == .finished)
        #expect(model.lastImport?.shoot == "1 photo")
        #expect(model.folium.simulatedFilesOn(volume: "field") == 2)
    }

    @Test func theWrongDriveReceivesNothing() async throws {
        let model = try model(archive: "other")
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        #expect(model.phase == .waiting(.wrongDrive))
        #expect(model.folium.simulatedFilesOn(volume: "other") == 0)
        model.simulateArchive(nil)
        await model.settle()
        #expect(model.phase == .waiting(.archive))
        model.simulateArchive("field")
        await model.settle()
        #expect(model.phase == .finished)
    }

    @Test func aRemovedCardNeedsANewDecision() async throws {
        let model = try model(archive: nil)
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        model.simulateCardRemoved()
        #expect(model.phase == .needsCard(files: 271))
        model.simulateArchive("field")
        await model.settle()
        #expect(model.phase == .needsCard(files: 271))
        model.simulateCardInserted()
        await model.settle()
        #expect(model.phase == .asking)
        #expect(model.card?.resumable == 271)
        #expect(model.folium.simulatedFilesOn(volume: "field") == 0)
        model.resumeImport()
        await model.settle()
        #expect(model.phase == .finished)
    }

    @Test func stopTakesEffectWhileFilesAreMoving() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        // Slow enough that a busy Mac cannot finish it before this test gets its turn to stop it. All
        // other tests want the main thread too, and once that took 27 seconds.
        folium.simulateSlowDrive(milliseconds: 1000)
        let model = ImportModel(folium: folium, paceMilliseconds: 1)
        model.simulateCardInserted()
        model.importNew()
        while folium.simulatedFilesOn(volume: "field") < 2 {
            try await Task.sleep(for: .milliseconds(1))
        }
        model.leaveAlone()
        await model.settle()
        let stopped = folium.simulatedFilesOn(volume: "field")
        #expect(stopped < 271)
        #expect(model.phase == .leftAlone)
        #expect((model.card?.resumable ?? 0) > 0)
    }

    @Test func aBadCopyIsReportedAndCanBeTriedAgain() async throws {
        let model = try model()
        model.folium.simulateCorruptReadBack(corrupt: true)
        model.simulateCardInserted()
        await model.settle()
        model.chooseItems()
        model.picker?.selection = ["DSCF0007.RAF"]
        model.importSelected()
        await model.settle()
        #expect(model.phase == .problems)
        #expect(model.lastImport?.problems.first?.problem == .checksumMismatch)
        #expect(model.lastImport?.account == "0 of 1 file verified on the archive.")
        model.folium.simulateCorruptReadBack(corrupt: false)
        model.tryAgain()
        await model.settle()
        #expect(model.phase == .finished)
        #expect(model.folium.simulatedFilesOn(volume: "field") == 2, "the bad copy is kept")
    }

    @Test func anUncheckedCopyWaitsForTheArchiveAndIsNotAProblem() async throws {
        let model = try model()
        model.simulateCardInserted()
        await model.settle()
        model.chooseItems()
        model.picker?.selection = ["DSCF0007.RAF"]
        model.folium.simulateArchiveLeavesBeforeCheck()
        model.importSelected()
        await model.settle()
        #expect(model.phase == .waiting(.archive))
        #expect(model.lastImport?.unverified == 1)
        model.simulateArchive("field")
        await model.settle()
        #expect(model.phase == .finished)
        #expect(model.folium.simulatedFilesOn(volume: "field") == 1)
    }

    @Test func tryAgainIsOfferedOnlyWhereItCanHelp() async throws {
        let model = try model()
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        var summary = try #require(model.lastImport)
        #expect(!summary.canTryAgain)
        summary.problems = [.init(name: "A.RAF", problem: .sourceChanged),
                            .init(name: "B.RAF", problem: .unusableName)]
        #expect(!summary.canTryAgain)
        summary.problems.append(.init(name: "C.RAF", problem: .checksumMismatch))
        #expect(summary.canTryAgain)
    }

    @Test func anEarlierImportIsNoAnswerForAnotherInsertion() async throws {
        let model = try model()
        model.simulateCardInserted()
        model.importNew()
        await model.settle()
        #expect(model.phase == .finished)
        model.simulateCardRemoved()
        model.simulateCardInserted()
        await model.settle()
        #expect(model.phase == .asking)
        model.leaveAlone()
        await model.settle()
        #expect(model.phase == .leftAlone, "nothing was imported this time")
        #expect(model.lastImport?.complete == true)
    }

    @Test func everyCardIsAskedAbout() async throws {
        let model = try model()
        model.simulateCardInserted()
        model.simulateOtherCardInserted()
        await model.settle()
        #expect(model.phase == .asking && model.card?.label == "X-T5 card A", "one question at a time")
        model.leaveAlone()
        await model.settle()
        #expect(model.phase == .asking && model.card?.label == "X-T5 card B")
        model.chooseItems()
        #expect(model.picker?.files.count == 4)
        model.picker?.selection = ["DSCF9001.RAF"]
        model.importSelected()
        await model.settle()
        #expect(model.phase == .finished && model.card?.label == "X-T5 card B")
        #expect(model.lastImport?.files == 1, "the latest import of any card")
        #expect(model.folium.simulatedFilesOn(volume: "field") == 1, "the other card was left alone")
        let first = try #require(model.lastImport)
        model.importNew()
        await model.settle()
        let second = try #require(model.card?.summary)
        let library = LibraryModel(folium: model.folium, shrink: { $0 })
        await library.show(.shoot(first.id, "B"))
        #expect(library.total == 1 && library.item(at: 0)?.name == "DSCF9001.RAF" && library.rule() == nil)
        await library.show(.shoot(second.id, "B"))
        #expect(second.files == 4 && library.total > 1, "a shoot shows also what was there before")
    }

    @Test func anOpenPickerStaysWithItsCard() async throws {
        let model = try model()
        model.simulateCardInserted()
        await model.settle()
        model.leaveAlone()
        await model.settle()
        model.chooseItems()
        model.simulateOtherCardInserted()
        await model.settle()
        #expect(model.card?.label == "X-T5 card A" && model.picker?.files.count == 271)
        model.cancelPicker()
        #expect(model.card?.label == "X-T5 card B" && model.phase == .asking)
    }
}
