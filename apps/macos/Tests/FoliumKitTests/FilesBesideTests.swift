import FoliumBindings
import Foundation
@testable import FoliumKit
import Testing

/// The two files of a photo side by side, with the real helper.
@MainActor
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
struct FilesBesideTests {
    let library: LibraryModel
    let edit: EditModel
    var folium: Folium { library.folium }

    init() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateRawPair()
        folium.simulateArchive(volume: "field")
        library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanAndRead()
        await library.look(at: 0..<library.total)
        edit = EditModel(folium: folium, helper: helper) { Data("\($0.width)".utf8) }
    }

    private func beside(_ name: String) async throws -> FilesBeside? {
        let photo = try #require((0..<library.total).compactMap { library.item(at: $0) }.first { $0.name == name }).capture
        return await edit.filesBeside(of: photo)
    }

    @Test func bothFilesAreDevelopedWithAllTheirPixelsAndWithoutChanges() async throws {
        let beside = try #require(await beside("DSCF6080.DNG"))
        // A version of the RAW file does not come along.
        let bright = NewPhotoEdit(format: 1, adjustments: #"{"exposure":150}"#, instructions: "", release: "", isPlain: false)
        await edit.develop(beside)
        let before = beside.sides[0].shown?.picture.pixels
        _ = try folium.storeEdit(asset: beside.sides[0].file.asset, state: bright)
        let again = try #require(await self.beside("DSCF6080.DNG"))
        await edit.develop(again)
        #expect(again.sides.map(\.file.name) == ["DSCF6080.DNG", "DSCF6080.JPG"])
        #expect(again.sides.allSatisfy { $0.shown?.isWhole == true && $0.trouble == nil })
        #expect(again.sides[0].shown?.picture.pixels == before && before != nil)
        #expect(again.sides[1].shown?.picture.width == 1200)
        #expect(again.sides[0].words == "RAW, as Folium develops it · 360 × 240 pixels · without your changes")
        #expect(again.sides[1].words == "As the file is · 1200 × 800 pixels", "\(again.sides[1].words)")
        #expect(!again.isBusy && edit.lent == 0)
        #expect(folium.simulatedTrace() == "[]")
    }

    @Test func aFileThatCannotBeDevelopedLeavesTheOther() async throws {
        let beside = try #require(await beside("DSCF6068.RAF"))
        await edit.develop(beside)
        #expect(beside.sides[0].shown == nil && beside.sides[0].trouble?.contains("cannot be developed") == true)
        #expect(beside.sides[1].shown?.isWhole == true)
    }

    @Test func aPhotoWithOneFileHasNothingBesideIt() async throws {
        #expect(try await beside("DSCF6070.JPG") == nil)
    }

    @Test func itWaitsForTheDriveAndEndsWhenItIsClosed() async throws {
        folium.simulateArchive(volume: nil)
        let beside = try #require(await beside("DSCF6080.DNG"))
        let work = Task { await edit.develop(beside) }
        try await until { beside.sides.allSatisfy { $0.trouble?.contains("Connect the archive drive") == true } && !beside.isBusy }
        folium.simulateArchive(volume: "field")
        try await until { beside.sides.allSatisfy { $0.shown?.isWhole == true && $0.trouble == nil } }
        await work.value

        folium.simulateArchive(volume: nil)
        let left = try #require(await self.beside("DSCF6080.DNG"))
        let closed = Task { await edit.develop(left) }
        try await until { !left.isBusy }
        closed.cancel()
        await closed.value
        #expect(edit.lent == 0)
    }

    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<1000 where !isTrue() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(isTrue())
    }
}
