import AppKit
import FoliumKit
import SwiftUI

// Masks: their group in the panel, and what lies over the photo (ADR 036). The mockup has none of it, so it
// follows the other groups and the frame of the crop.

/// New masks, those that there are, and the sliders of the open one.
struct MaskPanel: View {
    let edit: EditModel
    @Binding var asking: Asking?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                new("Gradient", "mask-gradient", help: "Changes the photo from one side on", isOn: edit.masking.waiting == .gradient) { edit.startMask(.gradient) }
                new("Oval", "mask-oval", help: "Changes what lies inside of an oval", isOn: edit.masking.waiting == .oval) { edit.startMask(.oval) }
                new("Brush", "mask-brush", help: "Changes what you paint over", isOn: false) { edit.startBrush() }
            }
            .disabled(!edit.canAddMask)
            .opacity(edit.canAddMask || edit.state == .opening ? 1 : 0.45)
            ForEach(notes, id: \.self) { note($0) }
            let masks = Array(edit.values.masks.enumerated().reversed())
            if !masks.isEmpty {
                VStack(spacing: 3) {
                    ForEach(masks, id: \.element.id) { index, mask in
                        row(mask, "row-\(masks.count - 1 - index)")
                        if mask.id == edit.mask?.id { MaskSettings(edit: edit, mask: mask).padding(.top, 9).padding(.bottom, 12) }
                    }
                }
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var notes: [String] {
        var all: [String] = []
        switch edit.masking.waiting {
        case .gradient: all.append("Drag over the photo, from where it is full to where it ends.")
        case .oval: all.append("Drag over the photo, from the middle outwards.")
        case nil: break
        }
        if edit.after != nil, !edit.canDrawMasks, edit.isReady {
            all.append("Another program has corrected the perspective of this photo. Masks cannot be drawn on it.")
        } else if edit.after != nil, edit.roomForMasks == 0 {
            all.append("A photo can have 16 masks. Remove one to make another.")
        }
        if edit.othersMasks > 0 {
            all.append(edit.othersMasks == 1 ? "The photo has a mask of another program. It stays as it is." : "The photo has \(edit.othersMasks) masks of another program. They stay as they are.")
        }
        return all
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.ui(11.5)).foregroundStyle(Palette.quiet).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }

    private func new(_ name: String, _ part: String, help: String, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(.ui(12, .semibold))
                .foregroundStyle(isOn ? Palette.ink : Palette.ivory)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isOn ? Palette.sage : Color(0x2B302D), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(isOn ? Color(0xA1C3AB) : .white.opacity(0.098)) }
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(help)
        .accessibilityHint("Drawing it needs a pointer")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .part(part)
    }

    private func row(_ mask: Adjustments.Mask, _ part: String) -> some View {
        let sign: Glyph = switch mask.shape { case .line: .adjust; case .oval: .focus; case nil: .pencil }
        let isOpen = mask.id == edit.mask?.id
        return VersionRow(title: mask.isOff ? "\(mask.name) · off" : mask.name, isOn: isOpen, sign: sign, part: part, kind: "mask") {
            edit.openMask(isOpen ? nil : mask.id)
        } menu: {
            Button("Rename…") { asking = .maskName(mask.id) }
            Button("Invert") { edit.invert(mask.id) }.disabled(mask.isEmpty)
            Button(mask.isOff ? "Switch on" : "Switch off") { edit.switchOff(mask.id) }
            Button("Duplicate") { edit.duplicate(mask.id) }.disabled(edit.roomForMasks == 0)
            Button("Remove") { edit.remove(mask.id) }
        }
    }
}

/// What can be set on the open mask.
private struct MaskSettings: View {
    let edit: EditModel
    let mask: Adjustments.Mask

    var body: some View {
        // What is only painted has no shape to move.
        let works = EditModel.MaskWork.allCases.filter { $0 != .shape || mask.shape != nil }
        VStack(spacing: 12) {
            Segments(names: works.map(\.title), chosen: works.firstIndex(of: edit.masking.work) ?? 0,
                     parts: works.map { "mask-work-\($0.rawValue)" }, isWide: true) { edit.work(works[$0]) }
            if edit.masking.work != .shape {
                brush("Size", \.size, 1...100, usual: 50)
                brush("Softness", \.softness, 0...100, usual: 50)
                brush("Strength", \.strength, 1...100, usual: 100)
            } else if case .oval = mask.shape {
                SliderRow(edit: edit, slider: .softness(ofMask: mask.id))
            }
            SwitchRow(title: "Show what it covers", isOn: edit.masking.showsVeil, help: "Red lies over what the mask changes · O", part: "mask-shows") {
                edit.showVeil(!edit.masking.showsVeil)
            }
            Palette.line.frame(height: 1)
            ForEach(Setting.of(mask: mask.id)) { SliderRow(edit: edit, slider: $0) }
            SliderRow(edit: edit, slider: .amount(ofMask: mask.id))
        }
    }

    /// The brush belongs to the page and not to the photo, so nothing of it is a step of *Undo*.
    private func brush(_ title: String, _ value: WritableKeyPath<EditModel.Brush, Int>, _ limits: ClosedRange<Int>, usual: Int) -> some View {
        let now = edit.masking.brush[keyPath: value]
        return ValueRow(title: title, text: "\(now)", part: "brush-\(title.lowercased())", limits: limits, value: now,
                        move: { new, _ in edit.masking.brush[keyPath: value] = new },
                        end: { _, isTwice in if isTwice { edit.masking.brush[keyPath: value] = usual } },
                        step: { edit.masking.brush[keyPath: value] += $0 ? 5 : -5 })
    }
}

// MARK: Over the photo

/// What the open mask covers, its lines and handles, and the brush. It fills the place of the photo, so that a
/// drag may also begin beside it.
struct MaskLayer: View {
    typealias Place = Adjustments.Mask.Place
    let edit: EditModel
    /// Where the whole picture lies. At the actual size most of it is out of sight.
    let frame: CGRect
    /// The drag at work: where it began, and what it took. That is nothing if there was nothing to take.
    private struct Hold { let start: CGPoint, grip: EditModel.MaskGrip? }
    @State private var hold: Hold?
    @State private var pointer: CGPoint?
    @State private var room = CGSize.zero

    /// How far the handle that turns stands off.
    private static let away: CGFloat = 56

    /// In three parts, because older compilers give up on all of it at once.
    var body: some View {
        layers
            .coordinateSpace(.named("mask"))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
            // A key that is let go in another program is never heard of.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in edit.masking.movesPhoto = false }
            .clipped()
            .contentShape(.rect)
            // At the actual size the photo below is what moves.
            .allowsHitTesting(!edit.masking.movesPhoto)
            .part("mask-layer")
            .modifier(Spoken(edit: edit))
    }

    private var layers: some View {
        let isShape = edit.masking.work == .shape && edit.masking.waiting == nil
        return ZStack(alignment: .topLeading) {
            if let after = edit.after, let mask = edit.veiled, after.veiled == mask, !after.veil.isEmpty {
                Veil(shown: after).equatable()
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .allowsHitTesting(false)
                    .part("mask-veil")
            }
            Color.clear
            if let way = edit.photoWay {
                let away = away(way)
                // A new mask is the open one from the first movement on, and the same drag goes on.
                let draws = !isShape || hold?.grip?.isNew == true
                if let mask = edit.mask, let shape = mask.shape {
                    Outline(shape: shape, way: way, frame: frame, away: away).opacity(isShape ? 1 : 0.4)
                    if isShape && !draws { handles(shape, way, away) }
                }
                if draws { area(way) }
            }
        }
    }

    /// What VoiceOver says and does.
    private struct Spoken: ViewModifier {
        let edit: EditModel

        func body(content: Content) -> some View {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityHidden(edit.mask?.shape == nil)
                .accessibilityLabel(edit.mask?.name ?? "")
                .accessibilityHint("The arrow keys move it")
                .accessibilityAction(named: "Move up") { edit.nudgeMask(right: 0, down: -1) }
                .accessibilityAction(named: "Move down") { edit.nudgeMask(right: 0, down: 1) }
                .accessibilityAction(named: "Move to the left") { edit.nudgeMask(right: -1, down: 0) }
                .accessibilityAction(named: "Move to the right") { edit.nudgeMask(right: 1, down: 0) }
        }
    }

    private func onPhoto(_ at: CGPoint, _ way: PhotoWay) -> Place {
        way.onPhoto(CGPoint(x: (at.x - frame.minX) / frame.width, y: (at.y - frame.minY) / frame.height))
    }

    /// Where there is no room for it, the handle stands on the other side of a gradient, or inside of an oval.
    private func away(_ way: PhotoWay) -> Int {
        if let away = hold?.grip?.away { return away }
        guard let shape = edit.mask?.shape else { return 0 }
        let off = Int(Self.away / max(0.001, way.length(100_000, width: frame.width)) * 100_000)
        let at = Outline(shape: shape, way: way, frame: frame, away: off).place(.turn)
        if CGRect(origin: .zero, size: room).insetBy(dx: 8, dy: 8).contains(at) { return off }
        if case .oval(_, let half, _, _) = shape { return -half.x / 2 }
        return -off
    }

    /// Where a new mask is drawn, or painted.
    private func area(_ way: PhotoWay) -> some View {
        Color.clear.contentShape(.rect)
            .overlay(alignment: .topLeading) {
                if edit.masking.waiting == nil, edit.masking.work != .shape, let pointer {
                    let across = max(4, way.length(edit.masking.brush.radius, width: frame.width) * 2)
                    ZStack {
                        Circle().stroke(.black.opacity(0.5), lineWidth: 3)
                        Circle().stroke(Palette.ivory, lineWidth: 1.5)
                        // As much of it is hard.
                        let hard = across * CGFloat(100 - edit.masking.brush.softness) / 100
                        if hard > 6, hard < across - 4 { Circle().stroke(Palette.ivory.opacity(0.45), lineWidth: 1).frame(width: hard, height: hard) }
                    }
                    .frame(width: across, height: across)
                    .offset(x: pointer.x - across / 2, y: pointer.y - across / 2)
                    .allowsHitTesting(false)
                }
            }
            .pointerStyle(.rectSelection)
            .onContinuousHover(coordinateSpace: .named("mask")) { phase in
                if case .active(let place) = phase { pointer = place } else { pointer = nil }
            }
            .gesture(drag(way) { place in
                edit.masking.waiting != nil ? edit.drawMask(at: place) : edit.startStroke(at: place, isOpposite: Self.keys.contains(.option))
            })
    }

    private static var keys: NSEvent.ModifierFlags { NSApp.currentEvent?.modifierFlags ?? [] }

    private func drag(_ way: PhotoWay, _ take: @escaping (Place) -> EditModel.MaskGrip?) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("mask")).onChanged { drag in
            // A drag that SwiftUI has ended by itself leaves its hold behind.
            if hold?.start != drag.startLocation { hold = Hold(start: drag.startLocation, grip: take(onPhoto(drag.startLocation, way))) }
            if pointer != nil { pointer = drag.location }
            guard let grip = hold?.grip, drag.translation != .zero else { return }
            edit.pull(grip, to: onPhoto(drag.location, way), isHeld: Self.keys.contains(.shift))
        }.onEnded { _ in
            if let grip = hold?.grip { edit.letGo(grip) }
            hold = nil
        }
    }

    @ViewBuilder private func handles(_ shape: Adjustments.Mask.Shape, _ way: PhotoWay, _ away: Int) -> some View {
        let outline = Outline(shape: shape, way: way, frame: frame, away: away)
        switch shape {
        case .line:
            // The whole line can be taken, not only its dot.
            ForEach([MaskHandle.from, .to, .middle]) { handle in
                Color.clear.contentShape(outline.line(through: handle).strokedPath(StrokeStyle(lineWidth: 16)))
                    .pointerStyle(.grabIdle)
                    .gesture(take(handle, way))
            }
        case .oval:
            Color.clear.contentShape(outline.oval(1)).pointerStyle(.grabIdle).gesture(take(.middle, way))
        }
        ForEach(shape.handles) { handle in
            let middle = outline.place(handle)
            Circle().fill(handle == .turn ? Color(0x17241C) : Palette.ivory)
                .overlay { Circle().strokeBorder(Palette.ivory, lineWidth: 1.5) }
                .frame(width: 11, height: 11)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
                .part("mask-handle-\(handle.rawValue)")
                .pointerStyle(.grabIdle)
                .gesture(take(handle, way))
                .help(handle == .turn ? "Turns it. Shift keeps it in steps" : "")
                .offset(x: middle.x - 12, y: middle.y - 12)
        }
    }

    private func take(_ handle: MaskHandle, _ way: PhotoWay) -> some Gesture {
        let away = away(way)
        return drag(way) { edit.takeMask(handle, at: $0, away: away) }
    }
}

/// The lines of a gradient or an oval on the picture.
private struct Outline: View {
    let shape: Adjustments.Mask.Shape
    let way: PhotoWay
    let frame: CGRect
    let away: Int

    func place(_ handle: MaskHandle) -> CGPoint {
        let at = way.onPicture(shape.place(of: handle, away: away))
        return CGPoint(x: frame.minX + at.x * frame.width, y: frame.minY + at.y * frame.height)
    }

    /// Across from the direction of a gradient, and longer than every window.
    func line(through handle: MaskHandle) -> Path {
        let (at, middle, turn) = (place(handle), place(.middle), place(.turn))
        let length = max(1, hypot(turn.x - middle.x, turn.y - middle.y))
        let (right, down) = ((turn.x - middle.x) / length * 9_000, (turn.y - middle.y) / length * 9_000)
        return Path { $0.addLines([CGPoint(x: at.x - right, y: at.y - down), CGPoint(x: at.x + right, y: at.y + down)]) }
    }

    /// The edge of an oval, or a smaller one inside of it.
    func oval(_ share: CGFloat) -> Path {
        let (middle, right, bottom) = (place(.middle), place(.right), place(.bottom))
        return Path { path in
            path.addLines((0..<90).map { step in
                let (across, down) = (cos(CGFloat(step) / 45 * .pi) * share, sin(CGFloat(step) / 45 * .pi) * share)
                return CGPoint(x: middle.x + across * (right.x - middle.x) + down * (bottom.x - middle.x),
                               y: middle.y + across * (right.y - middle.y) + down * (bottom.y - middle.y))
            })
            path.closeSubpath()
        }
    }

    var body: some View {
        ZStack {
            switch shape {
            case .line:
                edge(line(through: .from))
                edge(line(through: .to))
                edge(line(through: .middle), dash: [4, 5])
            case .oval(_, _, _, let soft):
                edge(oval(1))
                if soft > 5, soft < 95 { edge(oval(CGFloat(100 - soft) / 100), dash: [4, 5]) }
                edge(Path { $0.addLines([place(.right), place(.turn)]) })
            }
        }
        .mask(alignment: .topLeading) {
            Rectangle().frame(width: frame.width + 80, height: frame.height + 80).offset(x: frame.minX - 40, y: frame.minY - 40)
        }
        .allowsHitTesting(false)
    }

    private func edge(_ path: Path, dash: [CGFloat] = []) -> some View {
        ZStack {
            path.stroke(.black.opacity(0.4), lineWidth: 3)
            path.stroke(Palette.ivory, style: StrokeStyle(lineWidth: dash.isEmpty ? 1.5 : 1, dash: dash))
        }
    }
}

/// The veil of one picture. It is made anew only with another one, and not each time the pointer moves.
private struct Veil: View, Equatable {
    let shown: EditModel.Shown

    nonisolated static func == (one: Veil, other: Veil) -> Bool { one.shown.id == other.shown.id }

    var body: some View {
        if let image = shown.veilImage { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
    }
}

private extension EditModel.Shown {
    /// The veil for macOS, without a copy of it.
    var veilImage: CGImage? {
        guard !veil.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: veil as CFData) else { return nil }
        return CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
