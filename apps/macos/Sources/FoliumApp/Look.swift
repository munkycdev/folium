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
    /// The ground of a remark above the photos.
    static let note = Color(0x272D29)
    static let timeline = Color(0x1B201D)
    static let sunken = Color(0x171B19)
    /// Text on a row that is not chosen.
    static let calm = Color(0xDBE1DA)
    static let quiet = Color(0xA3AFA6)
    static let heading = Color(0x99A69D)
    static let faint = Color(0x778278)
    /// An empty star. It has at least 3.4 : 1 on everything it stands on.
    static let hollow = Color(0x7F8A82)
    static let soft = Color(0xB3D5BC)
    /// The sign of a button that is on.
    static let lit = Color(0xBCD3C1)
    static let tint = Color(0x324138)
    static let button = Color(0x36493D)
    static let chip = Color(0x2A3930)
    static let ink = Color(0x13201A)
    /// The current place on the timeline.
    static let glow = Color(0xFFB377)
    static let line = Color.white.opacity(0.09)
    /// The space around the photos while nothing else is on the screen.
    static let focus = Color(0x101210)
    /// What lies over the window: a question, and a large picture.
    static let dialog = Color(0x232925)
    static let viewer = Color(0x171917)
    /// The ground of a picture that does not fill its place.
    static let behind = Color(0x202020)
    static let well = Color(0x161B18)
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

/// A button that is only a sign. It always has a name.
struct IconButton: View {
    let name: String
    let sign: Glyph
    var isOn = false
    var width: CGFloat = 32
    var height: CGFloat = 32
    var size: CGFloat = 16
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(sign, size)
                .foregroundStyle(isOn ? Palette.lit : Palette.quiet)
                .frame(width: width, height: height)
                .background(isOn ? .white.opacity(0.05) : .clear, in: .capsule(style: .circular))
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The plain style dims a button that is off, on top of what the view asks for.
struct Undimmed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension View {
    /// What an empty text field asks for. The system's own prompt does not keep its colour.
    func hint(_ text: String, isShown: Bool, _ colour: Color, _ size: CGFloat) -> some View {
        overlay(alignment: .leading) {
            if isShown {
                Text(text).font(.ui(size)).foregroundStyle(colour).lineLimit(1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

/// Five stars. A click rates, and the same star again takes the rating off.
struct Stars: View {
    let rating: Int
    var size: CGFloat = 11
    var width: CGFloat = 13
    var height: CGFloat = 23
    /// The name of its parts for the acceptance checks, if it has any.
    var part: String?
    let rate: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            // Numbers are the names of the photos when the grid scrolls to one.
            ForEach(1...5, id: \.description) { star in
                Button { rate(star) } label: {
                    Icon(.star, size, isFilled: star <= rating)
                        .foregroundStyle(star <= rating ? Palette.copper : Palette.hollow)
                        .frame(width: width, height: height)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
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

/// The buttons of the app: one of them may be the main one.
struct FoliumButtonStyle: ButtonStyle {
    var isPrimary = false
    var size: CGFloat = 13
    /// Whether it takes all the width there is.
    var isWide = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(size, .semibold))
            .lineLimit(1)
            .foregroundStyle(isPrimary ? Palette.ink : Palette.ivory)
            .padding(.horizontal, 14)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 34)
            .background(isPrimary ? Palette.sage : Color(0x2B302D), in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(isPrimary ? Color(0xA1C3AB) : .white.opacity(0.098))
            }
            .contentShape(.rect)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

extension ButtonStyle where Self == FoliumButtonStyle {
    static var folium: FoliumButtonStyle { FoliumButtonStyle() }
    static var foliumPrimary: FoliumButtonStyle { FoliumButtonStyle(isPrimary: true) }
}

/// A sign and what it says, for a button.
struct Signed: View {
    let title: String
    let sign: Glyph

    init(_ title: String, _ sign: Glyph) { (self.title, self.sign) = (title, sign) }

    var body: some View {
        HStack(spacing: 7) {
            Icon(sign)
            Text(title)
        }
    }
}

/// A button without a box: a sign and quiet words.
struct QuietButton: View {
    let title: String
    let sign: Glyph
    var isOn = false
    let action: () -> Void

    init(_ title: String, _ sign: Glyph, isOn: Bool = false, action: @escaping () -> Void) {
        (self.title, self.sign, self.isOn, self.action) = (title, sign, isOn, action)
    }

    var body: some View {
        Button(action: action) {
            Signed(title, sign)
                .font(.ui(13, .medium))
                .foregroundStyle(isOn ? Color(0xC0DDC6) : Palette.quiet)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(isOn ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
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
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    // Videos have no poster frame yet. Other gaps fill when the archive returns.
                    Icon(isVideo ? .video : .photo, 24).foregroundStyle(Palette.faint)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// The small picture of a photo that need not be in the grid. It appears as soon as it was made.
struct SmallPicture: View {
    let library: LibraryModel
    let capture: Int64
    @State private var found: (capture: Int64, picture: Data)?

    private struct Wish: Equatable {
        let capture: Int64
        let made: Int
    }

    var body: some View {
        let own = found.flatMap { $0.capture == capture ? $0.picture : nil }
        let data = library.thumbnails[capture] ?? own
        Picture(data: data)
            .part(data == nil ? "picture-missing" : nil)
            .task(id: Wish(capture: capture, made: library.picturesMade)) {
                // One may have been made again after an edit. While many are made, that can wait.
                if own != nil { try? await Task.sleep(for: .milliseconds(500)) }
                guard !Task.isCancelled else { return }
                // The catalog can be busy, and the window does not wait for it.
                let (folium, capture) = (library.folium, capture)
                let picture = await Task.detached { (try? folium.thumbnail(capture: capture)).flatMap { $0 } }.value
                if let picture { found = (capture, picture) }
            }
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

/// Something to scroll whose width stays as it is when a scroll bar comes. With a mouse attached, macOS shows bars that
/// take room. Tiles then get smaller and fit without the bar, so it goes, they grow, and it comes again, until macOS
/// ends the app.
struct SteadyScroll<Content: View>: View {
    /// Whether the content leaves room for the bar. Otherwise the bar stands on its margin.
    var hasBar = false
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { space in
            ScrollView {
                content.frame(width: max(0, space.size.width - (hasBar ? Self.bar : 0)), alignment: .leading)
                    .frame(width: space.size.width, alignment: .leading)
            }
        }
    }

    /// The bars of a trackpad lie on the content and take no room.
    private static var bar: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}

/// Something that is on or off. The whole row works, not only its switch.
struct SwitchRow: View {
    let title: String
    let isOn: Bool
    let help: String
    let part: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.ui(12)).foregroundStyle(Color(0xDFE4DE))
                Spacer()
                Capsule().fill(isOn ? Palette.sage : Color(0x3A413C)).frame(width: 28, height: 16)
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(Palette.ivory).padding(2) }
            }
            .frame(height: 22)
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(help)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "on" : "off")
        .part(part)
    }
}
