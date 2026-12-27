import Foundation
@testable import FoliumKit
import Testing

/// The Edit page without a window, with the real helper.
@MainActor
@Suite(.enabled(if: helper != nil, "NOT VERIFIED: the helper was not built"))
struct EditModelTests {
    let library: LibraryModel
    let edit: EditModel
    let disk = Disk()
    var folium: Folium { library.folium }
    /// A photo that is only a JPEG, and one with a RAW file that nobody can develop.
    let photo: Int64
    let pair: Int64

    init() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let library = LibraryModel(folium: folium, shrink: { $0 })
        self.library = library
        await library.scanAndRead()
        await library.look(at: 0..<library.total)
        let photos = (0..<library.total).compactMap { library.item(at: $0) }
        photo = try #require(photos.first { $0.name == "DSCF6070.JPG" }).capture
        pair = try #require(photos.first { $0.hasRaw && $0.hasImage }).capture
        edit = EditModel(folium: folium, helper: helper, changes: library.changes, room: { [disk] in disk.room }) { Data("\($0.width)x\($0.height)".utf8) }
        edit.side = 200
    }

    /// The disk of the catalog.
    final class Disk: @unchecked Sendable { var room: UInt64 = .max }

    private func settle() async throws {
        for _ in 0..<3000 {
            guard edit.isBusy || edit.isFinishing else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("it never comes to rest")
    }

    private func open(_ photo: Int64? = nil, file: Int64? = nil) async throws {
        await edit.open(photo ?? self.photo, file: file)
        try await settle()
    }

    private func brightness(_ shown: EditModel.Shown?) -> Double {
        guard let pixels = shown?.picture.pixels, !pixels.isEmpty else { return -1 }
        return pixels.reduce(0) { $0 + Double($1) } / Double(pixels.count)
    }

    @Test func aSliderChangesThePictureAndIsStoredWhenItIsLetGo() async throws {
        try await open()
        #expect(edit.state == .ready && edit.file?.name == "DSCF6070.JPG" && edit.values.isPlain)
        #expect(edit.looks.count == Preset.all.count && edit.look == 0)
        let plain = brightness(edit.after)
        #expect(brightness(edit.before) == plain)
        for value in stride(from: 10, through: 120, by: 10) { edit.move(.exposure, to: value) }
        #expect(edit.values.exposure == 120)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit == nil, "it is not stored while it moves")
        edit.letGo()
        try await settle()
        #expect(edit.after?.set.exposure == 120 && edit.after?.isExact == true)
        #expect(brightness(edit.after) > plain + 10 && brightness(edit.before) == plain)
        let stored = try #require(try folium.editDraft(asset: edit.file!.asset).edit)
        #expect(Adjustments(format: stored.state.format, text: stored.state.adjustments)?.exposure == 120)
        #expect(edit.canUndo && !edit.canRedo)

        edit.undo()
        try await settle()
        #expect(edit.values.isPlain && !edit.canUndo && edit.canRedo && brightness(edit.after) == plain)
        edit.redo()
        try await settle()
        #expect(edit.values.exposure == 120 && !edit.canRedo)
    }

    /// Whoever is faster than the catalog gets what was done last, on the page and in the catalog.
    @Test func whatWasDoneLastCountsHoweverFast() async throws {
        try await open()
        edit.change { $0.contrast = 30 }
        edit.undo()
        edit.apply(Preset.all[4])
        try await settle()
        #expect(edit.look == 4)
        let stored = try #require(try folium.editDraft(asset: edit.file!.asset).edit)
        #expect(stored.state.adjustments == Preset.all[4].set.text)
        edit.undo()
        edit.undo()
        edit.redo()
        try await settle()
        #expect(edit.look == 4 && edit.canUndo && !edit.canRedo)
    }

    @Test func aPresetLeavesTheCropAndResetTakesBothBack() async throws {
        try await open()
        edit.stage = .before
        edit.change { $0.ratio = .square }
        edit.apply(Preset.all[2])
        try await settle()
        #expect(edit.stage == .after, "whoever changes something wants to see it")
        #expect(edit.values.ratio == .square && edit.values.temperature == 24)
        let (after, before) = (try #require(edit.after?.picture), try #require(edit.before?.picture))
        #expect(after.width == after.height && (before.width, before.height) == (after.width, after.height))
        edit.reset()
        try await settle()
        #expect(edit.values.isPlain)
        edit.undo()
        try await settle()
        #expect(edit.values.ratio == .square && edit.look == 2)
    }

    @Test func whatIsLeftEarlyIsKeptAndTheOtherPhotoStartsPlain() async throws {
        try await open()
        edit.move(.exposure, to: 90)
        // The slider is still held.
        try await open(pair, file: try folium.filesToEdit(capture: pair).first { !$0.isRaw }?.asset)
        #expect(edit.state == .ready && edit.values.isPlain && !edit.canUndo)
        for _ in 0..<5 {
            async let first: Void = edit.open(photo)
            async let second: Void = edit.open(pair)
            _ = await (first, second)
        }
        try await open()
        #expect(edit.photo == photo && edit.values.exposure == 90 && edit.canUndo)
        #expect(edit.after?.set.exposure == 90)
    }

    @Test func aVersionIsSavedOnceAndOpensAgain() async throws {
        try await open()
        edit.save()
        try await settle()
        #expect(edit.versions.isEmpty && edit.notice?.text.hasPrefix("Original preserved") == true)
        edit.move(.exposure, to: 90)
        edit.save()
        try await settle()
        #expect(edit.versions.map(\.name) == ["Version 1"] && edit.notice?.text == "Version 1 is saved.")
        #expect(edit.version == edit.versions[0].id && edit.chosen == nil, "the Catalog stays as it is")
        edit.save()
        try await settle()
        #expect(edit.versions.count == 1 && edit.notice?.text == "This version is already saved.")

        edit.reset()
        try await settle()
        #expect(edit.version == nil && edit.values.isPlain)
        edit.open(edit.versions[0])
        try await settle()
        #expect(edit.version == edit.versions[0].id && edit.values.exposure == 90)
        edit.undo()
        try await settle()
        #expect(edit.values.isPlain)

        edit.change { $0.tint = 9 }
        edit.save()
        try await settle()
        #expect(edit.versions.map(\.name) == ["Version 1", "Version 2"])
        edit.changeName(of: edit.versions[0], to: "Version 3")
        edit.putAway(edit.versions[1])
        try await settle()
        #expect(edit.versions.map(\.name) == ["Version 3"] && edit.values.tint == 9)
        edit.save()
        try await settle()
        #expect(edit.versions.map(\.name) == ["Version 3", "Version 2"])
    }

    @Test func theCatalogShowsAChosenVersionOnceEditIsClosed() async throws {
        try await open()
        edit.change { ($0.exposure, $0.ratio) = (90, .square) }
        edit.save()
        try await settle()
        let version = try #require(edit.versions.first)
        edit.choose(version, for: photo)
        try await settle()
        #expect(edit.chosen == version.id && edit.notice?.text.hasSuffix("finished when Edit closes.") == true)
        #expect(await edit.choice(for: photo) == .init(name: "Version 1", remark: "This is the original. Version 1 is not finished yet."))
        edit.putAway(version)
        try await settle()
        #expect(edit.versions.count == 1, "what the Catalog shows stays on the list")

        edit.close()
        try await settle()
        #expect(edit.state == .closed && !edit.hasUnfinished)
        #expect(await edit.choice(for: photo) == .init(name: "Version 1", remark: nil))
        let kept = String(decoding: try #require(try folium.shownEdit(capture: photo)).jpeg, as: UTF8.self)
        let sides = kept.split(separator: "x")
        #expect(sides.count == 2 && sides[0] == sides[1], "\(kept)")
        let listed = await edit.list(photo)
        #expect(listed.versions.map(\.name) == ["Version 1"] && listed.chosen == version.id)
        edit.choose(nil, for: photo)
        try await settle()
        #expect(edit.notice?.text == "Original selected.")
        #expect(await edit.choice(for: photo) == nil)
        #expect(try folium.shownEdit(capture: photo) == nil)
    }

    @Test func aVersionWaitsForItsDrive() async throws {
        try await open()
        edit.change { $0.exposure = 90 }
        edit.save()
        try await settle()
        folium.simulateArchive(volume: nil)
        edit.close()
        try await settle()
        #expect(edit.hasUnfinished)
        edit.finishVersions()
        #expect(!edit.isFinishing, "it does not ask all the time")
        folium.simulateArchive(volume: "field")
        try await Task.sleep(for: .seconds(2.1))
        edit.finishVersions()
        try await settle()
        #expect(!edit.hasUnfinished)
    }

    @Test func withoutItsDriveAPhotoWaitsAndOpensByItself() async throws {
        folium.simulateArchive(volume: nil)
        await edit.open(photo)
        for _ in 0..<200 where edit.state != .away { try await Task.sleep(for: .milliseconds(10)) }
        #expect(edit.state == .away && edit.file?.name == "DSCF6070.JPG" && !edit.isBusy)
        edit.move(.exposure, to: 50)
        #expect(edit.values.isPlain)
        folium.simulateArchive(volume: "field")
        for _ in 0..<200 where edit.state == .away { try await Task.sleep(for: .milliseconds(10)) }
        try await settle()
        #expect(edit.state == .ready)
        // Once it is open it needs the drive no more.
        folium.simulateArchive(volume: nil)
        edit.change { $0.exposure = 50 }
        try await settle()
        #expect(edit.state == .ready && edit.canUndo && edit.after?.set.exposure == 50)
    }

    @Test func aRawFileThatCannotBeDevelopedIsSaid() async throws {
        try await open(pair)
        #expect(edit.state == .unreadable && edit.file?.isRaw == true && edit.files.count == 2)
        edit.change { $0.exposure = 50 }
        #expect(edit.values.isPlain && !edit.canUndo)
        try await open(pair, file: edit.files[1].asset)
        #expect(edit.state == .ready && edit.file?.isRaw == false)
    }

    @Test func whatWasSetIsKeptWhenTheHelperGivesUp() async throws {
        try await open()
        edit.change { $0.exposure = 90 }
        try await settle()
        await edit.simulate(.stop)
        edit.change { $0.shadows = 40 }
        try await settle()
        #expect(edit.state == .ready && edit.values.shadows == 40, "once it starts again")
        await edit.simulate(.broken)
        edit.move(.contrast, to: 20)
        for _ in 0..<500 where edit.state != .stopped { try await Task.sleep(for: .milliseconds(10)) }
        edit.move(.contrast, to: 25)
        edit.letGo()
        #expect(edit.state == .stopped && !edit.canUndo)
        // Another photo and back.
        await edit.simulate(.repaired)
        try await open(pair)
        try await open()
        #expect(edit.state == .ready && edit.values.contrast == 25 && edit.values.exposure == 90)
        let stored = try #require(try folium.editDraft(asset: edit.file!.asset).edit)
        #expect(stored.state.adjustments == edit.values.text)
    }

    @Test func aSliderThatIsStillHeldDoesNothingToTheNextPhoto() async throws {
        try await open()
        let page = edit.generation
        edit.move(.exposure, to: 90, on: page)
        let first = try #require(edit.file).asset
        try await open(pair, file: folium.filesToEdit(capture: pair)[1].asset)
        #expect(edit.state == .ready)
        edit.move(.exposure, to: 95, on: page)
        edit.letGo(on: page)
        try await settle()
        #expect(edit.values.isPlain && !edit.isMoving)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit == nil)
        #expect(try folium.editDraft(asset: first).edit?.state.adjustments.contains("\"exposure\":90") == true)
    }

    @Test func aChangeThatCouldNotBeStoredNeverComesBackOverANewerOne() async throws {
        try await open()
        try folium.simulateFullDisk(isFull: true)
        edit.change { $0.exposure = 91 }
        try await settle()
        #expect(edit.notice?.isTrouble == true && edit.values.exposure == 91)
        try folium.simulateFullDisk(isFull: false)
        // Saving a version stores it now.
        edit.save()
        try await settle()
        #expect(edit.versions.count == 1 && edit.versions.first?.state.adjustments == edit.values.text)
        try folium.simulateFullDisk(isFull: true)
        edit.change { $0.exposure = 92 }
        try await settle()
        try folium.simulateFullDisk(isFull: false)
        edit.change { $0.exposure = 10 }
        try await settle()
        try await open(pair)
        try await open()
        #expect(edit.values.exposure == 10)
        // One that was left with Undo stays behind.
        try folium.simulateFullDisk(isFull: true)
        edit.change { $0.exposure = 93 }
        try await settle()
        try folium.simulateFullDisk(isFull: false)
        edit.undo()
        try await settle()
        let shown = edit.values
        edit.save()
        try await settle()
        #expect(edit.values == shown && shown.exposure == 10)
        #expect(edit.versions.allSatisfy { !$0.state.adjustments.contains("\"exposure\":93") })
    }

    @Test func whatIsHeldIsStoredBeforeFoliumQuits() async throws {
        try await open()
        #expect(!edit.hasToStore)
        edit.move(.exposure, to: 90)
        #expect(edit.hasToStore)
        await edit.storeBeforeQuit()
        #expect(!edit.hasToStore)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit?.state.adjustments == edit.values.text)
        // What failed before gets another try.
        try folium.simulateFullDisk(isFull: true)
        edit.change { $0.exposure = 40 }
        try await settle()
        #expect(edit.hasToStore)
        try folium.simulateFullDisk(isFull: false)
        await edit.storeBeforeQuit()
        #expect(!edit.hasToStore)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit?.state.adjustments == edit.values.text)
    }

    @Test func undoGoesRoundWhatTheHandHoldsAndAVersionOpensOnce() async throws {
        try await open()
        edit.change { $0.exposure = 90 }
        edit.save()
        try await settle()
        edit.undo()
        edit.move(.contrast, to: 20)
        try await settle()
        #expect((edit.values.exposure, edit.values.contrast) == (0, 20))
        edit.letGo()
        try await settle()
        for _ in 0..<2 { edit.open(edit.versions[0]) }
        try await settle()
        #expect(edit.values.exposure == 90 && edit.version == edit.versions[0].id)
        edit.undo()
        try await settle()
        #expect((edit.values.exposure, edit.values.contrast) == (0, 20), "one step for a double click")
    }

    @Test func aChoiceAndWhatWasPutAwayCanBeTakenBack() async throws {
        try await open()
        let last = LastChange(library: library, albums: AlbumsModel(folium: folium, changes: library.changes))
        edit.change { $0.exposure = 90 }
        edit.save()
        try await settle()
        edit.choose(edit.versions[0], for: photo)
        try await settle()
        #expect(edit.chosen == edit.versions[0].id && library.changes.last?.id == edit.notice?.change)
        await last.takeBack()
        edit.readAgain()
        try await settle()
        #expect(edit.chosen == nil)
        #expect(try folium.preferredEdit(capture: photo) == nil)
        edit.putAway(edit.versions[0])
        try await settle()
        #expect(edit.versions.isEmpty)
        await last.takeBack()
        edit.readAgain()
        try await settle()
        #expect(edit.versions.map(\.name) == ["Version 1"])
    }

    @Test func beforeAndAfterLieOverEachOtherOnlyInTheSameShape() async throws {
        try await open()
        edit.stage = .split
        try await settle()
        #expect(edit.halves != nil)
        edit.change { $0.ratio = .square }
        for _ in 0..<2000 where edit.isBusy {
            if let halves = edit.halves {
                #expect(halves.before.picture.width == halves.after.picture.width
                    && halves.before.picture.height == halves.after.picture.height)
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(edit.halves?.before.set.ratio == .square)
    }

    @Test func aStepThatStopsTheHelperCanBeLeftOut() async throws {
        try await open()
        edit.change { $0.exposure = 90 }
        try await settle()
        await edit.simulate(.broken)
        edit.change { $0.contrast = 20 }
        for _ in 0..<500 where edit.state != .stopped { try await Task.sleep(for: .milliseconds(10)) }
        try await settle()
        #expect(edit.canGoBack)
        await edit.simulate(.repaired)
        await edit.goBack()
        try await settle()
        #expect(edit.state == .ready && (edit.values.exposure, edit.values.contrast) == (90, 0))
        // The same while a slider is held.
        await edit.simulate(.broken)
        edit.move(.contrast, to: 20)
        for _ in 0..<500 where edit.state != .stopped { try await Task.sleep(for: .milliseconds(10)) }
        edit.move(.contrast, to: 30)
        await edit.simulate(.repaired)
        await edit.goBack()
        try await settle()
        #expect(edit.state == .ready && (edit.values.exposure, edit.values.contrast) == (90, 0))
        #expect(try folium.editDraft(asset: edit.file!.asset).edit?.state.adjustments == edit.values.text)
    }

    @Test func withoutRoomAVersionWaitsAndThatIsSaid() async throws {
        disk.room = 5_000_000
        edit.finishVersions()
        try await settle()
        #expect(edit.notice == nil, "nothing waits for room")
        try await open()
        edit.change { $0.exposure = 90 }
        edit.save()
        edit.close()
        try await settle()
        #expect(edit.hasUnfinished && edit.notice?.text.contains("too little room") == true)
        disk.room = .max
        try await Task.sleep(for: .seconds(2.1))
        edit.finishVersions()
        try await settle()
        #expect(!edit.hasUnfinished)
    }

    @Test func aPhotoThatLeavesTheViewStaysSelectedWhileItIsEdited() async throws {
        let index = try #require((0..<library.total).first { library.item(at: $0)?.capture == photo })
        library.select(index)
        await library.holdOn(true)
        await library.show(.unrated)
        library.select(capture: photo)
        await library.reload()
        let place = try #require(library.selectedIndex)
        let next = try #require(library.item(at: place + 1)).capture
        await library.rate(5)
        #expect(library.selection == photo && library.selectedIndex == nil && library.leftAt == place)
        await library.reload()
        #expect(library.selection == photo && library.leftAt == place)
        await library.holdOn(false)
        #expect(library.selection == next && library.selectedIndex == place)
    }

    @Test func aStateOfANewerFoliumIsLeftAlone() async throws {
        let asset = try #require(try folium.filesToEdit(capture: photo).first).asset
        let new = NewPhotoEdit(format: 2, adjustments: "{}", instructions: "{}", release: "greycard 9", isPlain: false)
        _ = try folium.storeEdit(asset: asset, state: new)
        try await open()
        #expect(edit.state == .newer)
        edit.reset()
        edit.save()
        try await settle()
        #expect(try folium.editDraft(asset: asset).edit?.state == new)
    }

    @Test func nothingReachesTheDrive() async throws {
        let before = folium.simulatedTrace()
        try await open()
        edit.apply(Preset.all[1])
        edit.save()
        try await settle()
        edit.choose(edit.versions.first, for: photo)
        edit.close()
        try await settle()
        #expect(!edit.hasUnfinished && folium.simulatedTrace() == before)
    }

    @Test func slidersSayWhatTheyMean() {
        #expect([0, 5, 120, -200].map(Setting.exposure.text) == ["0.00", "+0.05", "+1.20", "-2.00"])
        #expect([0, 5, -12].map(Setting.tint.text) == ["0", "+5", "-12"])
        var set = Adjustments()
        set[.exposure] = 999
        set[.tint] = -999
        #expect((set.exposure, set.tint) == (200, -100))
        #expect(Adjustments(format: 1, text: set.text) == set && Adjustments(format: 2, text: set.text) == nil)
    }
}
