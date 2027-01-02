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

    func settle() async throws {
        for _ in 0..<3000 {
            guard edit.isBusy || edit.isFinishing else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("it never comes to rest")
    }

    func open(_ photo: Int64? = nil, file: Int64? = nil) async throws {
        await edit.open(photo ?? self.photo, file: file)
        try await settle()
    }

    /// The hand takes the frame and moves, and has not let go yet.
    private func draw(_ handle: CropHandle, _ right: Double, _ down: Double) throws {
        edit.draw(handle, try #require(edit.grip()), by: CGSize(width: right, height: down))
    }

    func brightness(_ shown: EditModel.Shown?) -> Double {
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
        let new = NewPhotoEdit(format: 5, adjustments: "{}", instructions: "{}", release: "greycard 9", isPlain: false)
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
        #expect(Adjustments(format: 1, text: set.text) == set && Adjustments(format: 5, text: set.text) == nil)
        #expect([0, 15, -7, -150].map(Setting.angle.text) == ["0.0°", "+1.5°", "-0.7°", "-15.0°"])
    }

    /// What an older Folium knows it still finds as it wrote it, and the rest has the next number (ADR 035).
    @Test func aStateIsStoredSoThatTheOldestFoliumThatCanReadsIt() throws {
        var set = Adjustments()
        (set.exposure, set.ratio) = (40, .square)
        #expect(set.format == 1 && set.text == #"{"contrast":0,"exposure":40,"highlights":0,"ratio":"square","saturation":0,"shadows":0,"temperature":0,"tint":0}"#)
        (set.angle, set.turns, set.crop, set.ratio) = (-12, 3, .init(x: -500, y: 10, w: 40_000, h: 30_000), .free)
        #expect(set.format == 2 && Adjustments(format: 2, text: set.text) == set)
        #expect(set.text.contains(#""crop":{"h":30000,"w":40000,"x":-500,"y":10}"#) && set.text.contains(#""turns":3"#))
        #expect(!set.isPlain && set.unframed.ratio == .asShot && set.unframed.format == 1 && set.unframed.exposure == 40)
    }

    @Test func aPhotoIsStraightenedAndTurned() async throws {
        try await open()
        let size = try #require(edit.after?.picture)
        for value in [10, 40, 80] { edit.move(.angle, to: value) }
        edit.letGo()
        try await settle()
        #expect(edit.values.angle == 80 && edit.values.crop == nil && edit.after?.set.angle == 80 && edit.canUndo)
        #expect(abs(Double(edit.after!.picture.width) / Double(edit.after!.picture.height) - Double(size.width) / Double(size.height)) < 0.03)
        let stored = try #require(try folium.editDraft(asset: edit.file!.asset).edit)
        #expect(stored.state.format == 2)
        edit.turn(clockwise: true)
        try await settle()
        #expect(edit.values.turns == 1 && edit.after!.picture.width < edit.after!.picture.height)
        #expect(edit.before?.set.turns == 1 && edit.before?.set.angle == 80, "both lie over each other")
        edit.turn(clockwise: false)
        edit.turn(clockwise: false)
        try await settle()
        #expect(edit.values.turns == 3)
        edit.apply(Preset.all[4])
        #expect(edit.values.turns == 3 && edit.values.angle == 80 && edit.look == 4)
        edit.reset()
        try await settle()
        #expect(edit.values.isPlain && edit.after?.picture.width == size.width)
    }

    @Test func theFrameIsDrawnOverTheWholePhoto() async throws {
        try await open()
        #expect(edit.canCrop && edit.cropFrame == .all && edit.cropReach == nil)
        edit.stage = .split
        edit.startCropping()
        try await settle()
        #expect(edit.isCropping && edit.stage == .after && edit.after?.isWhole == true && edit.cropReach == .all && !edit.canUndo)
        let whole = try #require(edit.after?.id)
        let grip = try #require(edit.grip())
        for step in 1...5 { edit.draw(.bottomRight, grip, by: CGSize(width: -0.1 * Double(step), height: -0.1 * Double(step))) }
        #expect(try folium.editDraft(asset: edit.file!.asset).edit == nil, "it is not stored while it moves")
        edit.letGo()
        try await settle()
        #expect(edit.values.crop == .init(x: 0, y: 0, w: 50_000, h: 50_000) && edit.after?.id == whole, "the photo behind it stays")
        edit.nudge(right: 2, down: 1)
        #expect(edit.values.crop == .init(x: 2000, y: 1000, w: 50_000, h: 50_000))
        edit.endCropping()
        try await settle()
        #expect(edit.after?.isWhole == false && edit.after?.isExact == true && edit.cropReach == nil)
        edit.undo()
        try await settle()
        #expect(edit.values.crop?.x == 0 && edit.canUndo)
        edit.undo()
        try await settle()
        #expect(edit.values.isPlain && !edit.canUndo)
    }

    @Test func whoOnlyTouchesTheFrameChangesNothing() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.topLeft, 0, 0)
        edit.letGo()
        try draw(.inside, 0.3, 0)
        edit.letGo()
        try await settle()
        #expect(edit.values.isPlain && !edit.canUndo)
    }

    @Test func escapeTakesBackTheFrameAndLeavesTheLight() async throws {
        try await open()
        edit.choose(.square)
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.2, -0.2)
        edit.letGo()
        edit.move(.angle, to: 50)
        edit.letGo()
        edit.change { $0.exposure = 50 }
        edit.cancelCropping()
        try await settle()
        #expect(!edit.isCropping && edit.values.ratio == .square && edit.values.crop == nil && edit.values.angle == 0 && edit.values.exposure == 50)
        edit.undo()
        try await settle()
        #expect(edit.values.angle == 50 && edit.values.crop != nil, "it was one step")
    }

    /// The frame gets smaller while the photo leans, and is as it was when the same drag goes back.
    @Test func aFrameFollowsThePhotoThatLeans() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.1, -0.1)
        edit.letGo()
        let straight = try #require(edit.values.crop)
        edit.move(.angle, to: 100)
        let leaning = try #require(edit.values.crop)
        #expect(leaning.w < straight.w && leaning.h < straight.h)
        edit.move(.angle, to: 0)
        edit.letGo()
        #expect(edit.values.crop == straight)
        try await settle()
        // The engine takes the frame as it is drawn.
        edit.move(.angle, to: 100)
        edit.letGo()
        edit.endCropping()
        try await settle()
        let (used, drawn) = (try #require(edit.after?.picture.frame.crop), CropFrame(leaning))
        for (one, other) in zip(used, [drawn.x, drawn.y, drawn.w, drawn.h]) { #expect(abs(one - other) < 0.0001) }
    }

    @Test func aShapeStaysWhereTheFrameIs() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.5, -0.5)
        edit.letGo()
        edit.choose(.square)
        let square = try #require(edit.cropFrame)
        // It has the same area, so it is higher, and the edge moves it down by as much as it must.
        #expect(abs(square.middle.x - 0.25) < 0.001 && abs(square.w * square.h - 0.25) < 0.001 && abs(square.y) < 0.001)
        edit.setFree(true)
        try draw(.right, 0.2, 0)
        edit.letGo()
        #expect(edit.values.ratio == .free && abs(edit.cropFrame!.h - square.h) < 0.0001 && edit.cropFrame!.w > square.w)
        edit.setFree(false)
        #expect(edit.values.ratio == .asShot && edit.values.crop != nil)
        edit.turn(clockwise: true)
        #expect(edit.values.crop != nil, "the crop turns with the photo")
        edit.choose(.wide)
        edit.turn(clockwise: true)
        #expect(edit.values.crop == nil && edit.values.ratio == .wide, "one that has a direction begins anew")
        edit.choose(.asShot)
        try await settle()
        #expect(edit.values.crop == nil && edit.values.ratio == .asShot && edit.cropFrame == .all)
    }

    /// Whoever only tries something out leaves no edited photo behind.
    @Test func whatIsBackWhereItWasIsNoCrop() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        edit.setFree(true)
        #expect(edit.values.ratio == .free)
        edit.setFree(false)
        #expect(edit.values.isPlain)
        try await settle()
        try draw(.bottomRight, -0.3, -0.3)
        edit.letGo()
        #expect(!edit.values.isPlain)
        try draw(.bottomRight, 0.6, 0.6)
        edit.letGo()
        try await settle()
        #expect(edit.values.isPlain && edit.cropFrame == .all)
    }

    /// The same after the crop was stored and opened again, and right after the whole photo is there.
    @Test func aStoredCropIsDrawnOutAgain() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.3, -0.3)
        edit.letGo()
        edit.endCropping()
        try await settle()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, 0.5, 0.5)
        #expect(edit.drawnFrame == .all, "it stays under the hand")
        edit.letGo()
        #expect(edit.values.isPlain && edit.grip() != nil)
        try draw(.bottomRight, -0.3, -0.3)
        edit.letGo()
        #expect(edit.values.crop?.w == 70_000)
        edit.endCropping()
        edit.undo()
        try await settle()
        #expect(edit.values.isPlain && edit.after?.set == edit.values && edit.after?.isExact == true)
    }

    /// Where the frame is after another shape only the next picture says.
    @Test func aFrameIsNotTakenBeforeItIsKnown() async throws {
        try await open()
        edit.choose(.square)
        edit.startCropping()
        try await settle()
        let square = try #require(edit.cropFrame)
        edit.choose(.wide)
        #expect(edit.cropFrame == nil && edit.grip() == nil && edit.drawnFrame == square)
        edit.nudge(right: 1, down: 0)
        #expect(edit.values.crop == nil)
        try await settle()
        #expect(edit.cropFrame != nil && edit.cropFrame != square)
        try draw(.bottomRight, -0.1, -0.1)
        edit.letGo()
        edit.turn(clockwise: true)
        #expect(edit.grip() == nil, "the photo on the page still stands the other way")
        try await settle()
        #expect(edit.grip() != nil)
    }

    /// A key that is held is one step of Undo, and each press is one.
    @Test func arrowKeysMoveTheFrameInSteps() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.5, -0.5)
        edit.letGo()
        edit.nudge(right: 1, down: 0)
        for _ in 0..<9 { edit.nudge(right: 1, down: 0, isRepeated: true) }
        edit.nudge(right: 0, down: 1)
        try await settle()
        #expect(edit.values.crop == .init(x: 10_000, y: 1000, w: 50_000, h: 50_000))
        edit.undo()
        try await settle()
        #expect(edit.values.crop == .init(x: 10_000, y: 0, w: 50_000, h: 50_000))
        edit.nudge(right: 0, down: 1)
        edit.undo()
        try await settle()
        #expect(edit.values.crop == .init(x: 10_000, y: 0, w: 50_000, h: 50_000), "what a key just did is taken back like all else")
        edit.undo()
        try await settle()
        #expect(edit.values.crop == .init(x: 0, y: 0, w: 50_000, h: 50_000))
    }

    /// Escape leads to where the crop began, and never over what was opened or taken back since.
    @Test func escapeBringsNothingBackThatWasLeft() async throws {
        try await open()
        edit.change { $0.exposure = 30 }
        edit.turn(clockwise: true)
        edit.save()
        try await settle()
        edit.reset()
        edit.move(.angle, to: 60)
        edit.letGo()
        edit.startCropping()
        try await settle()
        edit.undo()
        try await settle()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.isPlain && edit.canRedo, "the angle was taken back before")

        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.2, -0.2)
        edit.letGo()
        edit.undo()
        try await settle()
        edit.redo()
        try await settle()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.isPlain, "the crop began without one")

        edit.move(.angle, to: 40)
        edit.letGo()
        edit.startCropping()
        try await settle()
        edit.undo()
        edit.redo()
        try await settle()
        edit.cancelCropping()
        #expect(edit.values.angle == 40, "it was there when the crop began")
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.2, -0.2)
        edit.letGo()
        edit.reset()
        edit.undo()
        try await settle()
        #expect(edit.values.crop != nil)
        edit.cancelCropping()
        #expect(edit.values.crop == nil && edit.values.angle == 40, "the frame was drawn since then")
        edit.reset()
        try await settle()

        // Taking back more than there is does not count.
        edit.move(.angle, to: 40)
        edit.letGo()
        edit.startCropping()
        try await settle()
        for _ in 0..<8 { edit.undo() }
        try await settle()
        edit.redo()
        for _ in 0..<8 where !edit.values.isPlain || edit.canRedo { edit.redo() }
        try await settle()
        let redone = edit.values
        edit.redo()
        try await settle()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values == redone && redone.angle == 40)
        edit.reset()
        try await settle()

        edit.startCropping()
        try await settle()
        edit.open(try #require(edit.versions.first))
        try await settle()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.turns == 1 && edit.values.exposure == 30 && edit.version == edit.versions.first?.id)
        edit.startCropping()
        edit.reset()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.isPlain)
    }

    /// Nothing here waits for the catalog before the next key.
    /// What comes right after Escape finds the photo without the crop that was given up.
    @Test func whatComesRightAfterEscapeFindsTheCropGone() async throws {
        try await open()
        func begin() async throws {
            edit.startCropping()
            try await settle()
            edit.move(.angle, to: 40)
            edit.letGo()
            edit.cancelCropping()
        }
        edit.change { $0.exposure = 20 }
        try await settle()
        try await begin()
        edit.save()
        try await settle()
        let saved = try #require(edit.versions.first)
        #expect(try #require(Adjustments(format: saved.state.format, text: saved.state.adjustments)).angle == 0)
        #expect(edit.values.angle == 0 && edit.values.exposure == 20 && !edit.isCropping)

        // Another light does not bring it back.
        try await begin()
        edit.change { $0.contrast = 30 }
        try await settle()
        #expect(edit.values.angle == 0 && edit.values.contrast == 30 && edit.values.exposure == 20)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit.flatMap { Adjustments(format: $0.state.format, text: $0.state.adjustments) } == edit.values)

        // Who turns the photo after the key has it turned.
        try await begin()
        edit.change { $0.turns = 1 }
        try await settle()
        #expect(edit.values.turns == 1 && !edit.isCropping)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit.flatMap { Adjustments(format: $0.state.format, text: $0.state.adjustments) } == edit.values)
    }

    @Test func escapeWaitsForTheStepsBeforeIt() async throws {
        try await open()
        func lean(_ angle: Int) { edit.move(.angle, to: angle); edit.letGo() }
        func begin() async throws { edit.startCropping(); try await settle() }
        lean(40)
        try await begin()
        edit.redo()
        edit.reset()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.isPlain && !edit.isCropping, "there was nothing to do again, and it was taken back on purpose")

        lean(40)
        try await settle()
        edit.redo()
        edit.startCropping()
        edit.undo()
        edit.redo()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.angle == 40)

        lean(70)
        edit.undo()
        edit.startCropping()
        edit.redo()
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.angle == 40, "the crop began after the step back")

        edit.change { $0.exposure = 20 }
        edit.save()
        try await settle()
        try await begin()
        edit.open(try #require(edit.versions.first))
        lean(90)
        edit.cancelCropping()
        try await settle()
        #expect(edit.values.angle == 40 && edit.values.exposure == 20, "that version was open already")

        try await begin()
        try draw(.bottomRight, -0.2, -0.2)
        edit.letGo()
        edit.cancelCropping()
        try await open(pair)
        try await open()
        #expect(edit.values.crop == nil && edit.values.angle == 40, "another photo opened at once")
    }

    @Test func aFrameIsKnownBeforeItsPictureAndDrawnOnlyOverIt() async throws {
        try await open()
        for angle in [0, 70, -120] {
            edit.reset()
            edit.move(.angle, to: angle)
            edit.letGo()
            edit.startCropping()
            try await settle()
            for shape in [Adjustments.Ratio.square, .wide, .fourFive] {
                edit.choose(.asShot)
                edit.choose(shape)
                try await settle()
                let frame = try #require(edit.cropFrame)
                edit.choose(.asShot)
                try await settle()
                edit.choose(shape)
                edit.setFree(true)
                let crop = try #require(edit.values.crop.map(CropFrame.init), "the shape is kept")
                #expect(zip([crop.x, crop.y, crop.w, crop.h], [frame.x, frame.y, frame.w, frame.h]).allSatisfy { abs($0 - $1) < 0.01 }, "\(angle) \(shape)")
                try await settle()
            }
            edit.move(.angle, to: angle + 30)
            edit.letGo()
            #expect(edit.grip() == nil, "the page still shows the photo another way")
            try await settle()
            #expect(edit.grip() != nil)
            edit.endCropping()
        }
    }

    @Test func anotherPhotoOpensWithoutTheFrame() async throws {
        try await open()
        edit.startCropping()
        try await settle()
        try draw(.bottomRight, -0.2, -0.2)
        try await open(pair)
        #expect(!edit.isCropping && edit.values.crop == nil)
        try await open()
        #expect(!edit.isCropping && edit.values.crop != nil, "what the hand still held is kept")
        edit.startCropping()
        edit.isDark = true
        #expect(!edit.isCropping)
        edit.isDark = false
        edit.startCropping()
        edit.stage = .before
        #expect(!edit.isCropping)
        try await settle()
        #expect(edit.onStage?.isWhole == false)
    }
}
