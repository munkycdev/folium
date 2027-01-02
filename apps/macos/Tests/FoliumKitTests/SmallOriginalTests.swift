import Foundation
import FoliumBindings
@testable import FoliumKit
import Testing

/// Editing while the drive is away (ADR 038), without a window and with the real helper.
@MainActor
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
struct SmallOriginalTests {
    let bench: EditModelTests
    var edit: EditModel { bench.edit }
    var folium: Folium { bench.folium }
    var photo: Int64 { bench.photo }

    init() async throws {
        bench = try await EditModelTests()
        edit.pause = .milliseconds(50)
    }

    private func until(_ what: String, _ isSo: @MainActor () -> Bool) async throws {
        for _ in 0..<1000 where !isSo() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isSo(), "\(what)")
    }

    private func asset() throws -> Int64 { try #require(folium.filesToEdit(capture: photo).first).asset }

    private func small() throws -> Data? { try folium.smallOriginal(asset: asset(), release: Darkroom.release) }

    /// Opens the photo once with its drive, so that it has a small original, and then without.
    private func openSmall() async throws {
        try await bench.open()
        try await until("it gets a small original") { (try? small()) != nil }
        edit.close()
        try await bench.settle()
        folium.simulateArchive(volume: nil)
        try await bench.open()
        #expect(edit.state == .ready && edit.isSmall && !edit.originalIsHere)
    }

    @Test func aPhotoIsEditedWithoutItsDriveAndFinishedWithIt() async throws {
        try await openSmall()
        let plain = bench.brightness(edit.after)
        edit.change { $0.exposure = 100 }
        try await bench.settle()
        #expect(bench.brightness(edit.after) > plain + 10)
        #expect(!edit.canLookClose, "it has too few pixels")
        edit.save()
        try await bench.settle()
        let version = try #require(edit.versions.first)
        let words = version.state.instructions
        #expect(await edit.finishNow(version) == .away)
        edit.choose(version, for: photo)
        try await bench.settle()
        #expect(edit.notice?.text == "Version selected. Its picture for the Catalog is finished when the original is back.")
        edit.toggleClose()
        #expect(!edit.zoom.isOn && edit.notice?.text == "The actual size needs the original.")
        edit.close()
        try await bench.settle()
        #expect(edit.hasUnfinished, "no small picture passes for a finished one")

        try await bench.open()
        folium.simulateArchive(volume: "field")
        try await until("it says that the original is here") { edit.originalIsHere }
        #expect(edit.isSmall && edit.values.exposure == 100, "nothing changes under the hand")
        await edit.changeToOriginal()
        try await bench.settle()
        #expect(edit.state == .ready && !edit.isSmall && edit.values.exposure == 100 && edit.canLookClose)
        edit.change { $0.exposure = 0 }
        edit.change { $0.exposure = 100 }
        try await bench.settle()
        #expect(try folium.editDraft(asset: asset()).edit?.state.instructions == words, "the same words")
        #expect(await edit.finishNow(version) == .done)
    }

    @Test func anExportChangesToTheOriginalIfItIsBack() async throws {
        try await openSmall()
        edit.change { $0.contrast = 30 }
        edit.save()
        try await bench.settle()
        let version = try #require(edit.versions.first)
        folium.simulateArchive(volume: "field")
        try await until("the original is here") { edit.originalIsHere }
        #expect(await edit.finishNow(version) == .done)
        #expect(!edit.isSmall && edit.values.contrast == 30)
    }

    @Test func oneThatCannotBeOpenedIsAsIfThereWereNone() async throws {
        try await openSmall()
        edit.close()
        try await bench.settle()
        try folium.keepSmallOriginal(asset: asset(), release: Darkroom.release, small: Data("damaged".utf8), free: 1 << 40)
        try await bench.open()
        #expect(edit.state == .away && !edit.isSmall)
        folium.simulateArchive(volume: "field")
        try await until("the photo opens by itself") { edit.state == .ready }
        #expect(!edit.isSmall)
        // And it is made anew.
        try await until("a good one") { ((try? small())?.count ?? 0) > 100 }
    }

    /// Nobody gets the JPEG for the RAW file without being told.
    @Test func theOtherFileIsOfferedAndNotTaken() async throws {
        await edit.open(bench.pair)
        try await bench.settle()
        let (raws, others) = (edit.files.filter(\.isRaw), edit.files.filter { !$0.isRaw })
        let (raw, other) = (try #require(raws.first), try #require(others.first))
        await edit.open(bench.pair, file: other.asset)
        try await bench.settle()
        try await until("the JPEG has one") { (try? folium.smallOriginals(capture: bench.pair, release: Darkroom.release)) == [other.asset] }
        await edit.open(bench.pair, file: raw.asset)
        try await bench.settle()
        folium.simulateArchive(volume: nil)
        await edit.again()
        try await bench.settle()
        #expect(edit.state == .away && edit.file?.asset == raw.asset && edit.otherFile?.asset == other.asset)
        await edit.open(bench.pair, file: other.asset)
        try await bench.settle()
        #expect(edit.state == .ready && edit.isSmall && edit.smallNote == "The drive is away. You are editing a smaller copy.")
    }

    /// The page may have another photo by the time the helper is asked.
    @Test func aSmallOriginalIsOnlyMadeOfThePhotoThatIsMeant() async throws {
        guard case .read(let bytes) = try folium.readToEdit(capture: photo, asset: asset()) else { throw DarkroomError.interrupted }
        let darkroom = Darkroom(try #require(helper))
        let first = try await darkroom.open(bytes, isRaw: false)
        let second = try await darkroom.open(bytes, isRaw: false)
        await #expect(throws: DarkroomError.interrupted) { try await darkroom.shrink(first) }
        #expect(try await darkroom.shrink(second).count > 100)
        await darkroom.close()
    }

    @Test func aDriveThatLeavesMeanwhileCostsNoPhotoItsTurn() async throws {
        _ = try folium.markPhotos(captures: [photo], mark: .rating(stars: 5))
        var choices = 0
        edit.whenChosen = {
            choices += 1
            if choices == 1 { folium.simulateArchive(volume: nil) }
        }
        let work = Task { await edit.keepMakingSmallOriginals { true } }
        defer { work.cancel() }
        try await until("it has tried") { choices == 1 && edit.filling == nil }
        #expect(try small() == nil)
        folium.simulateArchive(volume: "field")
        try await until("it is made") { (try? small()) != nil }
    }

    @Test func thoseThatMatterGetOneInTheBackground() async throws {
        #expect(try small() == nil)
        _ = try folium.markPhotos(captures: [photo], mark: .rating(stars: 5))
        var isFree = false
        let work = Task { await edit.keepMakingSmallOriginals { isFree } }
        defer { work.cancel() }
        try await Task.sleep(for: .milliseconds(400))
        #expect(try small() == nil, "the Mac has better things to do")
        isFree = true
        try await until("it is made") { (try? small()) != nil }
        // It can be edited now, and was never open.
        folium.simulateArchive(volume: nil)
        try await bench.open()
        #expect(edit.state == .ready && edit.isSmall)
    }
}
