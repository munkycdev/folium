import Foundation

/// A part of the photo at its actual size, where sharpness and noise can be judged.
extension EditModel {
    public struct CloseUp: Sendable {
        public let shown: Shown
        /// Where it is, in pixels of the finished picture.
        public let place: CGRect
    }

    /// What the crop leaves, in pixels of the photo and their parts.
    private var cut: CGSize? {
        guard let frame = after?.picture.frame, after?.isWhole == false else { return nil }
        return CGSize(width: Double(frame.photo[0]) * frame.crop[2], height: Double(frame.photo[1]) * frame.crop[3])
    }

    /// How many pixels the finished picture has.
    public var finishedSize: CGSize? { cut.map { CGSize(width: max(1, $0.width.rounded()), height: max(1, $0.height.rounded())) } }

    /// The part that is in sight, on whole pixels.
    public var placeInSight: CGRect? {
        guard let size = finishedSize, frame.width >= 1, frame.height >= 1 else { return nil }
        let (width, height) = (min(frame.width.rounded(), size.width), min(frame.height.rounded(), size.height))
        let offset = zoom.offset(size: size, in: frame)
        let left = (size.width - width) / 2 - offset.width, top = (size.height - height) / 2 - offset.height
        return CGRect(x: max(0, min(left.rounded(), size.width - width)), y: max(0, min(top.rounded(), size.height - height)), width: width, height: height)
    }

    public var canLookClose: Bool { isReady && !isSmall && after != nil }

    /// Shows the actual size around a place, in shares of the picture, or the whole picture again.
    public func toggleClose(at place: CGPoint = Zoom.centre) {
        if isSmall, !zoom.isOn { return say("The actual size needs the original.") }
        guard zoom.isOn || canLookClose else { return }
        letGoOfMask()
        if !zoom.isOn {
            endCropping()
            (stage, isDark) = (.after, false)
        }
        zoom.toggle(at: place)
        if !zoom.isOn { closeUp = nil }
        rest()
    }

    /// The part at its actual size, unless it shows other values by now. Sharpness and noise cannot be seen in
    /// a sketch, so for them the last one stays until there is another.
    public var closeInSight: CloseUp? {
        guard zoom.isOn, let closeUp else { return nil }
        var set = closeUp.shown.set
        (set.sharpness, set.noise) = (values.sharpness, values.noise)
        return set == values ? closeUp : nil
    }

    /// Whether the part in sight still has to be made.
    var lacksClose: Bool { zoom.isOn && stage == .after && placeInSight != nil && !isCloseExact }

    /// Whether exactly what is in sight is shown at its actual size, with these values.
    public var isCloseExact: Bool { zoom.isOn && closeUp?.shown.set == values && closeUp?.place == placeInSight }

    func makeClose(_ darkroom: Darkroom, _ mine: Int) async throws {
        guard let size = cut, size.width > 0, size.height > 0, let place = placeInSight else { return }
        let set = values
        let part = CropFrame(x: place.minX / size.width, y: place.minY / size.height, w: place.width / size.width, h: place.height / size.height)
        guard let made = try await darkroom.settle(set, over: stored(for: set), part: part) else { return }
        let shown = await Shown.of(made, set, isExact: true, max(made.width, made.height))
        if mine == generation, zoom.isOn { closeUp = CloseUp(shown: shown, place: place) }
    }
}
