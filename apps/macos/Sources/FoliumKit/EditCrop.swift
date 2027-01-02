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

    /// Where the frame is, also if nobody has moved it.
    public var cropFrame: CropFrame? {
        if let crop = values.crop { return CropFrame(crop) }
        return after.map { shown in
            let crop = shown.picture.frame.crop
            return CropFrame(x: crop[0], y: crop[1], w: crop[2], h: crop[3])
        }
    }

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
        (isCropping, beforeCropping) = (true, values)
        sketch()
    }

    /// Shows what is left.
    public func endCropping() {
        guard isCropping else { return }
        letGo()
        (isCropping, beforeCropping) = (false, nil)
        sketch()
    }

    /// Leaves the crop, the turns and the angle as they were before. Light and colour stay.
    public func cancelCropping() {
        guard let old = beforeCropping else { return }
        endCropping()
        change { $0 = $0.framed(as: old) }
    }

    /// The hand draws the frame from where it was when it took it. Nothing is stored before it lets go.
    public func draw(_ handle: CropHandle, from start: CropFrame, by way: CGSize, on page: Int) {
        guard page == generation, state == .ready, isCropping, let leaning = leaning(values) else { return }
        isDrawing = true
        let new = leaning.drag(start, handle, by: way, keepsShape: values.ratio != .free).crop
        // Whoever only touches it has set nothing.
        if values.crop == nil, new == start.crop { return }
        values.crop = new
    }

    /// Moves the frame by a hundredth of the photo.
    public func nudge(right: Int, down: Int) {
        guard isCropping, !isMoving, let frame = cropFrame, let leaning = leaning(values) else { return }
        let new = leaning.drag(frame, .inside, by: CGSize(width: Double(right) / 100, height: Double(down) / 100), keepsShape: true).crop
        if new != frame.crop { change { $0.crop = new } }
    }

    /// Another shape stays where the frame is. *As shot* brings the whole photo back.
    public func choose(_ ratio: Adjustments.Ratio) {
        let (frame, leaning) = (cropFrame, leaning(values))
        change { set in
            set.ratio = ratio
            if ratio == .asShot {
                set.crop = nil
            } else if ratio == .free {
                set.crop = set.crop ?? frame?.crop
            } else if let crop = set.crop, let shape = ratio.shape, let leaning {
                set.crop = leaning.reshaped(CropFrame(crop), to: shape).crop
            }
        }
    }

    /// Lets each side of the frame move alone, or gives it the shape of the photo again, in the same place.
    public func setFree(_ isFree: Bool) {
        guard !isFree else { return choose(.free) }
        let leaning = leaning(values)
        change { set in
            set.ratio = .asShot
            if let crop = set.crop, let leaning { set.crop = leaning.reshaped(CropFrame(crop), to: leaning.width / leaning.height).crop }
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
