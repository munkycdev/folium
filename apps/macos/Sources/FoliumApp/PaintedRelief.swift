import AppKit
import FoliumKit
import FoliumMapTiler
import SwiftUI

/// Stands in for the page of the map with relief while somebody checks the window, which runs without the other program. It
/// obeys the same orders and says the same things. It has a camera and a mountain of its own, so that a pin in the wrong
/// place shows beside the red marks. `tools/bundle.py` tries the real page.
struct PaintedGround: NSViewRepresentable {
    let places: PlacesModel
    let online: OnlineMap

    func makeNSView(context: Context) -> PaintedRelief { PaintedRelief(places, online) }
    func updateNSView(_ view: PaintedRelief, context: Context) {
        if places.shown != nil { view.session.lookAgain() }
    }
    static func dismantleNSView(_ view: PaintedRelief, coordinator: ()) { view.session.end() }
}

final class PaintedRelief: NSView {
    static var isWanted: Bool { !InstalledApp.isThis && (Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested) }

    /// How many maps have begun, because the one on the screen should go on.
    static var begun = 0

    private(set) var session: ReliefSession!
    private let pieces: MapRelay?
    /// Where the camera looks, in shares of the world, and from where.
    private var (x, y, zoom, turn, tilt) = (0.5, 0.5, 2.0, 0.0, 35.0)
    private var last = CGPoint.zero
    private var (hasBegun, isDrawn) = (false, false)
    /// The way closer takes a moment, and by how many steps it leads.
    private var coming: Task<Void, Never>?
    private var steps = 0.0

    init(_ places: PlacesModel, _ online: OnlineMap) {
        pieces = online.pieces
        super.init(frame: .zero)
        Self.begun += 1
        session = ReliefSession(places: places, online: online) { [weak self] in self?.obey($0) }
        DispatchQueue.main.async { [weak self] in self?.session.hear(#"{"kind":"ready"}"#) }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        // The first order can come before the view has a size.
        if hasBegun { tell() }
    }

    // MARK: The world

    /// A mountain of 3,000 metres under one of the places of the made up library, so that its pin has to stand high.
    private static let marks = [(48.0, -124.45), (47.88, -123.6), (47.96, -124.02)]
    private static func height(_ x: Double, _ y: Double) -> Double {
        let top = share(47.933136, -123.4096375)
        return 3000 * exp(-(pow(x - top.x, 2) + pow(y - top.y, 2)) / (2 * pow(0.0002, 2)))
    }

    private static func share(_ latitude: Double, _ longitude: Double) -> (x: Double, y: Double) {
        let angle = latitude * .pi / 180
        return ((longitude + 180) / 360, (1 - log(tan(angle) + 1 / cos(angle)) / .pi) / 2)
    }

    private var latitude: Double { atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi }
    private var scale: Double { 256 * pow(2, zoom) }
    private var far: Double { 1.5 * bounds.height }

    /// What comes onto the screen, as sums of the three directions: across, down, and how far away.
    private var sums: [[Double]] {
        let (t, a) = (turn * .pi / 180, tilt * .pi / 180)
        let up = 1.0
        let rows = [[cos(t), sin(t), 0], [-sin(t) * cos(a), cos(t) * cos(a), -up * sin(a)], [sin(t) * sin(a), -cos(t) * sin(a), -up * cos(a)]]
        return rows.enumerated().map { number, row in
            row.map { $0 * scale } + [-(row[0] * x + row[1] * y) * scale + (number == 2 ? far : 0)]
        }
    }

    private func point(_ x: Double, _ y: Double, _ height: Double) -> CGPoint? {
        let up = height / (40_075_016.68 * cos(latitude * .pi / 180))
        let found = sums.map { $0[0] * x + $0[1] * y + $0[2] * up + $0[3] }
        guard found[2] > 1 else { return nil }
        return CGPoint(x: bounds.width / 2 + found[0] * far / found[2], y: bounds.height / 2 + found[1] * far / found[2])
    }

    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 0x8A / 255, green: 0x9A / 255, blue: 0x5B / 255, alpha: 1).setFill()
        bounds.fill()
        NSColor(srgbRed: 0xC2 / 255, green: 0x36 / 255, blue: 0x2B / 255, alpha: 1).setFill()
        for (latitude, longitude) in Self.marks {
            let at = Self.share(latitude, longitude)
            if let middle = point(at.x, at.y, Self.height(at.x, at.y)) { NSBezierPath(ovalIn: NSRect(x: middle.x - 9, y: middle.y - 9, width: 18, height: 18)).fill() }
        }
    }

    // MARK: What Folium says

    private func obey(_ text: String) {
        guard let order = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let name = order["name"] as? String else { return }
        func number(_ key: String) -> Double? { (order[key] as? NSNumber)?.doubleValue }
        session.hear(#"{"kind":"heard","number":\#(Int(number("number") ?? 0))}"#)
        let here = CGPoint(x: number("x") ?? bounds.midX, y: number("y") ?? bounds.midY)
        switch name {
        case "begin", "show":
            (x, y) = Self.share(number("latitude") ?? 0, number("longitude") ?? 0)
            zoom = number("zoom") ?? 2
            if name == "begin" { (turn, tilt) = (number("turn") ?? 0, number("tilt") ?? 35) }
        case "fit":
            let (from, to) = (Self.share(number("north") ?? 0, number("west") ?? 0), Self.share(number("south") ?? 0, number("east") ?? 0))
            (x, y) = ((from.x + to.x) / 2, (from.y + to.y) / 2)
            let (wide, high) = (bounds.width - 2 * (number("across") ?? 0), bounds.height - 2 * (number("down") ?? 0))
            zoom = max(1, min(number("closest") ?? 12, log2(wide / 256 / max(to.x - from.x, 1e-9)), log2(high / 256 / max(to.y - from.y, 1e-9))))
        case "press":
            last = here
            // As with the engine, this ends the way there.
            coming?.cancel()
            (coming, steps) = (nil, 0)
        case "move":
            let (across, down) = (here.x - last.x, here.y - last.y)
            last = here
            if (order["isTurning"] as? Bool) == true { (turn, tilt) = (turn + across * 0.8, min(max(tilt - down * 0.5, 0), 70)) } else { slide(across, down) }
        case "pinch": comeCloser(number("by") ?? 0, at: here)
        case "closer":
            steps += number("by") ?? 0
            coming?.cancel()
            coming = Task { [weak self] in
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil, let self else { return }
                comeCloser(steps, at: here)
                (coming, steps) = (nil, 0)
                tell()
            }
        case "twist": turn += number("by") ?? 0
        case "turn": turn = number("to") ?? turn
        case "tilt": tilt = number("to") ?? tilt
        default: break
        }
        hasBegun = true
        tell()
    }

    private func comeCloser(_ by: Double, at place: CGPoint) {
        let by = min(max(zoom + by, 1), 17) - zoom
        let (across, down) = (place.x - bounds.midX, place.y - bounds.midY)
        slide(-across, -down)
        zoom += by
        slide(across, down)
    }

    private func slide(_ across: Double, _ down: Double) {
        let t = turn * .pi / 180
        x -= (across * cos(t) - down * sin(t)) / scale
        y -= (across * sin(t) + down * cos(t)) / scale
    }

    private func tell() {
        needsDisplay = true
        guard bounds.width > 1 else { return }
        let rows = sums
        let (wide, high) = (2 * far / bounds.width, -2 * far / bounds.height)
        let matrix: [Double] = (0..<4).flatMap { column in [rows[0][column] * wide, rows[1][column] * high, 0, rows[2][column]] }
        let camera: [String: Any] = ["kind": "camera", "longitude": x * 360 - 180, "latitude": latitude, "zoom": zoom, "turn": turn, "tilt": tilt, "width": bounds.width, "height": bounds.height, "matrix": matrix, "isMoving": coming != nil]
        let (reach, side) = (bounds.width / scale, 81)
        let steps = (0..<side).map { (Double($0) / Double(side - 1) - 0.5) * 2 * reach }
        let heights = steps.flatMap { down in steps.map { Self.height(x + $0, y + down) } }
        let net: [String: Any] = ["left": x - reach, "right": x + reach, "top": y - reach, "bottom": y + reach, "side": side, "heights": heights]
        say(["kind": "heights", "nets": [net]])
        say(camera)
        // As the page does, it asks for what it shows.
        let step = min(max(Int(zoom.rounded()) - 1, 0), 15)
        let square = MapPiece.square(set: "made-up", zoom: step, column: Int((x - x.rounded(.down)) * Double(1 << step)), row: Int(min(max(y, 0), 0.999) * Double(1 << step)), kind: nil)
        Task {
            _ = try? await pieces?.piece(square)
            guard !isDrawn else { return }
            isDrawn = true
            session.hear(#"{"kind":"drawn"}"#)
        }
    }

    private func say(_ words: [String: Any]) {
        if let text = try? JSONSerialization.data(withJSONObject: words) { session.hear(String(decoding: text, as: UTF8.self)) }
    }
}
