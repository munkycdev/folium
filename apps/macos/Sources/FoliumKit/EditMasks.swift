import FoliumBindings
import Foundation

/// The masks on the page: which one is open, and what the hand does with it (ADR 036).
extension EditModel {
    public enum MaskTool: String, Sendable { case gradient, oval }

    /// What a drag on the photo does while a mask is open.
    public enum MaskWork: String, CaseIterable, Identifiable, Sendable {
        case shape, paint, takeAway
        public var id: Self { self }
        public var title: String { self == .takeAway ? "Take away" : rawValue.capitalized }
    }

    public struct Brush: Equatable, Sendable {
        /// From 1 to 100. The steps are finer where the brush is small.
        public var size = 50 { didSet { size = max(1, min(size, 100)) } }
        public var softness = 50 { didSet { softness = max(0, min(softness, 100)) } }
        public var strength = 100 { didSet { strength = max(1, min(strength, 100)) } }

        /// Half its width, in hundred-thousandths of the width of the photo.
        public var radius: Int { 60 + size * size * 12 / 10 }
    }

    /// All that the page knows of masks beside their values.
    public struct Masking: Sendable {
        /// The mask whose sliders and handles are shown.
        var open: Int64?
        /// A drag on the photo draws this.
        public internal(set) var waiting: MaskTool?
        public internal(set) var work = MaskWork.shape
        public var brush = Brush()
        /// Whether somebody wants to see at all times what the mask covers.
        public var showsVeil = false
        /// The space bar is down: at the actual size a drag moves the photo, and no mask.
        public var movesPhoto = false
        /// The strokes of the open file, and of states that could not be stored.
        var strokes: [Int64: PaintedStroke] = [:]
        /// Those that the catalog has.
        var stored: Set<Int64> = []
        /// The stroke under the hand, which is not thinned yet, and how much of it there is.
        var live: Int64?
        /// The strokes since the last *Undo*, and how many of these steps the catalog has not answered yet. A stroke
        /// that ends sooner is stored after that.
        var fresh: [Int64] = [], waitsForStep = 0, ended: MaskGrip?
        var count: Int { live.flatMap { strokes[$0]?.points.count } ?? 0 }

        /// Closes everything for another photo. The brush and the strokes stay.
        mutating func close() { (open, waiting, live, work, movesPhoto) = (nil, nil, nil, .shape, false) }
    }

    /// The open mask. None while the crop is set.
    public var mask: Adjustments.Mask? { masking.open.flatMap { id in isCropping ? nil : values.masks.first { $0.id == id } } }

    /// How a place on the picture leads to the photo. Nil before there is a picture, and if another program
    /// has corrected its perspective.
    public var photoWay: PhotoWay? {
        guard let after, !after.isWhole, after.set.framed(as: values) == after.set else { return nil }
        return PhotoWay(after.picture.frame.place)
    }

    /// How many masks of another program the photo has, and how many more there can be.
    public var othersMasks: Int { after?.picture.frame.others ?? 0 }
    public var roomForMasks: Int { max(0, 16 - othersMasks - values.masks.count) }
    /// Whether masks can be drawn on this photo.
    public var canDrawMasks: Bool { isReady && (after?.picture.frame.place != nil || after == nil) }
    public var canAddMask: Bool { canDrawMasks && after != nil && roomForMasks > 0 }

    /// The mask whose veil lies over the picture. While a slider is held nothing covers the photo, and what does
    /// nothing yet can only be seen this way.
    public var veiled: Int64? {
        guard let mask, stage == .after else { return nil }
        if case .slider = hand { return nil }
        return masking.showsVeil || isHoldingMask || mask.isIdle ? mask.id : nil
    }

    /// Whether the photo shows the open mask, or waits for a new one.
    public var showsMask: Bool { isReady && stage == .after && !isCropping && !isDark && (mask != nil || masking.waiting != nil) }

    private var isHoldingMask: Bool { if case .mask = hand { true } else { false } }

    // MARK: Open and close

    public func openMask(_ id: Int64?) {
        guard id != masking.open || masking.waiting != nil else { return }
        letGo()
        masking.close()
        if let id, let mask = values.masks.first(where: { $0.id == id }) {
            endCropping()
            (stage, isDark) = (.after, false)
            (masking.open, masking.work) = (id, mask.shape == nil ? .paint : .shape)
        }
        sketch()
        rest()
    }

    /// A mask comes with the next drag on the photo.
    public func startMask(_ tool: MaskTool) {
        guard canAddMask, masking.waiting != tool else { return masking.waiting = nil }
        openMask(nil)
        endCropping()
        (stage, isDark) = (.after, false)
        masking.waiting = tool
    }

    /// An empty mask that can be painted at once.
    public func startBrush() {
        guard canAddMask else { return }
        openMask(nil)
        let new = Adjustments.Mask(name: freeName("Brush"))
        change { $0.masks.append(new) }
        openMask(new.id)
    }

    /// Leaves what is half done: first the drawing, then the mask. False if there was nothing to leave.
    public func leaveMask() -> Bool {
        if masking.waiting != nil {
            masking.waiting = nil
            return true
        }
        guard mask != nil else { return false }
        openMask(nil)
        return true
    }

    public func work(_ work: MaskWork) {
        guard let mask, work != .shape || mask.shape != nil else { return }
        letGo()
        masking.work = work
    }

    private func freeName(_ kind: String) -> String {
        var number = 1
        while values.masks.contains(where: { $0.name == "\(kind) \(number)" }) { number += 1 }
        return "\(kind) \(number)"
    }

    public func showVeil(_ shows: Bool) {
        masking.showsVeil = shows
        sketch()
    }

    // MARK: Changes of a whole mask

    public func changeName(ofMask id: Int64, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { change { $0[mask: id].name = String(name.prefix(80)) } }
    }

    public func invert(_ id: Int64) { change { if !$0[mask: id].isEmpty { $0[mask: id].isInverted.toggle() } } }

    public func switchOff(_ id: Int64) { change { $0[mask: id].isOff.toggle() } }

    public func duplicate(_ id: Int64) {
        guard roomForMasks > 0, let index = values.masks.firstIndex(where: { $0.id == id }) else { return }
        let old = values.masks[index]
        let name = old.name + " copy"
        var new = Adjustments.Mask(name: values.masks.contains { $0.name == name } ? freeName(name) : name, shape: old.shape)
        (new.strokes, new.isOff, new.isInverted) = (old.strokes, old.isOff, old.isInverted)
        (new.amount, new.values) = (old.amount, old.values)
        change { $0.masks.insert(new, at: index + 1) }
        openMask(new.id)
    }

    /// Takes it out of the edit. *Undo* brings it back.
    public func remove(_ id: Int64) { change { $0.masks.removeAll { $0.id == id } } }

    // MARK: Drawing

    /// What the hand has taken of a mask, and where it began.
    public struct MaskGrip: Equatable, Sendable {
        let page: Int
        let start: Adjustments.Mask.Place
        enum Kind: Equatable, Sendable {
            /// A new one is drawn. It gets its number with the first movement.
            case new(MaskTool, id: Int64, name: String)
            case handle(MaskHandle, Adjustments.Mask, away: Int)
            case stroke(Int64, of: Int64)
        }
        let kind: Kind
        /// Whether it draws a mask that there was not before.
        public var isNew: Bool { if case .new = kind { true } else { false } }
        /// How far the handle that turns stood off when it was taken. It stays on its side.
        public var away: Int? { if case .handle(_, _, let away) = kind { away } else { nil } }
    }

    /// The hand begins to draw the mask that is waited for.
    public func drawMask(at place: Adjustments.Mask.Place) -> MaskGrip? {
        guard state == .ready, let tool = masking.waiting else { return nil }
        endNudge()
        return MaskGrip(page: generation, start: place, kind: .new(tool, id: .number(), name: freeName(tool.rawValue.capitalized)))
    }

    /// It takes a handle of the open mask. `away` is how far the one that turns stands off.
    public func takeMask(_ handle: MaskHandle, at place: Adjustments.Mask.Place, away: Int) -> MaskGrip? {
        endNudge()
        guard state == .ready, let mask, mask.shape != nil else { return nil }
        return MaskGrip(page: generation, start: place, kind: .handle(handle, mask, away: away))
    }

    /// It sets the brush on the photo. `isOpposite` paints instead of taking away, and the other way round.
    public func startStroke(at place: Adjustments.Mask.Place, isOpposite: Bool = false) -> MaskGrip? {
        endNudge()
        guard state == .ready, let mask, masking.work != .shape else { return nil }
        endStroke()
        // A copy of a mask has the same strokes.
        let painted = Set(values.masks.flatMap(\.strokes)).reduce(0) { $0 + (masking.strokes[$1]?.points.count ?? 0) / 2 }
        guard painted + Stroke.most <= Stroke.mostOfAll else {
            say("There is no more room for strokes on this photo. Take a painted mask away first.")
            return nil
        }
        let takesAway = (masking.work == .takeAway) != isOpposite
        let brush = masking.brush
        // What is inverted comes after the strokes. So there the opposite does what the hand wants.
        let id = Int64.number()
        masking.strokes[id] = PaintedStroke(id: id, radius: Int32(brush.radius), softness: Int32(brush.softness), strength: Int32(brush.strength),
                                            takesAway: takesAway != mask.isInverted, points: [Int32(place.x), Int32(place.y)])
        (masking.live, masking.ended) = (id, nil)
        masking.fresh.append(id)
        hand = .mask(mask.id)
        values[mask: mask.id].strokes.append(id)
        seeChanges()
        sketch()
        return MaskGrip(page: generation, start: place, kind: .stroke(id, of: mask.id))
    }

    /// The hand moves to another place. `isHeld` says that Shift is down.
    public func pull(_ grip: MaskGrip, to place: Adjustments.Mask.Place, isHeld: Bool = false) {
        guard grip.page == generation, state == .ready || state == .stopped && isMoving else { return }
        let way = Adjustments.Mask.Place(place.x - grip.start.x, place.y - grip.start.y)
        switch grip.kind {
        case .new(let tool, let id, let name):
            guard let shape = Adjustments.Mask.Shape.drawn(tool, from: grip.start, to: place, isHeld: isHeld) else { return }
            if masking.waiting == tool {
                guard roomForMasks > 0 else { return }
                values.masks.append(.init(id: id, name: name, shape: shape))
                masking.close()
                masking.open = id
            }
            // It may have been taken back meanwhile.
            guard masking.open == id, hand == .mask(id) || !isMoving else { return }
            values[mask: id].shape = shape
            hand = .mask(id)
        case .handle(let handle, let old, let away):
            guard let shape = old.shape, values.masks.contains(where: { $0.id == old.id }) else { return }
            if way == .init(0, 0), hand == nil { return }
            hand = .mask(old.id)
            values[mask: old.id].shape = shape.dragged(handle, by: way, away: away, isHeld: isHeld)
        case .stroke(let id, _):
            guard masking.live == id, let stroke = masking.strokes[id] else { return }
            let last = stroke.points.suffix(2).map(Double.init)
            // Nobody sees a smaller step, and every point takes time.
            guard hypot(Double(place.x) - last[0], Double(place.y) - last[1]) >= max(20, Double(stroke.radius) / 20) else { return }
            masking.strokes[id]?.points += [Int32(place.x), Int32(place.y)]
        }
        seeChanges()
        sketch()
    }

    public func letGo(_ grip: MaskGrip) {
        if case .stroke = grip.kind, masking.waitsForStep > 0, hand != nil, grip.page == generation { return masking.ended = grip }
        letGo(on: grip.page)
    }

    /// The catalog has answered an *Undo* or something like it.
    func stepIsDone() {
        masking.waitsForStep -= 1
        guard masking.waitsForStep == 0, let grip = masking.ended else { return }
        masking.ended = nil
        letGo(grip)
    }

    /// The photo is shown another way, and its handles go in the middle of a drag.
    func letGoOfMask() { if isHoldingMask { letGo() } }

    /// The stroke under the hand gets its final form, before anything is stored. False if there is none.
    @discardableResult func endStroke() -> Bool {
        guard let id = masking.live, let drawn = masking.strokes[id] else { return false }
        masking.live = nil
        let new = Int64.number()
        var stroke = drawn
        (stroke.id, stroke.points) = (new, Stroke.thinned(drawn.points, within: Double(drawn.radius) / 20))
        masking.strokes[new] = stroke
        masking.strokes[id] = nil
        masking.fresh = masking.fresh.map { $0 == id ? new : $0 }
        for mask in values.masks.indices {
            values.masks[mask].strokes = values.masks[mask].strokes.map { $0 == id ? new : $0 }
        }
        return true
    }

    /// What the hand does to a mask by now goes onto what came back from the catalog, and nothing else of it.
    func keepHeld(_ id: Int64, of newer: Adjustments) {
        guard var mask = newer.masks.first(where: { $0.id == id }) else { return }
        let index = values.masks.firstIndex { $0.id == id }
        if masking.live != nil {
            let new = mask.strokes.filter(masking.fresh.contains)
            mask = index.map { values.masks[$0] } ?? mask
            mask.strokes = (index == nil ? [] : mask.strokes) + new
        } else if let index {
            let shape = mask.shape
            mask = values.masks[index]
            mask.shape = shape
        }
        if let index { values.masks[index] = mask } else { values.masks.append(mask) }
    }

    /// Moves the open gradient or oval by a hundredth of the width. A key that is held is one step.
    public func nudgeMask(right: Int, down: Int, isRepeated: Bool = false) {
        if !isRepeated { endNudge() }
        guard state == .ready, !isMoving || nudging != nil, let mask, let shape = mask.shape, let place = photoWay else { return }
        // Left is where the eye says it is, also on a photo that was turned.
        let (from, to) = (place.onPhoto(.zero), place.onPhoto(CGPoint(x: Double(right) / 1000, y: Double(down) / 1000)))
        let (x, y) = (Double(to.x - from.x), Double(to.y - from.y))
        let length = max(1, hypot(x, y))
        hand = .mask(mask.id)
        values[mask: mask.id].shape = shape.dragged(.middle, by: .init(Int((x / length * 1000).rounded()), Int((y / length * 1000).rounded())), away: 0)
        seeChanges()
        sketch()
        endNudgeSoon()
    }

    /// The strokes that these values name, for another helper.
    func strokes(of set: Adjustments) -> [PaintedStroke] {
        set.masks.flatMap(\.strokes).compactMap { masking.strokes[$0] }
    }
}

extension Setting {
    /// The sliders of a mask, with the names and the ranges of those for the whole photo.
    public static func of(mask id: Int64) -> [Setting] {
        func one(_ like: Setting, _ value: WritableKeyPath<Adjustments, Int> & Sendable) -> Setting {
            Setting("mask-\(id)-\(like.id)", like: like, part: "mask-\(like.id)", value: value)
        }
        return [one(.exposure, \.[mask: id].values.exposure), one(.contrast, \.[mask: id].values.contrast),
                one(.highlights, \.[mask: id].values.highlights), one(.shadows, \.[mask: id].values.shadows),
                one(.whites, \.[mask: id].values.whites), one(.blacks, \.[mask: id].values.blacks),
                one(.temperature, \.[mask: id].values.temperature), one(.tint, \.[mask: id].values.tint),
                one(.saturation, \.[mask: id].values.saturation)]
    }

    public static func amount(ofMask id: Int64) -> Setting {
        Setting("mask-\(id)-amount", "Amount", 0...100, part: "mask-amount", nothing: 100, value: \.[mask: id].amount)
    }

    public static func softness(ofMask id: Int64) -> Setting {
        Setting("mask-\(id)-softness", "Edge", 0...100, part: "mask-softness", nothing: 50, value: \.[mask: id].softness)
    }
}
