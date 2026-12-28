import FoliumKit
import SwiftUI

/// A sign of Folium, drawn as wide as the text around it is high.
struct Icon: View {
    let glyph: Glyph
    var size: CGFloat = 16
    var isFilled = false

    init(_ glyph: Glyph, _ size: CGFloat = 16, isFilled: Bool = false) {
        (self.glyph, self.size, self.isFilled) = (glyph, size, isFilled)
    }

    var body: some View {
        let shape = GlyphShape(glyph: glyph)
        ZStack {
            if isFilled { shape.fill() }
            shape.stroke(style: StrokeStyle(lineWidth: Glyph.line * size / Glyph.square, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct GlyphShape: Shape {
    let glyph: Glyph

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Glyph.square
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + point.x * scale, y: rect.minY + point.y * scale)
        }
        var path = Path()
        for stroke in glyph.strokes {
            switch stroke {
            case .move(let end): path.move(to: place(end))
            case .line(let end): path.addLine(to: place(end))
            case .curve(let end, let first, let second):
                path.addCurve(to: place(end), control1: place(first), control2: place(second))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

/// The icon in the Dock: the mark on a dark tile, in the measures that macOS has for icons. The app has
/// no bundle that could hold a picture of it, so it is drawn at the start.
struct AppIcon: View {
    /// How much of the icon's width the mark takes.
    static let share = 0.62
    private static let side: CGFloat = 1024

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Palette.tint, Palette.canvas], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            ApertureMark(module: .catalog).frame(width: Self.side * Self.share, height: Self.side * Self.share)
        }
        .frame(width: Self.side, height: Self.side)
    }

    @MainActor static func show() {
        if let icon = ImageRenderer(content: AppIcon()).nsImage { NSApp.applicationIconImage = icon
        if let t = icon.tiffRepresentation, let b = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? b.write(to: URL(fileURLWithPath: "/tmp/icon.png")) }
}
    }
}

/// Folium's mark: an aperture of six blades. The copper one points at the module.
struct ApertureMark: View {
    let module: Module
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        ZStack {
            Canvas { context, size in
                let scale = size.width / 32
                context.scaleBy(x: scale, y: scale)
                context.fill(Self.blade, with: .color(Palette.copper))
            }
            .rotationEffect(.degrees(turn))
            .animation(isCalm ? nil : .easeOut(duration: 0.35), value: module)
            Canvas { context, size in
                let scale = size.width / 32
                context.scaleBy(x: scale, y: scale)
                context.stroke(Self.lines, with: .color(Palette.lit),
                               style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    private var turn: Double {
        switch module {
        case .catalog: 0
        case .explore: 120
        case .edit: 180
        case .shared: 300
        }
    }

    private static let blade: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 13, y: 10.8))
        path.addLine(to: CGPoint(x: 17.986, y: 2.142))
        path.addArc(center: CGPoint(x: 16, y: 16), radius: 14, startAngle: .degrees(-81.85),
                    endAngle: .degrees(-21.8), clockwise: false)
        path.closeSubpath()
        return path
    }()

    private static let lines: Path = {
        var path = Path(ellipseIn: CGRect(x: 2, y: 2, width: 28, height: 28))
        for blade in 0..<6 {
            var line = Path()
            line.move(to: CGPoint(x: 13, y: 10.8))
            line.addLine(to: CGPoint(x: 28.9, y: 10.8))
            let around = CGAffineTransform(translationX: 16, y: 16).rotated(by: Double(blade) * .pi / 3)
                .translatedBy(x: -16, y: -16)
            path.addPath(line, transform: around)
        }
        return path
    }()
}
