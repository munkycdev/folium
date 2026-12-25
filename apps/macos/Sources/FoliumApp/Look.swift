import FoliumKit
import SwiftUI

/// The colours of the reference in docs/PRODUCT.md and docs/acceptance.
enum Palette {
    static let canvas = Color(0x181A19)
    static let sidebar = Color(0x1C2420)
    static let ivory = Color(0xF3F0E8)
    static let sage = Color(0x8FB49A)
    static let copper = Color(0xD18B54)

    static let header = Color(0x202421)
    static let headerSide = Color(0x202622)
    static let rail = Color(0x1C221F)
    static let side = Color(0x1E2420)
    static let inspector = Color(0x1F2320)
    static let card = Color(0x242725)
    static let drive = Color(0x18211C)
    static let timeline = Color(0x1B201D)
    static let sunken = Color(0x171B19)
    /// Text on a row that is not chosen.
    static let calm = Color(0xDBE1DA)
    static let quiet = Color(0xA3AFA6)
    static let heading = Color(0x99A69D)
    static let faint = Color(0x778278)
    static let soft = Color(0xB3D5BC)
    static let tint = Color(0x324138)
    static let button = Color(0x36493D)
    static let chip = Color(0x2A3930)
    static let ink = Color(0x13201A)
    /// The current place on the timeline.
    static let glow = Color(0xFFB377)
    static let line = Color.white.opacity(0.09)
}

extension Color {
    init(_ hex: Int) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// Titles of the app, its pages and its albums.
    static func display(_ size: CGFloat) -> Font { .custom("Georgia", fixedSize: size) }
}

/// The parts of Folium in its mark: six blades, one of them copper.
struct ApertureMark: View {
    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 0.8
            func point(_ sixth: Double, _ distance: Double) -> CGPoint {
                let angle = sixth * .pi / 3 - .pi / 2
                return CGPoint(x: centre.x + cos(angle) * distance, y: centre.y + sin(angle) * distance)
            }
            var blade = Path()
            blade.move(to: point(-0.42, radius))
            blade.addArc(center: centre, radius: radius, startAngle: .radians(-0.42 * .pi / 3 - .pi / 2),
                         endAngle: .radians(0.72 * .pi / 3 - .pi / 2), clockwise: false)
            blade.addLine(to: point(0.5, radius * 0.5))
            blade.addLine(to: point(-0.5, radius * 0.5))
            blade.closeSubpath()
            context.fill(blade, with: .color(Palette.copper))
            var lines = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                               width: radius * 2, height: radius * 2))
            for sixth in 0..<6 {
                lines.move(to: point(Double(sixth) - 0.42, radius))
                lines.addLine(to: point(Double(sixth) + 0.5, radius * 0.5))
                lines.addLine(to: point(Double(sixth) + 1.5, radius * 0.5))
            }
            context.stroke(lines, with: .color(Color(0xBCD3C1)), lineWidth: 1.4)
        }
        .accessibilityHidden(true)
    }
}

/// The sign of the Edit module.
struct OverlappingCircles: View {
    var body: some View {
        Canvas { context, size in
            let radius = size.width * 0.29
            for (x, y) in [(0.5, 0.33), (0.33, 0.62), (0.67, 0.62)] {
                let centre = CGPoint(x: size.width * x, y: size.height * y)
                let circle = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                                    width: radius * 2, height: radius * 2))
                context.stroke(circle, with: .foreground, lineWidth: 1.4)
            }
        }
    }
}

/// A button that is only a symbol. It always has a name.
struct IconButton: View {
    let name: String
    let symbol: String
    var isOn = false
    var width: CGFloat = 32
    var height: CGFloat = 32
    var size: CGFloat = 14
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size))
                .foregroundStyle(isOn ? Palette.soft : Palette.quiet)
                .frame(width: width, height: height)
                .background(isOn ? .white.opacity(0.05) : .clear, in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Five stars. A click rates, and the same star again takes the rating off.
struct Stars: View {
    let rating: Int
    var size: CGFloat = 10
    var width: CGFloat = 13
    var height: CGFloat = 23
    /// The name of its parts for the acceptance checks, if it has any.
    var part: String?
    let rate: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Button { rate(star) } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .font(.ui(size))
                        .foregroundStyle(star <= rating ? Palette.copper : Color(0x646E67))
                        .frame(width: width, height: height)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part(part.map { "\($0)-\(star)" })
                .accessibilityLabel(counted(star, "star"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(rating == 0 ? "Unrated" : "Rated \(counted(rating, "star"))")
    }
}

/// The title of a group in the inspector and on a page.
struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.ui(10.5, .semibold))
            .kerning(1.35)
            .foregroundStyle(Palette.quiet)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(title)
    }
}

struct Headline: View {
    let title: String
    let detail: String?

    init(_ title: String, _ detail: String?) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.display(30)).accessibilityAddTraits(.isHeader)
            if let detail, !detail.isEmpty { Text(detail).font(.ui(13)).foregroundStyle(Palette.quiet) }
        }
    }
}

/// The buttons of the app: one of them may be the main one.
struct FoliumButtonStyle: ButtonStyle {
    var isPrimary = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(13, .medium))
            .foregroundStyle(isPrimary ? Palette.ink : Palette.calm)
            .padding(.horizontal, 14)
            .frame(minHeight: 33)
            .background(isPrimary ? Palette.sage : Palette.button, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.1)) }
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

extension ButtonStyle where Self == FoliumButtonStyle {
    static var folium: FoliumButtonStyle { FoliumButtonStyle() }
    static var foliumPrimary: FoliumButtonStyle { FoliumButtonStyle(isPrimary: true) }
}

/// A picture that fills its frame, or a sign that there is none yet.
struct Picture: View {
    let data: Data?
    var isVideo = false

    var body: some View {
        Rectangle()
            .fill(Color(0x202020))
            .overlay {
                if let data, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    // Videos have no poster frame yet. Other gaps fill when the archive returns.
                    Image(systemName: isVideo ? "video" : "photo").font(.title2).foregroundStyle(Palette.faint)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// Puts views in rows and starts a new one when a row is full.
struct Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                       proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, _ width: CGFloat) -> [CGRect] {
        var (places, x, y, tallest): ([CGRect], CGFloat, CGFloat, CGFloat) = ([], 0, 0, 0)
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { (x, y, tallest) = (0, y + tallest + spacing, 0) }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            tallest = max(tallest, size.height)
        }
        return places
    }
}
