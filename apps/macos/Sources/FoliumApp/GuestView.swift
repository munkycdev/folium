import FoliumKit
import SwiftUI

/// A picture exactly as guests get it, from the file that they get.
struct GuestPictureView: View {
    let shares: SharesModel
    let name: String?
    var isWhole = false
    @State private var found: (name: String, picture: NSImage?)?

    var body: some View {
        let picture = found?.name == name ? found?.picture : nil
        Rectangle()
            .fill(isWhole ? Palette.behind : Color(0x141816))
            .overlay {
                if let picture {
                    if isWhole {
                        Image(nsImage: picture).resizable().interpolation(.high).scaledToFit()
                    } else {
                        Image(nsImage: picture).resizable().interpolation(.high).scaledToFill()
                    }
                } else if found?.name == name {
                    // Those of a closed album do not come back to a new Mac.
                    VStack(spacing: 6) {
                        Icon(.photo, 22)
                        if isWhole { Text("This picture is not on this Mac.") }
                    }
                    .foregroundStyle(Palette.faint)
                    .part("guest-missing")
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: name) {
                guard let name else { return }
                await Parts.whileUnderway {
                    let data = await shares.guestPicture(name)
                    if !Task.isCancelled { found = (name, data.flatMap(NSImage.init(data:))) }
                }
            }
    }
}

/// The top of an album, with its title on the cover.
struct GuestHero: View {
    let shares: SharesModel
    let album: GuestAlbum
    var name: String?
    var access: String?

    var body: some View {
        GuestPictureView(shares: shares, name: album.top?.large)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name ?? album.title).font(.display(34)).kerning(-0.8).lineLimit(2).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                    Text([counted(album.photos.count, "photo"), access].compactMap { $0 }.joined(separator: " · "))
                        .font(.ui(12)).foregroundStyle(Color(0xF2F1EF)).frame(height: 15)
                }
                .foregroundStyle(.white)
                .padding(.top, 65)
                .padding(.horizontal, 23)
                .padding(.bottom, 19)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { LinearGradient(colors: [.clear, .black.opacity(0.667)], startPoint: .top, endPoint: .bottom) }
                .accessibilityElement(children: .combine)
            }
            .clipShape(.rect(cornerRadius: 7))
            .contentShape(.rect)
    }
}

/// The photos of an album. With `open` a click shows one alone.
struct GuestGrid: View {
    let shares: SharesModel
    let photos: [GuestPhoto]
    let part: String
    var open: ((Int) -> Void)?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                Group {
                    if let open {
                        Button { open(index) } label: { tile(photo) }.buttonStyle(.plain)
                    } else {
                        tile(photo)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
                .accessibilityAddTraits(open == nil ? .isImage : .isButton)
                .accessibilityAction { open?(index) }
                .part("\(part)-\(index)")
            }
        }
    }

    private func tile(_ photo: GuestPhoto) -> some View {
        Color.clear.aspectRatio(1.5, contentMode: .fit)
            .overlay { GuestPictureView(shares: shares, name: photo.small) }
            .clipShape(.rect(cornerRadius: 6))
            .contentShape(.rect)
    }
}

/// What a guest sees, with the same files and words.
struct GuestPreview: View {
    let models: Models
    @Binding var asking: Asking?
    /// Nil for the album that is about to be shared.
    let album: Int64?
    let photo: Int?
    let limit: CGFloat

    private var shares: SharesModel { models.shares }
    private var shown: GuestAlbum? { models.guestAlbum(album) }
    @State private var height: CGFloat = 640

    var body: some View {
        if let shown {
            if let photo, shown.photos.indices.contains(photo) { alone(shown, photo) } else { whole(shown) }
        }
    }

    private func whole(_ shown: GuestAlbum) -> some View {
        SteadyScroll {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("Folium").font(.display(23)).kerning(-0.5)
                    Spacer()
                    Text("Guest preview").font(.ui(12)).foregroundStyle(Palette.quiet)
                    IconButton(name: album == nil ? "Back" : "Exit preview", sign: .close, size: 20, action: leave).part("guest-close")
                }
                .frame(height: 32)
                GuestHero(shares: shares, album: shown).frame(height: 190).part("guest-hero").padding(.top, 17).padding(.bottom, 20)
                if !shown.introduction.isEmpty { Words(shown.introduction).padding(.bottom, 16).part("guest-introduction") }
                GuestGrid(shares: shares, photos: shown.photos, part: "guest-photo") { asking = .share(.guest(album, photo: $0)) }
            }
            .padding(25)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, limit))
    }

    private func alone(_ shown: GuestAlbum, _ photo: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                QuietButton("Album", .back) { asking = .share(.guest(album, photo: nil)) }.part("guest-album")
                Text(shown.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(photo + 1) / \(shown.photos.count)").font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit().part("guest-place")
                IconButton(name: album == nil ? "Back" : "Exit preview", sign: .close, size: 20, action: leave).part("guest-close")
            }
            .padding(.horizontal, 19)
            .frame(height: 57)
            GuestPictureView(shares: shares, name: shown.photos[photo].large, isWhole: true)
                .frame(height: limit * 0.714)
                .accessibilityHidden(false)
                .accessibilityElement()
                .accessibilityLabel("Photo \(photo + 1) of \(shown.photos.count)")
                .accessibilityAddTraits(.isImage)
                .overlay(alignment: .leading) { step(-1, "Previous photo", .back).padding(.leading, 12).part("guest-previous") }
                .overlay(alignment: .trailing) { step(1, "Next photo", .forward).padding(.trailing, 12).part("guest-next") }
                .part("guest-large")
        }
        .background(Palette.viewer)
    }

    private func step(_ offset: Int, _ name: String, _ sign: Glyph) -> some View {
        RoundButton(name: name, sign: sign) { models.stepInGuestPreview(offset, &asking) }
    }

    private func leave() { asking = album == nil ? .share(.approve) : nil }
}

extension Models {
    @MainActor func guestAlbum(_ id: Int64?) -> GuestAlbum? { id == nil ? shares.draft?.guestAlbum : shares.album(id)?.guestAlbum }

    /// Shows the next photo that guests see. After the last comes the first, as in the mockup.
    @MainActor func stepInGuestPreview(_ offset: Int, _ asking: inout Asking?) {
        guard case .share(.guest(let id, let photo?)) = asking, let count = guestAlbum(id)?.photos.count, count > 0 else { return }
        asking = .share(.guest(id, photo: (photo + offset + count) % count))
    }

    /// Begins to share what is selected, or the album on the screen unless only the selection is meant.
    @MainActor func share(onlySelection: Bool = false, _ ask: @escaping @MainActor (Asking) -> Void) {
        guard shares.canShare else { return navigator.open(.shared) }
        guard navigator.module != .shared else {
            navigator.open(.catalog)
            return library.say("Select photos, or open an album. Then choose Share.")
        }
        var name: String?
        if case .album(let id, _) = library.scope { name = albums.album(id)?.name }
        Task {
            guard await shares.begin(from: library, named: name, onlySelection: onlySelection) else { return }
            navigator.close()
            ask(.share(.review))
        }
    }
}

extension Sharing {
    /// The width of its dialog.
    var width: CGFloat {
        switch self {
        case .review, .guest(_, photo: nil): 820
        case .guest: 1290
        default: 500
        }
    }
}

extension Asking {
    /// Where Escape leads.
    var before: Asking? {
        switch self {
        case .share(.guest(let album, photo: _?)): .share(.guest(album, photo: nil))
        case .share(.guest(nil, photo: nil)): .share(.approve)
        default: nil
        }
    }
}
