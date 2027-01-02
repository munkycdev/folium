import Foundation

/// Turning a photo, and the frame of its crop (ADR 035).
extension EditModel {
    /// The photo as it stands and leans with these values. Nil before there is a picture of it.
    private func leaning(_ set: Adjustments) -> Leaning? {
        size.map { size in
            let stands = set.turns % 2 == 1
            return Leaning(width: stands ? size.height : size.width, height: stands ? size.width : size.height, tenths: set.angle)
        }
    }

    /// The crop, smaller if the photo leans too far for it.
    func fitted(_ crop: Adjustments.Crop?, _ set: Adjustments) -> Adjustments.Crop? {
        guard let crop, let leaning = leaning(set) else { return crop }
        return leaning.fitted(CropFrame(crop)).crop
    }

    /// Where the frame is, also if nobody has moved it. Only a picture can say that, so for a moment after
    /// another shape was chosen it is not known.
    public var cropFrame: CropFrame? {
        if let crop = values.crop { return CropFrame(crop) }
        // Every picture says where that of the photo itself is.
        if values.ratio.shape == nil { return ownFrame }
        guard let after, after.set.crop == nil, after.set.ratio == values.ratio, stands(after) else { return nil }
        return CropFrame(after.picture.frame.crop)
    }

    /// The frame as it lies over the picture that is on the page.
    public var drawnFrame: CropFrame? {
        guard let after else { return nil }
        let isSameWay = after.set.turns == values.turns
        return (isSameWay ? cropFrame : nil) ?? CropFrame(after.picture.frame.crop)
    }

    /// Whether the photo of a picture stands and leans as it is set.
    private func stands(_ shown: Shown) -> Bool { (shown.set.turns, shown.set.angle) == (values.turns, values.angle) }

    /// Where the frame of the photo is without a crop and without another shape.
    private var ownFrame: CropFrame? { after.flatMap { stands($0) ? CropFrame($0.picture.frame.own) : nil } }

    /// How far the photo on the page reaches around the upright one.
    public var cropReach: CropFrame? {
        guard let after, after.isWhole else { return nil }
        return leaning(after.set)?.reach
    }

    /// Whether the photo can be turned and cropped: its size is known.
    public var canCrop: Bool { isReady && size != nil }

    /// Shows the whole photo with the frame over it.
    public func startCropping() {
        guard canCrop, !isCropping else { return }
        letGo()
        (stage, isDark) = (.after, false)
        zoom.end()
        masking.close()
        (isCropping, croppingSteps, croppingStarts) = (true, 0, [0: values])
        sketch()
    }

    /// Shows what is left.
    public func endCropping() {
        guard isCropping else { return }
        letGo()
        (isCropping, croppingStarts) = (false, [:])
        sketch()
    }

    /// Leaves the crop, the turns and the angle as they were before. Light and colour stay.
    public func cancelCropping() {
        // What the hand or a key still does is a step like the others.
        letGo()
        guard let old = croppingStarts.filter({ $0.key <= croppingSteps }).max(by: { $0.key < $1.key })?.value else { return endCropping() }
        endCropping()
        change { $0 = $0.framed(as: old) }
    }

    /// What the hand took: the frame as it was, on which page, and how the photo stood.
    public struct Grip: Equatable, Sendable {
        let frame: CropFrame
        let page: Int
        let turns: Int
    }

    /// The hand takes the frame. Nil while the page still shows the photo another way.
    public func grip() -> Grip? {
        endNudge()
        guard isCropping, let after, stands(after), let frame = cropFrame else { return nil }
        return Grip(frame: frame, page: generation, turns: values.turns)
    }

    /// The hand draws the frame. Nothing is stored before it lets go.
    public func draw(_ handle: CropHandle, _ grip: Grip, by way: CGSize) {
        guard grip.page == generation, grip.turns == values.turns, state == .ready, isCropping, let leaning = leaning(values) else { return }
        hand = .crop
        let new = leaning.drag(grip.frame, handle, by: way, keepsShape: values.ratio != .free).crop
        // Whoever only touches it has set nothing.
        if values.crop == nil, new == grip.frame.crop { return }
        values.crop = tidied(values.ratio, new, own: ownFrame)
    }

    /// Nothing, if the frame is where it would be without a crop.
    private func tidied(_ ratio: Adjustments.Ratio, _ crop: Adjustments.Crop, own: CropFrame?) -> Adjustments.Crop? {
        guard ratio == .asShot, let own = own?.crop else { return crop }
        return [crop.x - own.x, crop.y - own.y, crop.w - own.w, crop.h - own.h].allSatisfy { abs($0) <= 2 } ? nil : crop
    }

    /// Moves the frame by a hundredth of the photo. A key that is held is one step.
    public func nudge(right: Int, down: Int, isRepeated: Bool = false) {
        if !isRepeated { endNudge() }
        guard !isMoving || nudging != nil, isCropping, let after, stands(after), let frame = cropFrame else { return }
        draw(.inside, Grip(frame: frame, page: generation, turns: values.turns), by: CGSize(width: Double(right) / 100, height: Double(down) / 100))
        endNudgeSoon()
    }

    func endNudgeSoon() {
        nudging?.cancel()
        nudging = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { endNudge() }
        }
    }

    /// What the arrow keys did is done.
    func endNudge() { if nudging != nil { letGo() } }

    /// Another shape stays where the frame is, and one that nobody has moved is the largest around the
    /// middle again. *As shot* brings the whole photo back.
    public func choose(_ ratio: Adjustments.Ratio) {
        endNudge()
        let (frame, leaning) = (cropFrame, leaning(values))
        change { set in
            if ratio == .asShot {
                set.crop = nil
            } else if ratio == .free {
                // It starts as the frame that is there. That of the photo itself needs no crop.
                // Right after another shape was chosen no picture shows its frame yet.
                if let shape = set.ratio.shape { set.crop = set.crop ?? frame?.crop ?? leaning?.largest(shape).crop }
            } else if let crop = set.crop, let shape = ratio.shape, let leaning {
                set.crop = leaning.reshaped(CropFrame(crop), to: shape).crop
            }
            set.ratio = ratio
        }
    }

    /// Lets each side of the frame move alone, or gives it the shape of the photo again, in the same place.
    public func setFree(_ isFree: Bool) {
        guard !isFree else { return choose(.free) }
        endNudge()
        let (own, leaning) = (ownFrame, leaning(values))
        change { set in
            set.ratio = .asShot
            guard let crop = set.crop, let leaning else { return }
            let shape = leaning.shape(own ?? .all)
            let isSo = abs(leaning.shape(CropFrame(crop)) / shape - 1) < 0.0001
            set.crop = tidied(.asShot, isSo ? crop : leaning.reshaped(CropFrame(crop), to: shape).crop, own: own)
        }
    }

    /// Turns the photo by a quarter, and the crop with it. A shape that has one direction begins anew
    /// around the middle.
    public func turn(clockwise: Bool) {
        change { set in
            set.turns = (set.turns + (clockwise ? 1 : 3)) % 4
            let goesAlong = set.ratio != .fourFive && set.ratio != .wide
            set.crop = goesAlong ? set.crop.map { CropFrame($0).turned(clockwise: clockwise).crop } : nil
        }
    }
}
