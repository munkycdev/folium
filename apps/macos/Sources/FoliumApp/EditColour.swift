import FoliumKit
import SwiftUI

// The groups of the panel below the crop (ADR 035). The mockup does not have them, so they follow its others.

private extension Color {
    /// The colour at this place of the circle that the sliders for hues go around.
    init(hue: Double, chroma: Double = 0.13, lightness: Double = 0.68) {
        let (red, green, blue) = HueCircle.colour(hue: hue, chroma: chroma, lightness: lightness)
        self.init(red: red, green: green, blue: blue)
    }
}

/// The line from dark to bright, and where black and white begin.
struct CurvePanel: View {
    typealias Channel = Adjustments.Curves.Channel
    let edit: EditModel
    @State private var channel = Channel.all

    var body: some View {
        VStack(spacing: 12) {
            Segments(names: Channel.allCases.map(\.title), chosen: Channel.allCases.firstIndex(of: channel) ?? 0,
                     parts: Channel.allCases.map { "curve-\($0)" }, isWide: true) { channel = Channel.allCases[$0] }
            CurveBox(edit: edit, channel: channel).aspectRatio(1, contentMode: .fit)
            ForEach(Setting.ends) { SliderRow(edit: edit, slider: $0) }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }
}

/// A click makes a point or takes one, a drag moves it, and a double click takes it away.
private struct CurveBox: View {
    typealias Point = Adjustments.Curve.Point
    let edit: EditModel
    let channel: Adjustments.Curves.Channel
    /// The drag at work: where it began, and what it took. That is nothing if there was no room for a point.
    private struct Hold { let start: CGPoint, point: EditModel.Pulled? }
    @State private var hold: Hold?

    /// Room for a point in a corner.
    private static let edge: CGFloat = 7
    /// How far the pointer may be from a point to take it.
    private static let grip: CGFloat = 11

    private var curve: Adjustments.Curve { edit.values.curves[channel] }
    private var colour: Color {
        switch channel {
        case .all: Palette.ivory
        case .red: Color(0xE08275)
        case .green: Color(0x7CC79E)
        case .blue: Color(0x82A9E0)
        }
    }

    var body: some View {
        GeometryReader { space in
            let side = max(1, min(space.size.width, space.size.height) - Self.edge * 2)
            Canvas { context, _ in draw(context, side) }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    // A drag that SwiftUI has ended by itself leaves its hold behind.
                    if hold?.start != drag.startLocation {
                        hold = Hold(start: drag.startLocation, point: edit.takePoint(channel, at: place(drag.startLocation, side), within: units(Self.grip, side)))
                    }
                    guard let point = hold?.point, drag.translation != .zero else { return }
                    edit.pull(point, right: units(drag.translation.width, side), up: -units(drag.translation.height, side))
                }.onEnded { _ in
                    guard let point = hold?.point else { return hold = nil }
                    edit.letGo(point)
                    if NSApp.currentEvent?.clickCount == 2 { edit.removePoint(point) }
                    hold = nil
                })
        }
        .background(Color(0x151917), in: .rect(cornerRadius: 4))
        .part("curve-box")
        .help("Click the line to make a point, and drag it. A double click takes it away")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Curve, \(channel.title)")
        .accessibilityValue(curve.isStraight ? "straight" : "\(curve.shown.count) points")
        .accessibilityAction(named: "Make a point in the middle") {
            edit.change { set in
                let middle = Point(500, Int((curve.brightness(0.5) * 1000).rounded()))
                set.curves[channel] = curve.adding(middle)?.curve ?? curve
            }
        }
        .accessibilityAction(named: "Make it straight") { edit.straighten(channel) }
        .accessibilityChildren {
            ForEach(Array(curve.shown.enumerated()), id: \.offset) { index, point in spoken(index, point) }
        }
    }

    /// A point for VoiceOver. By itself, because older compilers give up on all of it at once.
    private func spoken(_ index: Int, _ point: Point) -> some View {
        let (across, up): (Int, Int) = (point.x / 10, point.y / 10)
        return Rectangle()
            .accessibilityLabel("Point at \(across) percent")
            .accessibilityValue("\(up) percent")
            .accessibilityAdjustableAction { direction in
                let to = Point(point.x, point.y + (direction == .increment ? 20 : -20))
                edit.change { $0.curves[channel] = $0.curves[channel].moving(index, to: to) }
            }
            .accessibilityAction(named: "Take the point away") { edit.removePoint(channel, index) }
    }

    private func units(_ length: CGFloat, _ side: CGFloat) -> Int { Int((length / side * 1000).rounded()) }

    private func place(_ at: CGPoint, _ side: CGFloat) -> Point {
        Point(max(0, min(units(at.x - Self.edge, side), 1000)), max(0, min(1000 - units(at.y - Self.edge, side), 1000)))
    }

    private func draw(_ context: GraphicsContext, _ side: CGFloat) {
        let at = { (x: Double, y: Double) in CGPoint(x: Self.edge + x * side, y: Self.edge + (1 - y) * side) }
        var lines = Path()
        for quarter in 0...4 {
            let share = Double(quarter) / 4
            lines.addLines([at(share, 0), at(share, 1)])
            lines.addLines([at(0, share), at(1, share)])
        }
        context.stroke(lines, with: .color(.white.opacity(0.07)))
        context.stroke(Path { $0.addLines([at(0, 0), at(1, 1)]) }, with: .color(.white.opacity(0.13)))
        // The others can be seen behind it.
        for other in Adjustments.Curves.Channel.allCases where other != channel && !edit.values.curves[other].isStraight {
            context.stroke(line(edit.values.curves[other], at), with: .color(.white.opacity(0.22)))
        }
        context.stroke(line(curve, at), with: .color(colour), lineWidth: 1.5)
        for point in curve.shown {
            let middle = at(Double(point.x) / 1000, Double(point.y) / 1000)
            let dot = Path(ellipseIn: CGRect(x: middle.x - 4, y: middle.y - 4, width: 8, height: 8))
            context.fill(dot, with: .color(Color(0x151917)))
            context.stroke(dot, with: .color(colour), lineWidth: 1.5)
        }
    }

    private func line(_ curve: Adjustments.Curve, _ at: (Double, Double) -> CGPoint) -> Path {
        Path { path in path.addLines((0...100).map { at(Double($0) / 100, curve.brightness(Double($0) / 100)) }) }
    }
}

/// Eight colours one by one.
struct RangesPanel: View {
    typealias Band = Adjustments.Ranges.Band
    let edit: EditModel
    @State private var band = Band.red

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Band.allCases) { one in
                    if one != Band.allCases.first { Spacer(minLength: 0) }
                    swatch(one)
                }
            }
            ForEach(Setting.of(band)) { SliderRow(edit: edit, slider: $0, colours: colours($0)) }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func swatch(_ one: Band) -> some View {
        let (isOn, isChanged) = (one == band, !edit.values.ranges[one].isNothing)
        return Button { band = one } label: {
            VStack(spacing: 3) {
                Circle().fill(Color(hue: one.hue)).frame(width: 16, height: 16)
                    .padding(3)
                    .overlay { Circle().strokeBorder(isOn ? Palette.ivory : .clear, lineWidth: 1.5) }
                Circle().fill(isChanged ? Palette.ivory : .clear).frame(width: 3, height: 3)
            }
            .frame(width: 26, height: 30)
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(one.title)
        .part("range-\(one)")
        .accessibilityLabel(isChanged ? "\(one.title), changed" : one.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func colours(_ slider: Setting) -> [Color] {
        let all = Band.allCases
        let place = all.firstIndex(of: band) ?? 0
        return switch slider.part {
        case "range-hue": [all[(place + all.count - 1) % all.count], band, all[(place + 1) % all.count]].map { Color(hue: $0.hue) }
        case "range-saturation": [Color(hue: band.hue, chroma: 0), Color(hue: band.hue, chroma: 0.17)]
        default: [Color(hue: band.hue, chroma: 0.06, lightness: 0.3), Color(hue: band.hue, chroma: 0.09, lightness: 0.88)]
        }
    }
}

/// A colour over the dark, the middle and the bright parts.
struct GradingPanel: View {
    typealias Part = Adjustments.Grading.Part
    let edit: EditModel
    @State private var part = Part.shadows

    var body: some View {
        VStack(spacing: 12) {
            Segments(names: Part.allCases.map(\.title), chosen: Part.allCases.firstIndex(of: part) ?? 0,
                     parts: Part.allCases.map { "grading-\($0)" }, isWide: true) { part = Part.allCases[$0] }
            ForEach(Setting.of(part)) { SliderRow(edit: edit, slider: $0, colours: colours($0)) }
            SliderRow(edit: edit, slider: .balance)
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func colours(_ slider: Setting) -> [Color] {
        let hue = Double(edit.values.grading[part].hue)
        return slider.part == "grading-hue" ? stride(from: 0, through: 360, by: 30).map { Color(hue: $0) }
            : [Color(hue: hue, chroma: 0), Color(hue: hue, chroma: 0.15)]
    }
}

/// How sharp the photo is, and how much noise it keeps.
struct DetailPanel: View {
    let edit: EditModel

    var body: some View {
        let isRaw = edit.file?.isRaw == true
        VStack(alignment: .leading, spacing: 12) {
            Group {
                SliderRow(edit: edit, slider: isRaw ? .sharpness : .sharpnessOfPicture)
                if isRaw { SliderRow(edit: edit, slider: .noise) }
            }
            .disabled(edit.isSmall)
            .opacity(edit.isSmall ? 0.4 : 1)
            Text(note(isRaw))
                .font(.ui(11.5)).foregroundStyle(Palette.quiet).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .part("detail-note")
            Button { edit.toggleClose() } label: { Signed(edit.zoom.isOn ? "Whole photo" : "Actual size", .search) }
                .buttonStyle(FoliumButtonStyle(isWide: true))
                .disabled(!edit.zoom.isOn && !edit.canLookClose)
                .part("detail-zoom")
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func note(_ isRaw: Bool) -> String {
        if edit.isSmall { return "These need the original. What was set before is kept." }
        return (isRaw ? "" : "Noise can be reduced in RAW files only. ")
            + (edit.zoom.isOn ? "This is the actual size. Drag the photo to see another part." : "Judge this at the actual size.")
    }
}

/// A part of the photo with one of its pixels on each pixel of the screen. Until it is made, the smaller
/// picture stands in. A drag moves it.
struct CloseStage: View {
    let edit: EditModel
    /// What was in the middle when the drag began.
    @State private var start: CGPoint?
    /// Goes back by itself, also if macOS takes the drag away.
    @GestureState private var isHeld = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { space in
            if let pixels = edit.finishedSize, let sight = edit.placeInSight, let after = edit.after {
                let size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
                // What fits lies in the middle, on whole pixels. Between two of them everything would look soft.
                let left = whole((space.size.width - sight.width / scale) / 2) - sight.minX / scale
                let top = whole((space.size.height - sight.height / scale) / 2) - sight.minY / scale
                ZStack(alignment: .topLeading) {
                    Print(shown: after, name: "The photo at its actual size").equatable()
                        .frame(width: size.width, height: size.height)
                        .offset(x: left, y: top)
                    if let close = edit.closeInSight, let image = close.shown.picture.image {
                        Image(decorative: image, scale: scale).interpolation(.none)
                            .offset(x: left + close.place.minX / scale, y: top + close.place.minY / scale)
                    }
                    if edit.showsMask {
                        MaskLayer(edit: edit, frame: CGRect(origin: CGPoint(x: left, y: top), size: size))
                            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
                    }
                }
                .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
                .clipped()
                .contentShape(.rect)
                .part("edit-close")
                .pointerStyle(start == nil ? .grabIdle : .grabActive)
                .gesture(DragGesture(minimumDistance: 2).updating($isHeld) { _, isHeld, _ in isHeld = true }.onChanged { drag in
                    let from = start ?? edit.zoom.middle
                    start = from
                    edit.zoom.drag(from: from, by: drag.translation, size: size, in: space.size)
                })
                .onChange(of: isHeld) { _, isHeld in
                    guard !isHeld else { return }
                    start = nil
                    edit.rest()
                }
                .onChange(of: [size, space.size], initial: true) { edit.zoom.show("edit", size: size, in: space.size) }
                .onDisappear { edit.zoom.hide("edit") }
            }
        }
    }

    private func whole(_ length: CGFloat) -> CGFloat { (length * scale).rounded() / scale }
}
