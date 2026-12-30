import FoliumBindings
import Foundation
@testable import FoliumKit
import Testing

/// RAW files with only a small picture inside, with the real helper.
@MainActor
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
struct SharpeningTests {
    let library: LibraryModel
    let edit: EditModel
    let soft: Int64
    var folium: Folium { library.folium }

    init() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateSoftRaw()
        folium.simulateArchive(volume: "field")
        library = LibraryModel(folium: folium, shrink: { $0 }, enlarge: { $0 })
        await library.scanAndRead()
        try folium.simulateOnlyInside()
        await library.look(at: 0..<library.total)
        edit = EditModel(folium: folium, helper: helper, room: { 1 << 40 }) { Self.jpeg($0.width, $0.height) }
        soft = try Self.photo("DSCF6074.DNG", in: library)
    }

    private static func photo(_ name: String, in library: LibraryModel) throws -> Int64 {
        for index in 0..<library.total {
            if let item = library.item(at: index), item.name == name { return item.capture }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    /// The beginning of a JPEG, which says its size.
    private nonisolated static func jpeg(_ width: Int, _ height: Int) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, UInt8(height >> 8), UInt8(height & 255), UInt8(width >> 8), UInt8(width & 255), 1, 1, 0x11, 0])
    }

    @Test func theSharpPictureIsKeptInPlaceOfTheSmallOne() async throws {
        #expect(await !edit.isSoft(soft), "the picture of the camera comes first")
        let first = try #require(await library.largePicture(soft)).data
        #expect(await edit.isSoft(soft))
        #expect(await edit.sharpen(soft))
        folium.simulateArchive(volume: nil)
        let kept = try #require(await library.largePicture(soft))
        #expect(kept.data == Self.jpeg(360, 240) && kept.data != first && !kept.isSmall)
        #expect(await !edit.isSoft(soft), "nobody waits for it twice")
        #expect(edit.lent == 0 && folium.simulatedTrace() == "[]")
    }

    @Test func everyPixelIsDevelopedForTheActualSize() async throws {
        #expect(await edit.canDevelop(soft, named: "DSCF6074.DNG"))
        #expect(await edit.everyPixel(soft, named: "DSCF6074.DNG")?.width == 360)
        #expect(await !edit.canDevelop(soft, named: "DSCF6074.JPG"))
        folium.simulateArchive(volume: nil)
        #expect(await !edit.canDevelop(soft, named: "DSCF6074.DNG"), "its drive is away")
    }

    @Test func aFileThatCannotBeDevelopedKeepsItsPictureAndIsNotTriedAgain() async throws {
        let photo = try Self.photo("DSCF6066.RAF", in: library)
        let before = try #require(await library.largePicture(photo))
        #expect(await edit.isSoft(photo))
        #expect(await !edit.sharpen(photo))
        #expect(await library.largePicture(photo) == before)
        #expect(await !edit.isSoft(photo))
    }

    /// A version that is chosen and not finished yet, as when somebody has just left Edit.
    private func chooseVersion() async throws {
        await edit.open(soft)
        for _ in 0..<500 where edit.state != .ready || edit.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        edit.change { $0.exposure = 90 }
        edit.save()
        for _ in 0..<500 where edit.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        let version = try #require(try folium.unfinishedEdits().first)
        edit.choose(version, for: soft)
        for _ in 0..<500 where edit.isBusy { try await Task.sleep(for: .milliseconds(10)) }
        folium.simulateSlowDriveReads(milliseconds: 300)
        edit.close()
        for _ in 0..<500 where !edit.isFinishing { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func aChosenVersionIsFinishedFirstAndNothingIsDevelopedInItsPlace() async throws {
        _ = await library.largePicture(soft)
        try await chooseVersion()
        #expect(edit.isFinishing)
        #expect(await edit.showsOriginal(soft))
        #expect(await !edit.sharpen(soft), "the version takes the place of the small picture")
        #expect(!edit.hasUnfinished)
        #expect(await !edit.showsOriginal(soft), "no pixels of the original stand for it any more")
        #expect(await !edit.isSoft(soft))
    }

    @Test func theActualSizeWaitsForAChosenVersionToo() async throws {
        _ = await library.largePicture(soft)
        try await chooseVersion()
        #expect(await edit.everyPixel(soft, named: "DSCF6074.DNG") == nil)
        #expect(await !edit.showsOriginal(soft))
    }

    @Test func nothingLargeStaysInMemory() async throws {
        #expect(await edit.everyPixel(soft, named: "DSCF6074.DNG") != nil)
        #expect(edit.sharpening == nil)
    }

    @Test func whoeverGoesOnStopsItAndNothingIsLost() async throws {
        _ = await library.largePicture(soft)
        folium.simulateSlowDriveReads(milliseconds: 300)
        let left = Task { await edit.sharpen(soft) }
        while edit.lent == 0 { try await Task.sleep(for: .milliseconds(5)) }
        // Compare asks for two at once, and only one is developed at a time.
        let waits = Task { await edit.sharpen(soft) }
        left.cancel()
        #expect(await !left.value)
        #expect(await waits.value)
        #expect(edit.lent == 0)
        #expect(await library.largePicture(soft)?.data == Self.jpeg(360, 240))
    }
}
