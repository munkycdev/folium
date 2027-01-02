import Foundation
@testable import FoliumKit
import Testing

/// The frame of the crop, without a photo and without the helper.
struct CropFrameTests {
    private let straight = Leaning(width: 6000, height: 4000, tenths: 0)
    private let leaning = Leaning(width: 6000, height: 4000, tenths: 70)

    private func isNear(_ one: CropFrame, _ other: CropFrame, _ by: Double = 0.0005) -> Bool {
        abs(one.x - other.x) < by && abs(one.y - other.y) < by && abs(one.w - other.w) < by && abs(one.h - other.h) < by
    }

    @Test func aCornerKeepsTheShapeAndTheOppositeCorner() {
        let small = straight.drag(.all, .bottomRight, by: CGSize(width: -0.25, height: -0.25), keepsShape: true)
        #expect(isNear(small, CropFrame(x: 0, y: 0, w: 0.75, h: 0.75)))
        let other = straight.drag(small, .topLeft, by: CGSize(width: 0.25, height: 0.25), keepsShape: true)
        #expect(isNear(other, CropFrame(x: 0.25, y: 0.25, w: 0.5, h: 0.5)))
        // It grows no further than one side goes.
        let large = straight.drag(other, .bottomRight, by: CGSize(width: 2, height: 2), keepsShape: true)
        #expect(isNear(large, CropFrame(x: 0.25, y: 0.25, w: 0.75, h: 0.75)))
    }

    @Test func aSideKeepsTheShapeAroundTheMiddleOrMovesAlone() {
        let start = CropFrame(x: 0.25, y: 0.25, w: 0.5, h: 0.5)
        #expect(isNear(straight.drag(start, .right, by: CGSize(width: 0.1, height: 0.3), keepsShape: true),
                       CropFrame(x: 0.25, y: 0.2, w: 0.6, h: 0.6)))
        #expect(isNear(straight.drag(start, .right, by: CGSize(width: 0.1, height: 0.3), keepsShape: false),
                       CropFrame(x: 0.25, y: 0.25, w: 0.6, h: 0.5)))
        #expect(isNear(straight.drag(start, .topLeft, by: CGSize(width: -0.1, height: -0.9), keepsShape: false),
                       CropFrame(x: 0.15, y: 0, w: 0.6, h: 0.75)))
    }

    @Test func theInsideMovesAndGoesAlongTheEdge() {
        let start = CropFrame(x: 0.25, y: 0.25, w: 0.5, h: 0.5)
        let moved = straight.drag(start, .inside, by: CGSize(width: 0.1, height: -0.05), keepsShape: true)
        #expect(isNear(moved, CropFrame(x: 0.35, y: 0.2, w: 0.5, h: 0.5)))
        #expect(isNear(straight.drag(start, .inside, by: CGSize(width: 0.9, height: 0.1), keepsShape: true),
                       CropFrame(x: 0.5, y: 0.35, w: 0.5, h: 0.5)))
    }

    /// At an edge nothing moves, however often somebody tries and however small the photo is.
    @Test func aDragThatCannotGoAnywhereChangesNothing() {
        for photo in [straight, Leaning(width: 30, height: 20, tenths: 0)] {
            var frame = CropFrame.all
            for _ in 0..<20 { frame = CropFrame(photo.drag(frame, .inside, by: CGSize(width: 0.3, height: -0.2), keepsShape: true).crop) }
            #expect(frame.crop == CropFrame.all.crop)
        }
    }

    @Test func aFrameNeverVanishes() {
        for handle in CropHandle.allCases where handle != .inside {
            for keepsShape in [true, false] {
                let way = CGSize(width: -3 * handle.side.x, height: -3 * handle.side.y)
                let small = straight.drag(.all, handle, by: way, keepsShape: keepsShape)
                #expect(small.w * 6000 > 199 && small.h * 4000 > 199, "\(handle) \(keepsShape)")
            }
        }
    }

    /// Whatever the hand does, the frame stays on the photo, and a side that is not held stays.
    @Test func noDragLeavesAPhotoThatLeans() {
        var random = SystemRandomNumberGenerator()
        for tenths in [-150, -33, 1, 70, 150] {
            for (width, height) in [(6000.0, 4000.0), (3000, 4000), (8000, 2000)] {
                let photo = Leaning(width: width, height: height, tenths: tenths)
                var frame = photo.fitted(.all)
                #expect(photo.holds(frame))
                for _ in 0..<300 {
                    let handle = CropHandle.allCases.randomElement(using: &random)!
                    let way = CGSize(width: .random(in: -0.5...0.5, using: &random), height: .random(in: -0.5...0.5, using: &random))
                    let keepsShape = Bool.random(using: &random)
                    let new = photo.drag(frame, handle, by: way, keepsShape: keepsShape)
                    #expect(photo.holds(new) && new.w > 0 && new.h > 0)
                    if keepsShape { #expect(abs(photo.shape(new) / photo.shape(frame) - 1) < 0.001) }
                    if handle == .right, !keepsShape { #expect(isNear(CropFrame(x: new.x, y: new.y, w: 0, h: new.h), CropFrame(x: frame.x, y: frame.y, w: 0, h: frame.h))) }
                    frame = new
                }
            }
        }
    }

    @Test func aPhotoThatLeansMakesTheFrameSmallerAroundItsMiddle() {
        let start = CropFrame(x: 0, y: 0, w: 0.8, h: 0.8)
        let fitted = leaning.fitted(start)
        #expect(leaning.holds(fitted) && !leaning.holds(start) && fitted.w < 0.8)
        #expect(abs(fitted.middle.x - 0.4) < 1e-9 && abs(fitted.middle.y - 0.4) < 1e-9)
        #expect(leaning.fitted(fitted) == fitted, "what fits stays as it is")
        // A bit more would not fit.
        let more = CropFrame(x: 0.4 - fitted.w * 0.505, y: 0.4 - fitted.h * 0.505, w: fitted.w * 1.01, h: fitted.h * 1.01)
        #expect(!leaning.holds(more))
    }

    @Test func theLeaningPhotoReachesBeyondItself() {
        #expect(isNear(straight.reach, .all))
        let reach = leaning.reach
        #expect(reach.x < 0 && reach.y < 0 && abs(reach.middle.x - 0.5) < 1e-9)
        // 6000 * cos 7° + 4000 * sin 7°, and the other way round.
        #expect(abs(reach.w * 6000 - 6442.75) < 0.1 && abs(reach.h * 4000 - 4701.4) < 0.1)
    }

    @Test func aQuarterTurnTakesTheFrameAlong() {
        let corner = CropFrame(x: 0.1, y: 0, w: 0.3, h: 0.2)
        #expect(isNear(corner.turned(clockwise: true), CropFrame(x: 0.8, y: 0.1, w: 0.2, h: 0.3)))
        #expect(isNear(corner.turned(clockwise: false), CropFrame(x: 0, y: 0.6, w: 0.2, h: 0.3)))
        #expect(isNear(corner.turned(clockwise: true).turned(clockwise: false), corner))
        // The same holds for one on a photo that leans.
        let fitted = leaning.fitted(CropFrame(x: -0.02, y: 0.3, w: 0.5, h: 0.6))
        #expect(Leaning(width: 4000, height: 6000, tenths: 70).holds(fitted.turned(clockwise: true)))
    }

    @Test func anotherShapeKeepsThePlaceAndTheArea() {
        let start = CropFrame(x: 0.3, y: 0.3, w: 0.2, h: 0.2)
        let square = straight.reshaped(start, to: 1)
        #expect(abs(square.w * 6000 - square.h * 4000) < 0.1 && abs(square.w * square.h - 0.04) < 1e-6)
        #expect(abs(square.middle.x - 0.4) < 1e-9 && abs(square.middle.y - 0.4) < 1e-9)
    }
}
