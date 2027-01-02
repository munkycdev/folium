import Foundation
@testable import FoliumKit
import Testing

struct MaskTests {
    typealias Mask = Adjustments.Mask
    typealias Place = Mask.Place

    /// The words are those that `develop/src/masks.rs` reads.
    @Test func aMaskIsStoredSoThatTheHelperReadsIt() throws {
        var set = Adjustments()
        var line = Mask(id: 7, name: "Sky", shape: .line(from: Place(50_000, 1), to: Place(50_000, 30_000)))
        line.values.exposure = -80
        var oval = Mask(id: 8, name: "Face", shape: .oval(middle: Place(1, 2), half: Place(3, 4), angle: -15, soft: 50))
        (oval.strokes, oval.isOff, oval.isInverted, oval.amount) = ([5, 6], true, true, 40)
        set.masks = [line, oval]
        #expect(set.format == 4 && Adjustments(format: 4, text: set.text) == set && Adjustments(format: 3, text: Adjustments().text) != nil)
        #expect(set.text.contains(#""masks":[{"id":7,"line":{"from":[50000,1],"to":[50000,30000]},"name":"Sky","set":{"#))
        #expect(set.text.contains(#"{"amount":40,"id":8,"inverted":true,"name":"Face","off":true,"oval":{"angle":-15,"half":[3,4],"middle":[1,2],"soft":50},"strokes":[5,6]}"#))
        set.masks.removeFirst()
        #expect(set.isPlain, "what changes nothing leaves the photo as it was")
    }

    @Test func aPresetKeepsMasksAndIsStillFound() {
        var set = Adjustments()
        set.masks = [Mask(id: 7, name: "Sky", shape: .line(from: Place(0, 0), to: Place(0, 9_000)))]
        #expect(set.isLook(of: Preset.all[0]) && set.applying(Preset.all[2]).masks == set.masks)
        set[mask: 7].values.exposure = 20
        #expect(!set.isPlain && set.applying(Preset.all[2]).isLook(of: Preset.all[2]))
    }

    /// A photo that was turned to the left, where up on the screen is its right.
    @Test func placesGoToThePhotoAndBack() throws {
        let way = try #require(PhotoWay([0, -0.6, 0.8, 0.9, 0, 0.1]))
        #expect(way.onPhoto(CGPoint(x: 0.5, y: 0.5)) == Place(50_000, 55_000))
        let back = way.onPicture(Place(50_000, 55_000))
        #expect(abs(back.x - 0.5) < 1e-9 && abs(back.y - 0.5) < 1e-9)
        #expect(abs(way.length(9_000, width: 400) - 40) < 1e-9)
        #expect(PhotoWay(nil) == nil && PhotoWay([0, 0, 0, 0, 0, 0]) == nil)
    }

    @Test func aGradientIsTakenByItsLines() {
        let line = Mask.Shape.line(from: Place(10_000, 10_000), to: Place(10_000, 20_000))
        #expect(line.place(of: .middle, away: 0) == Place(10_000, 15_000) && line.place(of: .turn, away: 5_000) == Place(5_000, 15_000))
        #expect(line.dragged(.middle, by: Place(100, -200), away: 0) == .line(from: Place(10_100, 9_800), to: Place(10_100, 19_800)))
        #expect(line.dragged(.to, by: Place(900, 5_000), away: 0) == .line(from: Place(10_000, 10_000), to: Place(10_000, 25_000)), "both stay side by side")
        #expect(line.dragged(.to, by: Place(0, -50_000), away: 0) == .line(from: Place(10_000, 10_000), to: Place(10_000, 10_300)), "it never turns over")
        // The handle goes from the left to the top: a quarter to the right.
        #expect(line.dragged(.turn, by: Place(5_000, -5_000), away: 5_000) == .line(from: Place(15_000, 15_000), to: Place(5_000, 15_000)))
        #expect(line.dragged(.turn, by: Place(100, 1_000), away: 5_000, isHeld: true).place(of: .turn, away: 5_000) == line.dragged(.turn, by: Place(171, 1_294), away: 5_000).place(of: .turn, away: 5_000))
    }

    /// Where there is no room beside it, the handle stands on the other side, or inside.
    @Test func theOtherHandleTurnsTheSameWay() {
        let line = Mask.Shape.line(from: Place(10_000, 10_000), to: Place(10_000, 20_000))
        #expect(line.place(of: .turn, away: -5_000) == Place(15_000, 15_000))
        #expect(line.dragged(.turn, by: Place(-5_000, 5_000), away: -5_000) == line.dragged(.turn, by: Place(5_000, -5_000), away: 5_000))
        let oval = Mask.Shape.oval(middle: Place(50_000, 30_000), half: Place(20_000, 10_000), angle: 0, soft: 40)
        #expect(oval.place(of: .turn, away: -10_000) == Place(60_000, 30_000))
        #expect(oval.dragged(.turn, by: Place(-10_000, 10_000), away: -10_000) == .oval(middle: Place(50_000, 30_000), half: Place(20_000, 10_000), angle: 900, soft: 40))
    }

    @Test func anOvalIsTakenByItsEdges() {
        let oval = Mask.Shape.oval(middle: Place(50_000, 30_000), half: Place(20_000, 10_000), angle: 900, soft: 40)
        #expect(oval.place(of: .right, away: 0) == Place(50_000, 50_000) && oval.place(of: .bottom, away: 0) == Place(40_000, 30_000))
        #expect(oval.dragged(.right, by: Place(700, 5_000), away: 0) == .oval(middle: Place(50_000, 30_000), half: Place(25_000, 10_000), angle: 900, soft: 40))
        #expect(oval.dragged(.top, by: Place(5_000, 0), away: 0, isHeld: true) == .oval(middle: Place(50_000, 30_000), half: Place(15_000, 15_000), angle: 900, soft: 40))
        #expect(oval.dragged(.turn, by: Place(-22_000, -22_000), away: 2_000) == .oval(middle: Place(50_000, 30_000), half: Place(20_000, 10_000), angle: 1_800, soft: 40))
        #expect(oval.dragged(.left, by: Place(0, 20_000), away: 0) == .oval(middle: Place(50_000, 30_000), half: Place(300, 10_000), angle: 900, soft: 40))
    }

    @Test func aStrokeKeepsItsFormWithFewPoints() {
        // Typed in full, because older compilers give up on them otherwise.
        let straight = (0..<200 as Range<Int32>).flatMap { (at: Int32) -> [Int32] in [at * 100, at % 2] }
        #expect(Stroke.thinned(straight, within: 50) == [0, 0, 19_900, 1])
        #expect(Stroke.thinned([0, 0, 9_000, 0, 100, 0], within: 50) == [0, 0, 9_000, 0, 100, 0], "a line that turns back keeps its end")
        #expect(Stroke.thinned([5, 6], within: 50) == [5, 6])
        // A scribble that no few points can follow.
        let wild = (0..<3_000 as Range<Int32>).flatMap { (at: Int32) -> [Int32] in [at * 300, at % 2 * 900] }
        let kept = Stroke.thinned(wild, within: 10)
        #expect(kept.count <= Stroke.most * 2 && kept.prefix(2) == [0, 0] && kept.suffix(2) == wild.suffix(2))
    }
}

/// The page with masks, with the real helper.
extension EditModelTests {
    typealias Place = Adjustments.Mask.Place

    /// How bright the upper and the lower half of the picture are.
    private func halves() -> (upper: Double, lower: Double) {
        guard let picture = edit.after?.picture else { return (-1, -1) }
        let half = picture.height / 2 * picture.width * 3
        let mean = { (part: Data) in part.reduce(0) { $0 + Double($1) } / Double(part.count) }
        return (mean(picture.pixels.prefix(half)), mean(picture.pixels.suffix(half)))
    }

    /// How much of the picture the veil covers, 0 to 1.
    private var covered: Double {
        guard let veil = edit.after?.picture.veil, !veil.isEmpty else { return -1 }
        return veil.reduce(0) { $0 + Double($1) } / Double(veil.count) / 255
    }

    private func at(_ x: Double, _ y: Double) throws -> Place { try #require(edit.photoWay).onPhoto(CGPoint(x: x, y: y)) }

    private func stored() throws -> Adjustments? {
        try folium.editDraft(asset: edit.file!.asset).edit.flatMap { Adjustments(format: $0.state.format, text: $0.state.adjustments) }
    }

    private func drawGradient() async throws {
        edit.startMask(.gradient)
        #expect(edit.masking.waiting == .gradient && edit.values.masks.isEmpty)
        let grip = try #require(edit.drawMask(at: try at(0.5, 0.45)))
        edit.pull(grip, to: try at(0.5, 0.5))
        edit.pull(grip, to: try at(0.5, 0.55))
        edit.letGo(grip)
        try await settle()
    }

    @Test func aGradientDarkensOneSide() async throws {
        try await open()
        let plain = halves()
        try await drawGradient()
        let mask = try #require(edit.mask)
        #expect(mask.name == "Gradient 1" && edit.masking.waiting == nil && edit.canUndo && edit.values.isPlain)
        #expect(abs(covered - 0.5) < 0.06, "what does nothing yet shows what it covers: \(covered)")
        edit.move(Setting.of(mask: mask.id)[0], to: -150)
        #expect(edit.veiled == nil, "nothing covers the photo while a slider is held")
        edit.letGo()
        try await settle()
        let dark = halves()
        #expect(dark.upper < plain.upper - 15 && abs(dark.lower - plain.lower) < 6, "\(plain) \(dark)")
        #expect(try stored() == edit.values && !edit.values.isPlain && edit.veiled == nil)

        edit.invert(mask.id)
        try await settle()
        #expect(halves().lower < plain.lower - 15 && abs(halves().upper - plain.upper) < 6)
        edit.switchOff(mask.id)
        try await settle()
        #expect(abs(halves().lower - plain.lower) < 0.5 && edit.values.isPlain && edit.mask?.isOff == true)
        for _ in 0..<4 {
            edit.undo()
            try await settle()
        }
        #expect(edit.values.masks.isEmpty && edit.mask == nil && !edit.canUndo)
        edit.redo()
        try await settle()
        #expect(edit.mask?.id == mask.id, "it is still the open one when it comes back")
    }

    @Test func aStrokeIsPaintedAndTakenAwayAgain() async throws {
        try await open()
        edit.startBrush()
        let mask = try #require(edit.mask)
        #expect(mask.name == "Brush 1" && edit.masking.work == .paint && mask.isEmpty)
        edit.work(.shape)
        #expect(edit.masking.work == .paint, "it has no shape")
        edit.masking.brush.size = 100
        try await settle()
        let grip = try #require(edit.startStroke(at: try at(0.2, 0.3)))
        for step in 1...30 {
            edit.pull(grip, to: try at(0.2 + Double(step) * 0.02, 0.3))
            if step % 10 == 0 { try await Task.sleep(for: .milliseconds(30)) }
        }
        let early = try stored()?.masks.first?.strokes ?? []
        #expect(edit.isMoving && early.isEmpty)
        edit.letGo(grip)
        try await settle()
        #expect(covered > 0.05, "\(covered)")
        let painted = covered
        let stroke = try #require(edit.values.masks.first?.strokes.first)
        let kept = try folium.paintedStrokes(asset: edit.file!.asset)
        #expect(kept.map(\.id) == [stroke] && kept[0].points.count < 20 && !kept[0].takesAway && edit.masking.strokes.count == 1)

        edit.work(.takeAway)
        let other = try #require(edit.startStroke(at: try at(0.5, 0.1)))
        edit.pull(other, to: try at(0.5, 0.6))
        edit.letGo(other)
        try await settle()
        #expect(covered < painted - 0.01 && edit.values.masks[0].strokes.count == 2)
        edit.undo()
        try await settle()
        #expect(abs(covered - painted) < 0.002 && edit.values.masks[0].strokes == [stroke])

        // It is there again with the photo, also for the version that is made from it.
        edit.move(Setting.of(mask: mask.id)[0], to: 200)
        edit.letGo()
        try await settle()
        let bright = brightness(edit.after)
        edit.save()
        try await settle()
        #expect(edit.versions.count == 1 && edit.notice?.isTrouble != true)
        edit.close()
        try await open()
        #expect(edit.mask == nil && abs(brightness(edit.after) - bright) < 0.5)
        edit.openMask(mask.id)
        #expect(edit.mask != nil && edit.masking.work == .paint)
    }

    @Test func aMaskStaysOnWhatItWasDrawnOn() async throws {
        try await open()
        let plain = halves()
        try await drawGradient()
        let id = try #require(edit.mask).id
        edit.change { $0[mask: id].values.exposure = -200 }
        try await settle()
        #expect(halves().upper < plain.upper - 15 && abs(halves().lower - plain.lower) < 6)
        // Turned twice, its top is at the bottom.
        edit.turn(clockwise: true)
        edit.turn(clockwise: true)
        try await settle()
        #expect(halves().lower < plain.upper - 15 && abs(halves().upper - plain.lower) < 6 && edit.mask != nil)
        let before = try #require(edit.mask?.shape).place(of: .middle, away: 0)
        edit.nudgeMask(right: 0, down: 1)
        #expect(edit.isMoving)
        edit.endNudge()
        try await settle()
        let after = try #require(edit.mask?.shape).place(of: .middle, away: 0)
        #expect(abs(after.y - before.y + 1000) <= 2 && abs(after.x - before.x) <= 2, "down on the screen is up on the photo")
        edit.startCropping()
        #expect(edit.mask == nil)
    }

    @Test func aMaskIsCopiedRenamedAndRemoved() async throws {
        try await open()
        try await drawGradient()
        let id = try #require(edit.mask).id
        edit.change { $0[mask: id].values.exposure = -50 }
        edit.changeName(ofMask: id, to: "  Sky ")
        edit.duplicate(id)
        #expect(edit.values.masks.map(\.name) == ["Sky", "Sky copy"] && edit.mask?.name == "Sky copy" && edit.mask?.values.exposure == -50)
        edit.apply(Preset.all[2])
        #expect(edit.values.masks.count == 2)
        edit.remove(edit.mask!.id)
        #expect(edit.mask == nil && edit.values.masks.count == 1)
        while edit.roomForMasks > 0 { edit.startBrush() }
        #expect(edit.values.masks.count == 16 && !edit.canAddMask)
        edit.duplicate(id)
        edit.startBrush()
        #expect(edit.values.masks.count == 16 && edit.leaveMask() && !edit.leaveMask())
        edit.reset()
        try await settle()
        #expect(edit.values.masks.isEmpty && edit.values.isPlain)
    }

    /// What was painted reaches a helper that was started anew, and a photo that is left in the middle of a stroke
    /// keeps it.
    @Test func whatIsPaintedSurvivesTheHelperAndTheNextPhoto() async throws {
        try await open()
        edit.startBrush()
        let mask = try #require(edit.mask).id
        edit.change { $0[mask: mask].values.exposure = 200 }
        edit.masking.brush.size = 100
        try await settle()
        let grip = try #require(edit.startStroke(at: try at(0.2, 0.5)))
        edit.pull(grip, to: try at(0.8, 0.5))
        let asset = edit.file!.asset
        await edit.open(pair)
        edit.pull(grip, to: Place(1, 1))
        edit.letGo(grip)
        try await settle()
        #expect(edit.values.masks.isEmpty)
        #expect(try folium.paintedStrokes(asset: asset).count == 1)
        try await open()
        #expect(edit.values.masks.first?.strokes.count == 1)
        let bright = brightness(edit.after)
        await edit.simulate(.stop)
        edit.change { $0.contrast = 1 }
        try await settle()
        #expect(edit.state == .ready && abs(brightness(edit.after) - bright) < 2)
    }

    private func paint(_ from: Place, _ to: Place, pause: Int = 0) async throws {
        let grip = try #require(edit.startStroke(at: from))
        edit.pull(grip, to: to)
        try await Task.sleep(for: .milliseconds(pause))
        edit.letGo(grip)
    }

    /// Whoever rests before the finger is lifted gets the sharp picture, too.
    @Test func aStrokeThatRestsGetsItsExactPicture() async throws {
        try await open()
        edit.startBrush()
        edit.masking.brush.size = 98
        try await settle()
        let (from, to) = (try at(0.15, 0.5), try at(0.85, 0.5))
        try await paint(from, to, pause: 600)
        try await settle()
        #expect(edit.after?.isExact == true && edit.after?.set == edit.values)
        #expect(Int((covered * 10).rounded()) == 2, "the window check expects it: \(covered)")
    }

    /// What was undone stays undone when the next stroke is faster than the catalog.
    @Test func aStrokeRightAfterUndoBringsNothingBack() async throws {
        try await open()
        edit.startBrush()
        try await settle()
        let places = try (1...4).map { (try at(0.2, Double($0) / 5), try at(0.8, Double($0) / 5)) }
        try await paint(places[0].0, places[0].1)
        try await settle()
        try await paint(places[1].0, places[1].1)
        try await settle()
        let first = edit.values.masks[0].strokes[0]
        edit.undo()
        let grip = try #require(edit.startStroke(at: places[2].0))
        for _ in 0..<50 { try await Task.sleep(for: .milliseconds(5)) }
        edit.pull(grip, to: places[2].1)
        edit.letGo(grip)
        try await settle()
        #expect(edit.values.masks[0].strokes.count == 2 && edit.values.masks[0].strokes[0] == first)
        #expect(try stored() == edit.values)
    }

    @Test func quickStrokesAfterUndoBringNothingBackEither() async throws {
        try await open()
        edit.startBrush()
        try await settle()
        let places = try (1...4).map { (try at(0.2, Double($0) / 5), try at(0.8, Double($0) / 5)) }
        for (from, to) in places.prefix(2) {
            try await paint(from, to)
            try await settle()
        }
        let first = edit.values.masks[0].strokes[0]
        edit.undo()
        for (from, to) in places.suffix(2) {
            let grip = try #require(edit.startStroke(at: from))
            edit.pull(grip, to: to)
            edit.letGo(grip)
        }
        try await settle()
        #expect(edit.values.masks[0].strokes.count == 3 && edit.values.masks[0].strokes[0] == first && !edit.isMoving && edit.masking.live == nil)
        #expect(try stored() == edit.values && edit.after?.set == edit.values)
    }

    /// Also if the page is left before the catalog has answered, with the finger down or up.
    @Test(arguments: [true, false]) func whoLeavesRightAfterUndoAndAStrokeKeepsOnlyTheStroke(closes: Bool) async throws {
        try await open()
        let asset = try #require(edit.file).asset
        edit.startBrush()
        try await settle()
        let places = try (1...3).map { (try at(0.2, Double($0) / 5), try at(0.8, Double($0) / 5)) }
        for (from, to) in places.prefix(2) {
            try await paint(from, to)
            try await settle()
        }
        let (first, undone) = (edit.values.masks[0].strokes[0], edit.values.masks[0].strokes[1])
        edit.undo()
        let grip = try #require(edit.startStroke(at: places[2].0))
        edit.pull(grip, to: places[2].1)
        if closes {
            edit.letGo(grip)
            edit.close()
        } else {
            await edit.open(pair)
        }
        try await settle()
        #expect(closes ? edit.state == .closed : edit.photo == pair)
        let kept = try #require(try folium.editDraft(asset: asset).edit)
        let strokes = try #require(Adjustments(format: kept.state.format, text: kept.state.adjustments)).masks[0].strokes
        #expect(strokes.count == 2 && strokes[0] == first && !strokes.contains(undone))
    }

    /// While a slider is held there is no veil, and after it there is.
    @Test func theVeilComesBackAfterASliderThatRested() async throws {
        try await open()
        try await drawGradient()
        let id = try #require(edit.mask).id
        edit.move(.contrast, to: 30)
        try await Task.sleep(for: .milliseconds(500))
        edit.letGo()
        try await settle()
        #expect(edit.after?.veiled == id && edit.after?.isExact == true)
        edit.showVeil(true)
        edit.stage = .split
        edit.change { $0.contrast = 10 }
        try await settle()
        edit.stage = .after
        try await settle()
        #expect(edit.after?.veiled == id && edit.after?.isExact == true)
    }

    /// A key can take the handles away in the middle of a drag.
    @Test func theActualSizeEndsAStroke() async throws {
        try await open()
        edit.startBrush()
        try await settle()
        edit.frame = CGSize(width: 100, height: 100)
        let (from, to) = (try at(0.2, 0.5), try at(0.8, 0.5))
        let grip = try #require(edit.startStroke(at: from))
        edit.pull(grip, to: to)
        edit.toggleClose()
        #expect(!edit.isMoving && edit.zoom.isOn && edit.masking.live == nil)
        edit.toggleClose()
        try await settle()
        let kept = try stored()
        #expect(edit.canUndo && kept == edit.values && edit.values.masks[0].strokes.count == 1)
        edit.isDark = true
        #expect(!edit.showsMask)
    }

    @Test func theVeilComesAlsoWhileThePictureIsMade() async throws {
        try await open()
        try await drawGradient()
        let id = try #require(edit.mask).id
        for wait in [0, 5, 20, 60] {
            edit.showVeil(false)
            edit.change { $0[mask: id].values.exposure -= 20 }
            try await Task.sleep(for: .milliseconds(wait))
            edit.showVeil(true)
            try await settle()
            #expect(edit.after?.veiled == id && edit.after?.isExact == true, "\(wait)")
        }
        // The numbers of the window check that takes a gradient off a place.
        edit.masking.brush.size = 98
        edit.work(.takeAway)
        let (from, to) = (try at(0.5, 0.05), try at(0.5, 0.4))
        try await paint(from, to)
        try await settle()
        let veil = try #require(edit.after?.picture.veil)
        let upper = veil.prefix(veil.count / 2).reduce(0) { $0 + Double($1) } / Double(veil.count / 2) / 25.5
        #expect(Int(upper.rounded()) == 8, "\(upper)")
    }

    /// The numbers of the window check that paints and takes the same away again. A soft stroke leaves something at
    /// its soft edge, as in other programs, and a hard one nothing.
    @Test func aHardStrokeTakesAllOfASoftOneAway() async throws {
        try await open()
        func bright() throws -> Double {
            let pixels = try #require(edit.after?.picture.pixels)
            return Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count)
        }
        let plain = try bright()
        edit.startBrush()
        let mask = try #require(edit.mask)
        edit.masking.brush.size = 98
        let (from, to) = (try at(0.15, 0.5), try at(0.85, 0.5))
        try await paint(from, to)
        edit.move(Setting.of(mask: mask.id)[0], to: 168)
        try await settle()
        #expect(try bright() > plain + 5)
        edit.work(.takeAway)
        try await paint(from, to)
        try await settle()
        let soft = try bright() - plain
        #expect(soft > 0.1 && soft < 3, "\(soft)")
        edit.undo()
        try await settle()
        edit.masking.brush.softness = 0
        try await paint(from, to)
        try await settle()
        let hard = try bright() - plain
        #expect(abs(hard) < 0.01, "\(hard)")
    }
}
