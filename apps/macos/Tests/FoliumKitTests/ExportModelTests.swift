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
    var folium: Folium { library.folium }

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
        edit = EditModel(folium: folium, helper: helper, changes: library.changes, room: { .max }) { _ in Self.jpeg }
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
        export.export(to: folder)
        try await settle()
        #expect(export.state == .closed && names == ["DSCF6070 Version 1.jpg"])
        #expect(export.notice?.text == "DSCF6070 Version 1.jpg is in Prints.")
        export.open(version)
        try await settle()
        export.export(to: folder)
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
        export.export(to: folder)
        #expect(export.state == .away && names.isEmpty, "there is nothing to write yet")
        folium.simulateArchive(volume: "field")
        for _ in 0..<1500 where export.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        #expect(export.state == .ready)
    }

    @Test func whatGoesWrongStaysOnTheScreenUntilItWorks() async throws {
        export.open(try await version())
        try await settle()
        for (fault, words) in [(SimulatedFault.gone, "no longer there"), (.full, "DSCF6070 Version 1.jpg is not complete"),
                               (.changed, "DSCF6070 Version 1 2.jpg is not complete")] {
            folium.simulateExportFolder(path: folder, fault: fault)
            export.export(to: folder)
            try await settle()
            #expect(export.state == .ready && export.trouble?.contains(words) == true, "\(export.trouble ?? "")")
        }
        export.export(to: "/nothing/of/the/kind")
        try await settle()
        #expect(export.trouble?.contains("no longer there") == true)
        folium.simulateExportFolder(path: folder, fault: nil)
        export.export(to: folder)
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
        export.export(to: folder)
        export.close()
        for _ in 0..<500 where export.notice == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(names.count == 1 && export.state == .closed, "what was begun is finished, and said")
    }

    /// The one test that makes a real file, in a new folder of its own for temporary things.
    @Test func aRealFolderGetsANewFileAndKeepsTheOthers() async throws {
        let place = FileManager.default.temporaryDirectory.path
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: place))
        export.open(try await version())
        try await settle()
        export.export(to: place)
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
}
