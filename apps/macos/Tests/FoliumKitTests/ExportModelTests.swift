import Foundation
@testable import FoliumKit
import Testing

/// Exports without a window, with the real helper and folders that exist only in memory (ADR 026).
@MainActor
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"), .serialized)
struct ExportModelTests {
    let library: LibraryModel
    let edit: EditModel
    let export: ExportModel
    let photo: Int64
    let folder = "/Users/you/Prints"
    let encoder = Encoder()
    var folium: Folium { library.folium }

    /// What makes the finished picture. It can fail.
    final class Encoder: @unchecked Sendable { var works = true }

    /// The least that is a JPEG, of one pixel.
    nonisolated static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 8, 8, 0, 1, 0, 1, 3, 0xFF, 0xDA, 0, 2, 1, 2, 3, 0xFF, 0xD9])

    init() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        folium.simulateExportFolder(path: folder, fault: nil)
        library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanAndRead()
        await library.look(at: 0..<library.total)
        let photos = (0..<library.total).compactMap { [library] in library.item(at: $0) }
        photo = try #require(photos.first { $0.name == "DSCF6070.JPG" }).capture
        edit = EditModel(folium: folium, helper: helper, changes: library.changes, room: { .max }) { [encoder] _ in encoder.works ? Self.jpeg : nil }
        edit.side = 200
        export = ExportModel(folium: folium, edit: edit, room: { .max })
    }

    private func settle() async throws {
        for _ in 0..<3000 {
            guard edit.isBusy || export.isBusy else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("it never comes to rest")
    }

    /// A version of the photo that is open in Edit.
    private func version() async throws -> PhotoEdit {
        await edit.open(photo)
        try await settle()
        edit.change { $0.exposure = 60 }
        return try #require(await edit.versionToExport())
    }

    private var names: [String] { folium.simulatedExports(path: folder).map(\.name) }

    @Test func whatIsOnThePageIsSavedFinishedAndExported() async throws {
        let version = try await version()
        #expect(version.name == "Version 1" && edit.versions.count == 1)
        #expect(await edit.versionToExport() == version, "it is saved once only")
        #expect(try folium.unfinishedEdits().count == 1)
        export.open(version)
        #expect(export.state == .finishing)
        try await settle()
        #expect(export.state == .ready && edit.state == .ready, "Edit stays as it is")
        #expect(export.plan?.fileName == "DSCF6070 Version 1.jpg")
        #expect(try folium.unfinishedEdits().isEmpty, "the Catalog has the picture as well")
        export.export(version, to: folder)
        try await settle()
        #expect(export.state == .closed && names == ["DSCF6070 Version 1.jpg"])
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is in Prints.")
        export.open(version)
        try await settle()
        export.export(version, to: folder)
        try await settle()
        #expect(export.notice?.text == "DSCF6070 Version 1 2.jpg is in Prints.")
    }

    @Test func theOriginalIsNoVersion() async throws {
        await edit.open(photo)
        try await settle()
        #expect(await edit.versionToExport() == nil)
        #expect(edit.versions.isEmpty)
    }

    @Test func outsideOfEditItWaitsForTheDriveAndGoesOnByItself() async throws {
        let version = try await version()
        folium.simulateArchive(volume: nil)
        edit.close()
        export.open(version)
        for _ in 0..<500 where export.state != .away { try await Task.sleep(for: .milliseconds(20)) }
        #expect(export.state == .away)
        export.export(version, to: folder)
        #expect(export.state == .away && names.isEmpty, "there is nothing to write yet")
        folium.simulateArchive(volume: "field")
        for _ in 0..<1500 where export.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        #expect(export.state == .ready)
    }

    @Test func whatGoesWrongStaysOnTheScreenUntilItWorks() async throws {
        let version = try await version()
        export.open(version)
        try await settle()
        for (fault, words) in [(SimulatedFault.gone, "no longer there"), (.full, "DSCF6070 Version 1.jpg is not complete"),
                               (.changed, "DSCF6070 Version 1 2.jpg is not complete"), (.otherDisk, "only to this Mac's own disk")] {
            folium.simulateExportFolder(path: folder, fault: fault)
            export.export(version, to: folder)
            try await settle()
            #expect(export.state == .ready && export.trouble?.contains(words) == true, "\(export.trouble ?? "")")
        }
        export.export(version, to: "/nothing/of/the/kind")
        try await settle()
        #expect(export.trouble?.contains("no longer there") == true)
        folium.simulateExportFolder(path: folder, fault: nil)
        export.export(version, to: folder)
        #expect(export.trouble == nil)
        try await settle()
        #expect(export.state == .closed && names.count == 3)
    }

    @Test func aClosedDialogLeavesNothingBehind() async throws {
        let version = try await version()
        export.open(version)
        export.close()
        try await settle()
        #expect(export.state == .closed && export.plan == nil && export.notice == nil && names.isEmpty)
        export.open(version)
        try await settle()
        export.export(version, to: folder)
        export.close()
        for _ in 0..<500 where export.notice == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(names.count == 1 && export.state == .closed, "what was begun is finished, and said")
    }

    /// Folium tries a picture once by itself. Whoever exports it asks for it again.
    @Test func aVersionThatCouldNotBeFinishedGetsAnotherTry() async throws {
        let version = try await version()
        encoder.works = false
        edit.close()
        for _ in 0..<1500 where edit.notice?.text.contains("could not be finished") != true { try await Task.sleep(for: .milliseconds(20)) }
        for _ in 0..<500 where edit.isFinishing { try await Task.sleep(for: .milliseconds(20)) }
        export.open(version)
        for _ in 0..<1500 where export.state == .finishing { try await Task.sleep(for: .milliseconds(20)) }
        #expect(export.state == .impossible("The photo could not be developed."))
        encoder.works = true
        export.open(version)
        for _ in 0..<1500 where export.state == .finishing { try await Task.sleep(for: .milliseconds(20)) }
        #expect(export.state == .ready)
    }

    /// The photo is still opening in Edit when its version is exported.
    @Test func aVersionIsFinishedOnThePageThatOpensMeanwhile() async throws {
        let version = try await version()
        let photos = (0..<library.total).compactMap { [library] in library.item(at: $0) }
        await edit.open(try #require(photos.first { $0.name.hasSuffix("JPG") && $0.capture != photo }).capture)
        try await settle()
        let again = Task { await edit.open(photo) }
        for _ in 0..<5000 where !(edit.state == .opening && edit.versions.contains(version)) { try await Task.sleep(for: .milliseconds(1)) }
        #expect(edit.state == .opening)
        export.open(version)
        await again.value
        for _ in 0..<1500 where export.state == .finishing { try await Task.sleep(for: .milliseconds(20)) }
        #expect(edit.state == .ready)
        #expect(export.state == .ready)
    }

    /// The page can be open by the time the catalog has answered.
    @Test func thePageMayOpenWhileTheCatalogIsAsked() async throws {
        let version = try await version()
        let photos = (0..<library.total).compactMap { [library] in library.item(at: $0) }
        await edit.open(try #require(photos.first { $0.name.hasSuffix("JPG") && $0.capture != photo }).capture)
        try await settle()
        edit.whenAsked = { [edit] in
            for _ in 0..<1500 where edit.state == .opening { try? await Task.sleep(for: .milliseconds(20)) }
        }
        let again = Task { await edit.open(photo) }
        while edit.state != .opening { await Task.yield() }
        #expect(await edit.finishNow(version) == .done)
        await again.value
    }

    @Test func aFolderIsForTheVersionItWasPickedFor() async throws {
        let first = try await version()
        edit.change { $0.exposure = 20 }
        let second = try #require(await edit.versionToExport())
        #expect(first.id != second.id)
        export.open(second)
        try await settle()
        export.export(first, to: folder)
        #expect(export.state == .ready && !export.isWriting)
        export.export(second, to: folder)
        #expect(export.state == .writing)
        await export.writeBeforeQuit()
        #expect(!export.isWriting && names == ["DSCF6070 Version 2.jpg"], "whoever quits waits for the file")
    }

    @Test func withoutTheOriginalEditSaysWhereToExport() async throws {
        folium.simulateArchive(volume: nil)
        await edit.open(photo)
        #expect(await edit.versionToExport() == nil)
        #expect(edit.notice?.text.contains("under Versions") == true, "\(edit.notice?.text ?? "nothing")")
    }

    /// The one test that makes a real file, in a new folder of its own for temporary things.
    @Test func aRealFolderGetsANewFileAndKeepsTheOthers() async throws {
        let place = FileManager.default.temporaryDirectory.path
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: place))
        let version = try await version()
        export.open(version)
        try await settle()
        export.export(version, to: place)
        try await settle()
        guard export.trouble == nil else {
            // A computer that has its temporary files on another disk is refused, which is right.
            #expect(export.trouble?.contains("own disk") == true)
            return
        }
        let new = try Set(FileManager.default.contentsOfDirectory(atPath: place)).subtracting(before).filter { $0.hasPrefix("DSCF6070 Version 1") }
        #expect(new.count == 1)
        let made = try #require(FileManager.default.contents(atPath: place + "/" + (new.first ?? "")))
        #expect(made.starts(with: [0xFF, 0xD8, 0xFF, 0xE1]) && made.suffix(9) == Self.jpeg.suffix(9))
    }

    // MARK: Exports that wait (ADR 039)

    /// A version that was saved without a picture, while the drive is away.
    private func versionAway() async throws -> PhotoEdit {
        let version = try await version()
        folium.simulateArchive(volume: nil)
        edit.close()
        export.open(version)
        for _ in 0..<500 where export.state != .away { try await Task.sleep(for: .milliseconds(20)) }
        try #require(export.state == .away)
        return version
    }

    private func until(_ holds: () -> Bool) async throws {
        for _ in 0..<1500 where !holds() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(holds())
    }

    /// The drive is back, and the window goes on asking as it always does.
    private func comeBack(_ isOver: () -> Bool) async throws {
        folium.simulateArchive(volume: "field")
        for _ in 0..<300 where !isOver() {
            edit.finishVersions()
            export.tend()
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(isOver())
    }

    @Test func anExportThatWaitsIsMadeByItselfAndOnce() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        #expect(export.waiting.map(\.fileName) == ["DSCF6070 Version 1.jpg"] && export.waits(version.id))
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is exported when the original is back.")
        await export.rest()
        #expect(names.isEmpty && export.waiting.count == 1)
        try await comeBack { export.waiting.isEmpty }
        #expect(names == ["DSCF6070 Version 1.jpg"])
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is in Prints.")
        await export.rest()
        #expect(names.count == 1)
    }

    @Test func whatIsTakenBackIsNotMadeLater() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        export.open(version)
        try await until { export.order != nil && export.state == .away }
        export.takeBack()
        try await until { export.state == .closed }
        #expect(export.waiting.isEmpty)
        try await comeBack { !edit.isFinishing && (try? folium.unfinishedEdits().isEmpty) == true }
        await export.rest()
        #expect(names.isEmpty)
    }

    @Test func aFolderThatIsGoneIsSaidOnceAndTheExportGoesOnWhenSomebodyAsks() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        folium.simulateExportFolder(path: folder, fault: .gone)
        let before = export.notice
        try await comeBack { export.notice != before }
        #expect(export.notice?.isTrouble == true && export.notice?.text.contains("still waits") == true)
        #expect(export.waits(version.id) && names.isEmpty)
        let said = export.notice
        await export.rest()
        #expect(export.notice == said, "it does not say so every second")
        folium.simulateExportFolder(path: folder, fault: nil)
        export.open(version)
        try await until { export.state == .ready && export.order != nil }
        export.exportNow()
        try await until { export.state == .closed }
        #expect(names == ["DSCF6070 Version 1.jpg"] && export.waiting.isEmpty)
    }

    @Test func theDialogOfAVersionThatWaitsDecidesItself() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        export.open(version)
        try await until { export.state == .away }
        folium.simulateArchive(volume: "field")
        try await until { export.state == .ready }
        await export.rest()
        #expect(names.isEmpty && export.waits(version.id), "nothing goes out behind the dialog")
        export.close()
        await export.rest()
        #expect(names == ["DSCF6070 Version 1.jpg"])
    }

    @Test func aFolderThatFoliumDoesNotWriteToIsRefusedAtOnce() async throws {
        let version = try await versionAway()
        folium.simulateExportFolder(path: folder, fault: .otherDisk)
        export.exportLater(version, to: folder)
        try await until { export.trouble != nil }
        #expect(export.state == .away && export.waiting.isEmpty)
        #expect(export.trouble?.contains("only to this Mac's own disk") == true)
    }

    @Test func closingTheDialogWhileTheFileIsMadeMakesNoSecondOne() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        export.open(version)
        folium.simulateArchive(volume: "field")
        try await until { export.state == .ready && export.order != nil }
        export.exportNow()
        export.close()
        for _ in 0..<20 { await export.rest() }
        try await until { !export.isWriting }
        #expect(names == ["DSCF6070 Version 1.jpg"])
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is in Prints.")
    }

    @Test func aFailedTryInTheDialogIsNotRepeatedBehindIt() async throws {
        let version = try await versionAway()
        export.exportLater(version, to: folder)
        try await until { export.state == .closed }
        folium.simulateExportFolder(path: folder, fault: .gone)
        export.open(version)
        folium.simulateArchive(volume: "field")
        try await until { export.state == .ready && export.order != nil }
        export.exportNow()
        try await until { export.trouble != nil }
        #expect(export.hasFailed && export.state == .ready)
        let before = export.notice
        export.close()
        await export.rest()
        #expect(export.notice == before && export.waits(version.id))
    }

    @Test func aFolderThatIsPickedWhileTheDriveComesBackCounts() async throws {
        let version = try await versionAway()
        folium.simulateArchive(volume: "field")
        try await until { export.state != .away }
        export.send(version, to: folder)
        try await until { export.state == .closed }
        #expect(names == ["DSCF6070 Version 1.jpg"])
    }
}

/// The installed app, where a service makes the file at a place that somebody picks (ADR 039, part two).
extension ExportModelTests {
    private func desk() -> (PretendSaver, ExportModel) {
        let saver = PretendSaver()
        folium.simulateExportFolder(path: PretendSaver.folder, fault: nil)
        return (saver, ExportModel(folium: folium, edit: edit, desk: saver.desk(), room: { .max }))
    }

    private func settle(_ export: ExportModel) async throws {
        try await until { !edit.isBusy && !export.isBusy }
    }

    @Test func aPlaceIsPickedForEachFile() async throws {
        let (saver, export) = desk()
        let version = try await version()
        export.open(version)
        try await settle(export)
        var kept = ""
        export.save(version, startingAt: PretendSaver.folder) { kept = $0 }
        #expect(export.state == .writing)
        try await until { export.state == .closed }
        #expect(Array(saver.files.keys) == ["DSCF6070 Version 1.jpg"] && kept == PretendSaver.folder)
        #expect(saver.starts == [PretendSaver.folder], "it begins where the last one went")
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is in Prints.")
        // The same name once more. Nothing is replaced, and no number is added behind anybody's back.
        let before = saver.files
        export.open(version)
        try await settle(export)
        export.save(version, startingAt: "/Users/you/gone") { _ in }
        try await until { export.trouble != nil }
        #expect(export.state == .ready && export.trouble?.contains("Nothing was replaced") == true && saver.files == before)
        #expect(saver.starts.last == "/Users/you", "the last folder is gone, and nothing else is there")
    }

    @Test(arguments: [(PretendSaver.Answer.full, "too little room"), (.moved, "no longer there"), (.broken, "never removes a file"),
                      (.silent, "Look in Prints before you export it again"), (.oddly, "Choose a plainer name")])
    func whatGoesWrongIsSaid(_ answer: PretendSaver.Answer, _ words: String) async throws {
        let (saver, export) = desk()
        let version = try await version()
        export.open(version)
        try await settle(export)
        saver.will(answer)
        export.save(version, startingAt: "") { _ in }
        try await until { export.trouble != nil }
        #expect(export.state == .ready && export.trouble?.contains(words) == true && saver.files.isEmpty)
        #expect(!export.isWriting && !export.isPlacing)
    }

    @Test func closingTheDialogClosesTheWindowOfMacOS() async throws {
        let (saver, export) = desk()
        let version = try await version()
        export.open(version)
        try await settle(export)
        saver.will(.waits)
        export.save(version, startingAt: "") { _ in }
        try await until { export.isPlacing }
        #expect(!export.isWriting, "whoever quits does not wait for a window")
        export.close()
        try await until { !export.isPlacing }
        #expect(export.state == .closed && export.notice == nil && saver.files.isEmpty)
        // The same before that window is there.
        export.open(version)
        try await settle(export)
        export.save(version, startingAt: "") { _ in }
        export.close()
        try await until { !export.isSaving }
        #expect(saver.starts.count == 1 && export.notice == nil, "no window opens for a dialog that is gone")
        // And the next one works.
        saver.will(.picks)
        export.open(version)
        try await settle(export)
        export.save(version, startingAt: "") { _ in }
        try await until { export.state == .closed }
        #expect(saver.files.count == 1)
    }

    @Test func anExportThatWaitedIsSaidWhenItIsReadyAndNeverMadeByItself() async throws {
        let (saver, export) = desk()
        let version = try await version()
        edit.close()
        folium.simulateArchive(volume: nil)
        export.open(version)
        try await until { export.state == .away }
        export.saveLater(version)
        try await until { export.state == .closed }
        #expect(export.waiting.map(\.folder) == [nil] && export.notice?.text == "Folium says when DSCF6070 Version 1.jpg is ready, once the original is back.")
        await export.rest()
        #expect(export.notice?.text.contains("is ready. See") == false)
        folium.simulateArchive(volume: "field")
        edit.finishVersions()
        try await until { (try? folium.planExport(edit: version.id).isFinished) == true }
        await export.rest()
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is ready. See File, Exports That Wait.")
        #expect(saver.starts.isEmpty && export.waits(version.id))
        // It stops in the middle, and the list says so.
        export.open(version)
        try await until { export.state == .ready }
        saver.will(.silent)
        export.save(version, startingAt: "") { _ in }
        try await until { export.trouble != nil }
        #expect(export.order?.begun == "DSCF6070 Version 1.jpg")
        // Another try that makes nothing says no more about the first one.
        saver.will(.full)
        export.save(version, startingAt: "") { _ in }
        try await until { export.trouble?.contains("too little room") == true }
        #expect(export.order?.begun == "DSCF6070 Version 1.jpg" && export.order?.isPaused == true)
        saver.will(.picks)
        export.save(version, startingAt: "") { _ in }
        try await until { export.state == .closed }
        #expect(export.waiting.isEmpty && saver.files.count == 1)
    }
}
