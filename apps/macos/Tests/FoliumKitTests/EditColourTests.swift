import Foundation
@testable import FoliumKit
import Testing

struct CurveTests {
    typealias Curve = Adjustments.Curve

    @Test func theLineIsTheOneOfTheEngine() {
        // As `greycard_edit::curve::evaluate` says it.
        let known: [([Curve.Point], [Double])] = [
            ([.init(0, 0), .init(250, 150), .init(750, 900), .init(1000, 1000)], [0.0264, 0.1056, 0.3593, 0.7013, 0.9376, 0.9844]),
            ([.init(100, 200), .init(300, 800), .init(500, 800), .init(900, 100)], [0.2, 0.575, 0.8, 0.7234, 0.3078, 0.1]),
            ([.init(0, 0), .init(20, 900), .init(1000, 1000)], [0.9089, 0.9456, 0.9769, 0.993, 0.999, 0.9999]),
        ]
        for (points, heights) in known {
            let curve = Curve(points)
            for (x, height) in zip([0.05, 0.2, 0.4, 0.6, 0.8, 0.95], heights) { #expect(abs(curve.brightness(x) - height) < 0.0002, "\(points) \(x)") }
        }
        #expect([0, 0.3, 1].map(Curve().brightness) == [0, 0.3, 1])
    }

    @Test func pointsStayInOrderAndEndsStay() throws {
        let (curve, index) = try #require(Curve().adding(.init(400, 600)))
        #expect(index == 1 && curve.shown == [.init(0, 0), .init(400, 600), .init(1000, 1000)])
        #expect(curve.adding(.init(410, 100)) == nil, "there is no room beside a point")
        #expect(curve.moving(1, to: .init(2000, -50)).shown[1] == .init(980, 0))
        #expect(curve.moving(0, to: .init(900, 100)).shown[0] == .init(380, 100))
        #expect(curve.removing(1).isStraight && curve.removing(0) == curve && curve.removing(2) == curve && curve.removing(9) == curve)
        #expect(curve.point(near: .init(430, 620), within: 40) == 1 && curve.point(near: .init(500, 620), within: 40) == nil)
        var full = Curve()
        for x in stride(from: 50, to: 950, by: 25) { full = full.adding(.init(x, x))?.curve ?? full }
        #expect(full.shown.count == Curve.most)
        #expect(Curve().moving(1, to: .init(1000, 1000)).isStraight)
    }

    @Test func whatIsStoredSaysOnlyWhatIsSet() throws {
        var set = Adjustments()
        set.grading.balance = 20
        set.grading[.shadows].hue = 210
        #expect(set.isPlain && set.format == 3, "a hue without strength changes nothing, and is kept")
        set.curves[.red] = Curve([.init(0, 0), .init(400, 600), .init(1000, 1000)])
        set.curves[.all] = Curve([.init(0, 0), .init(1000, 1000)])
        set.ranges[.blue].saturation = -30
        set.ranges[.red].hue = 0
        set.whites = -5
        #expect(!set.isPlain && set.text.contains(#""curves":{"red":[[0,0],[400,600],[1000,1000]]}"#))
        #expect(set.text.contains(#""ranges":{"blue":{"brightness":0,"hue":0,"saturation":-30}}"#) && set.text.contains(#""whites":-5"#))
        #expect(!set.text.contains("noise") && !set.text.contains("blacks"))
        #expect(Adjustments(format: 3, text: set.text) == set)
        // What makes no line is a straight one, as the helper takes it.
        for bad in ["[[5,5]]", "[[500,0],[400,10]]", "[[0,0],[1001,5]]", "[[0,0,1],[5,5,5]]"] {
            let text = Adjustments().text.dropLast() + #","curves":{"all":\#(bad)}}"#
            #expect(Adjustments(format: 3, text: String(text))?.isPlain == true, "\(bad)")
        }
    }

    @Test func huesAreThoseOfOklab() {
        // The places of the pure colours of sRGB on the circle, and how colourful and bright they are.
        for (hue, chroma, lightness, colour) in [(29.23, 0.2577, 0.628, [1.0, 0, 0]), (142.5, 0.2948, 0.8664, [0, 1, 0]), (264.05, 0.3132, 0.452, [0, 0, 1])] {
            let made = HueCircle.colour(hue: hue, chroma: chroma, lightness: lightness)
            #expect(zip([made.red, made.green, made.blue], colour).allSatisfy { abs($0 - $1) < 0.03 }, "\(hue) \(made)")
        }
        let hues = Adjustments.Ranges.Band.allCases.map(\.hue)
        #expect(hues == hues.sorted())
    }

    @Test func eachSliderHasItsPlaceAndItsWords() {
        let all = Setting.allCases + Adjustments.Ranges.Band.allCases.flatMap(Setting.of) + Adjustments.Grading.Part.allCases.flatMap(Setting.of)
        #expect(Set(all.map(\.id)).count == all.count && all.count == 43)
        for slider in all {
            var set = Adjustments()
            set[slider] = 1000
            #expect(set[slider] == slider.limits.upperBound && all.filter { set[$0] != 0 } == [slider], "\(slider.id)")
            set[slider] = -1000
            #expect(set[slider] == slider.limits.lowerBound)
        }
        #expect(Setting.of(.shadows)[0].text(210) == "210°" && Setting.noise.text(40) == "40" && Setting.sharpness.text(40) == "+40")
    }
}

extension EditModelTests {
    /// How much one colour is in a picture, from 0 to 255.
    private func colour(_ shown: EditModel.Shown?, _ channel: Int) -> Double {
        guard let pixels = shown?.picture.pixels, !pixels.isEmpty else { return -1 }
        return stride(from: channel, to: pixels.count, by: 3).reduce(0) { $0 + Double(pixels[$1]) } / Double(pixels.count / 3)
    }

    @Test func aPointOfTheCurveIsTakenPulledAndTakenAway() async throws {
        try await open()
        let (plain, blue) = (colour(edit.after, 0), colour(edit.after, 2))
        // A little beside the line counts as on it.
        let point = try #require(edit.takePoint(.red, at: .init(500, 530), within: 40))
        #expect(edit.values.curves[.red].shown[1] == .init(500, 500) && edit.isMoving)
        edit.pull(point, right: 0, up: 200)
        #expect(edit.values.curves[.red].shown[1] == .init(500, 700))
        #expect(try folium.editDraft(asset: edit.file!.asset).edit == nil, "it is not stored while it moves")
        edit.letGo(point)
        try await settle()
        #expect(colour(edit.after, 0) > plain + 5 && abs(colour(edit.after, 2) - blue) < 3)
        #expect(try folium.editDraft(asset: edit.file!.asset).edit?.state.format == 3)

        // Whoever takes a point and lets it go has changed nothing.
        let again = try #require(edit.takePoint(.red, at: .init(510, 690), within: 40))
        edit.letGo(again)
        try await settle()
        edit.removePoint(.red, 1)
        try await settle()
        #expect(edit.values.isPlain && abs(colour(edit.after, 0) - plain) < 0.01)
        edit.undo()
        try await settle()
        #expect(edit.values.curves[.red].shown.count == 3)
        edit.undo()
        try await settle()
        #expect(edit.values.isPlain && !edit.canUndo)
    }

    @Test func undoGoesRoundThePointThatTheHandHolds() async throws {
        try await open()
        edit.change { $0.exposure = 50 }
        let point = try #require(edit.takePoint(.all, at: .init(500, 900), within: 40))
        try await settle()
        edit.undo()
        edit.pull(point, right: 50, up: 0)
        edit.letGo(point)
        try await settle()
        #expect(edit.values.curves[.all].shown[1] == .init(550, 900))
        // It does nothing to the next photo.
        let old = try #require(edit.takePoint(.all, at: .init(550, 900), within: 40))
        try await open(pair, file: try folium.filesToEdit(capture: pair).first { !$0.isRaw }?.asset)
        edit.pull(old, right: 0, up: -300)
        edit.letGo(old)
        #expect(edit.values.isPlain)
    }

    @Test func aPresetLeavesTheDetailAndTakesTheColours() async throws {
        try await open()
        edit.change { ($0.sharpness, $0.ranges[.blue].hue, $0.grading[.shadows].strength) = (40, 20, 30) }
        edit.apply(Preset.all[2])
        #expect(edit.values.sharpness == 40 && edit.values.ranges == .init() && edit.values.grading == .init() && edit.look == 2)
        edit.apply(Preset.all[0])
        #expect(edit.look == 0 && !edit.values.isPlain)
        try await settle()
    }

    @Test func aPartIsShownAtItsActualSize() async throws {
        edit.frame = CGSize(width: 40, height: 30)
        try await open()
        let size = try #require(edit.finishedSize)
        let pixels = try await pixels(ofAll: edit.values)
        #expect(size.width == CGFloat(pixels.width) && size.height == CGFloat(pixels.height))
        edit.toggleClose()
        try await settle()
        let first = try #require(edit.closeInSight)
        #expect(first.place.size == edit.frame && first.shown.picture.width == 40 && first.shown.picture.height == 30)
        #expect(difference(first, pixels) < 2)

        // Another part is made when it comes into sight.
        edit.zoom.drag(from: edit.zoom.middle, by: CGSize(width: 1000, height: 1000), size: size, in: edit.frame)
        edit.rest()
        try await settle()
        let corner = try #require(edit.closeInSight)
        #expect(corner.place.origin == .zero && difference(corner, pixels) < 2)

        // A sketch cannot show the sharpness, so the last part stays. Of another light it would be wrong.
        edit.move(.sharpness, to: 80)
        #expect(edit.closeInSight != nil)
        edit.move(.exposure, to: 80)
        #expect(edit.closeInSight == nil)
        edit.letGo()
        try await settle()
        #expect(edit.closeInSight?.shown.set.exposure == 80)
        edit.stage = .before
        #expect(!edit.zoom.isOn && edit.closeInSight == nil)
        edit.toggleClose()
        #expect(edit.stage == .after && edit.zoom.isOn)
        edit.startCropping()
        #expect(!edit.zoom.isOn)
        edit.toggleClose()
        #expect(edit.zoom.isOn && !edit.isCropping)
        try await settle()
        edit.frame = CGSize(width: 9000, height: 9000)
        try await settle()
        #expect(edit.closeInSight?.place == CGRect(origin: .zero, size: size))
    }

    @Test func aPartOfALeaningPhotoLiesWhereTheFinishedOneHasIt() async throws {
        edit.frame = CGSize(width: 60, height: 50)
        try await open()
        edit.change { ($0.angle, $0.crop) = (35, .init(x: 20_011, y: 30_017, w: 41_237, h: 43_333)) }
        let all = try await pixels(ofAll: edit.values)
        edit.toggleClose()
        for way in [1000.0, -1000] {
            edit.zoom.drag(from: Zoom.centre, by: CGSize(width: way, height: way), size: try #require(edit.finishedSize), in: edit.frame)
            edit.rest()
            try await settle()
            let part = try #require(edit.closeUp)
            #expect(edit.isCloseExact && difference(part, all) < 0.5)
        }
    }

    @Test func aHelperThatStopsLeavesTheActualSize() async throws {
        try await open()
        edit.toggleClose()
        try await settle()
        await edit.simulate(.broken)
        edit.change { $0.exposure = 60 }
        try await settle()
        #expect(edit.state == .stopped && !edit.zoom.isOn)
    }

    @Test func aPointOnTheLineChangesNothing() async throws {
        try await open()
        edit.letGo(try #require(edit.takePoint(.all, at: .init(400, 410), within: 40)))
        try await settle()
        #expect(edit.values.curves[.all].shown.count == 3 && edit.values.isPlain && edit.look == 0 && edit.canUndo)
        edit.reset()
        #expect(edit.values == Adjustments())
        try await settle()
    }

    private func pixels(ofAll set: Adjustments) async throws -> Developed {
        let darkroom = Darkroom(try #require(helper))
        let asset = try #require(edit.file?.asset)
        guard case .read(let bytes) = try folium.readToEdit(capture: photo, asset: asset) else { throw CancellationError() }
        try await darkroom.open(bytes, isRaw: false)
        let made = try await darkroom.finish(set)
        await darkroom.close()
        return made
    }

    /// How far the pixels of a part are from the same ones of the whole picture, on average.
    private func difference(_ part: EditModel.CloseUp, _ all: Developed) -> Double {
        let picture = part.shown.picture
        var sum = 0.0
        for y in 0..<picture.height {
            for x in 0..<picture.width * 3 {
                let there = (y + Int(part.place.minY)) * all.width * 3 + Int(part.place.minX) * 3 + x
                sum += abs(Double(picture.pixels[y * picture.width * 3 + x]) - Double(all.pixels[there]))
            }
        }
        return sum / Double(picture.width * picture.height * 3)
    }
}
