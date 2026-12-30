import FoliumKit
import SwiftUI

/// The dialogs of the shared albums, after the mockup.
struct ShareDialog: View {
    let sharing: Sharing
    @Binding var asking: Asking?
    let models: Models
    let limit: CGFloat
    @State private var wordsHeight: CGFloat = 20

    private var shares: SharesModel { models.shares }

    var body: some View {
        switch sharing {
        case .review: ReviewDialog(models: models, asking: $asking, limit: limit).padding(25)
        case .approve:
            if let draft = shares.draft {
                approve(draft.guestAlbum, album: nil, eyebrow: "02 / 02  ·  Private until you publish")
            }
        case .approveAgain(let id):
            if let album = shares.album(id) { approve(album.guestAlbum, album: id, eyebrow: "Private until you publish") }
        case .guest(let id, let photo): GuestPreview(models: models, asking: $asking, album: id, photo: photo, limit: limit)
        case .revoke(let id, let code):
            let isGood = shares.album(id)?.codes.first { $0.id == code }?.state != .waiting
            question("Revoke this code?", """
                \(isGood ? "Whoever opened “\(name(id))” with this code no longer gets in." : "This code will not open “\(name(id))”.") \
                You can make a new code. The album, files and versions stay as they are. What guests have saved can't be recalled.
                """, "Revoke code", .lock) { await shares.revoke(code) }
        case .close(let id):
            question("Close this album?", """
                Nobody can open “\(name(id))” any more, with any code. Your photos stay as they are, and you can share it again \
                with a new code. What guests have saved can't be recalled, and the private store of the site keeps its copy.
                """, "Close album", .lock) { await shares.close(id) }
        case .erase(let id):
            question("Erase title and introduction?", """
                The words of “\(name(id))” are erased from Folium on this Mac, and that can't be taken back. Its pictures and all your \
                photos stay. Older backups keep the words, and so does the store of the site if they were ever sent there. \
                It can't be shared again as it is, only as a new album.
                """, "Erase words", .pencil) { await shares.eraseWords(id) }
        case .quit:
            question("Guests can still get in", """
                You closed an album or revoked a code, and it does not hold everywhere yet. \
                \(shares.albums.contains { $0.refused != nil } ? "The site did not take a change. Stay, and try again on the page Shared." : "That takes some seconds once the site answers.") \
                If you quit before, guests can keep access until you open Folium again.
                """, "Quit anyway", .close, stay: "Stay") {
                shares.quitsAnyway = true
                NSApp.terminate(nil)
            }
        }
    }

    private func name(_ id: Int64) -> String { shares.album(id)?.name ?? "this album" }
    private func close() { asking = nil }

    // MARK: Approve guest view

    private func approve(_ album: GuestAlbum, album id: Int64?, eyebrow: String) -> some View {
        let count = album.photos.count
        return VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: eyebrow, title: "Approve guest view", close: close)
            GuestHero(shares: shares, album: album).frame(height: 190).part("approve-hero").padding(.top, 17)
            if !album.introduction.isEmpty || album.title.count > 50 { words(of: album).padding(.top, 13) }
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle("Invite code").frame(height: 14.7)
                    Text("Made when you publish").foregroundStyle(Color(0xB7D8BE)).frame(height: 21)
                }
                Spacer()
                Button { asking = .share(.guest(id, photo: nil)) } label: { Signed("Guest preview", .eye) }
                    .buttonStyle(.folium)
                    .part("approve-preview")
            }
            .padding(.top, 20)
            Words("""
                Anyone with the code or its link can see \(count == 1 ? "this picture" : "these \(count) pictures") and the words, also if \
                somebody passes it on. They get no places, file names or original files. Folium can't see what a photo shows, \
                such as a house number or a sign.
                """).padding(.top, 11)
            Text(models.home.isFolder ? """
                Publish sends \(count == 1 ? "this picture" : "these pictures") and the words to folium.munkyc.dev. \
                They stay in its private store, also after you close the album.
                """
                : "Pretend site. Nothing leaves this Mac.")
                .font(.ui(12)).foregroundStyle(Palette.quiet)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.well, in: .rect(cornerRadius: 7))
                .padding(.top, 15)
            HStack(spacing: 9) {
                Spacer()
                if id == nil {
                    QuietButton("Back", .back) { asking = .share(.review) }.part("approve-back")
                } else {
                    QuietButton("Cancel", .close, action: close).part("dialog-cancel")
                }
                Button { publish(id) } label: { Signed("Publish", .check) }
                    .buttonStyle(.foliumPrimary)
                    .part("dialog-done")
            }
            .padding(.top, 20)
        }
        .padding(25)
    }

    /// All that guests read. The cover has room for a short title only.
    private func words(of album: GuestAlbum) -> some View {
        let room = max(60, limit - 560)
        return SteadyScroll(hasBar: wordsHeight > room) {
            VStack(alignment: .leading, spacing: 6) {
                if album.title.count > 50 { Text(album.title).font(.ui(14, .semibold)).fixedSize(horizontal: false, vertical: true) }
                if !album.introduction.isEmpty { Words(album.introduction) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wordsHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(wordsHeight, room))
        .part("approve-words")
    }

    private func publish(_ id: Int64?) {
        let (shares, navigator) = (shares, models.navigator)
        close()
        Task {
            if let id { return await shares.publishAgain(id) }
            switch await shares.publish() {
            case true?: navigator.open(.shared)
            // The draft is still there, and what went wrong is said.
            case false?: asking = .share(.approve)
            case nil: break
            }
        }
    }

    // MARK: Questions

    private func question(_ title: String, _ text: String, _ yes: String, _ sign: Glyph, stay: String? = nil,
                          _ run: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: "Guest access", title: title, close: close)
            Words(text).padding(.top, 11)
            HStack(spacing: 9) {
                Spacer()
                let go = Button {
                    close()
                    Task { await run() }
                } label: { Signed(yes, sign) }
                // Where somebody is warned, the green button is the one that keeps guests out.
                if let stay {
                    go.buttonStyle(.folium).part("dialog-done")
                    Button(stay, action: close).buttonStyle(.foliumPrimary).part("dialog-cancel")
                } else {
                    Button("Cancel", action: close).buttonStyle(.folium).part("dialog-cancel")
                    go.buttonStyle(.foliumPrimary).part("dialog-done")
                }
            }
            .padding(.top, 20)
        }
        .padding(25)
    }
}

/// The first of two steps: which photos, and what the album is called.
private struct ReviewDialog: View {
    let models: Models
    @Binding var asking: Asking?
    let limit: CGFloat

    private var shares: SharesModel { models.shares }

    var body: some View {
        if let draft = shares.draft {
            let rows = CGFloat((draft.items.count + 3) / 4)
            let (height, room) = (rows * 131.5 - 1, max(140, limit - 480))
            VStack(alignment: .leading, spacing: 0) {
                DialogHead(eyebrow: "01 / 02  ·  Private until approved", title: "Share a selection") { asking = nil }
                Words("Check the exact pictures guests should see. All future matches stay private.\(leftOut(draft))").padding(.top, 11)
                Field(name: "Guest album title", prompt: "What guests read on the cover", text: title, part: "share-title", done: goOn).padding(.top, 15)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Introduction, if you like").frame(height: 19.6)
                    TextField("Introduction", text: introduction, prompt: Text(verbatim: ""), axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...3)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .background(Color(0x151A17), in: .rect(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.133)) }
                        .part("share-introduction")
                }
                .padding(.top, 13)
                HStack(spacing: 10) {
                    Text("\(counted(draft.items.count, "available photo"))\(draft.items.count > 1 ? "  ·  Control-click one to make it the cover" : "")")
                        .font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                    Spacer()
                    plain("Select all") { shares.chooseAll(true) }.part("share-all")
                    plain("Clear") { shares.chooseAll(false) }.part("share-none")
                }
                .padding(.top, 13)
                SteadyScroll(hasBar: height > room) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 4), spacing: 9) {
                        ForEach(Array(draft.items.enumerated()), id: \.element.id) { index, item in
                            ReviewTile(models: models, item: item, place: "Photo \(index + 1) of \(draft.items.count)", isCover: draft.cover == item.id).part("share-photo-\(index)")
                        }
                    }
                    .padding(4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(height, room))
                .part("share-photos")
                .padding(.top, 5)
                HStack(spacing: 9) {
                    Text(draft.obstacle ?? counted(draft.approved.count, "selected photo")).font(.ui(12))
                        .foregroundStyle(draft.obstacle == nil || shares.isMaking ? Palette.quiet : Color(0xE8C7A5))
                        .lineLimit(2)
                        .part("share-count")
                    Spacer()
                    plain("Cancel") { asking = nil }.part("dialog-cancel")
                    Button(action: goOn) { Signed("Review invite", .forward) }
                        .buttonStyle(.foliumPrimary)
                        .disabled(draft.obstacle != nil)
                        .part("dialog-done")
                }
                .padding(.top, 20)
            }
            // Leaving the dialog ends it.
            .task { await shares.makePictures() }
        }
    }

    private var title: Binding<String> { Binding { shares.draft?.title ?? "" } set: { shares.draft?.title = $0 } }
    private var introduction: Binding<String> { Binding { shares.draft?.introduction ?? "" } set: { shares.draft?.introduction = $0 } }

    private func leftOut(_ draft: ShareDraft) -> String {
        let videos = draft.videos == 0 ? "" : draft.videos == 1 ? " One video is left out." : " \(draft.videos) videos are left out."
        let more = draft.all.map { " An album holds \(SharesModel.most.formatted()) photos, so the first of \($0.formatted()) are here." }
        return videos + (more ?? "")
    }

    private func goOn() { if shares.draft?.obstacle == nil { asking = .share(.approve) } }

    private func plain(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.ui(13, .medium)).foregroundStyle(Palette.quiet).padding(.horizontal, 10).frame(height: 33).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A photo that can be in the album or not. Once its picture for guests is made, it shows that one.
private struct ReviewTile: View {
    let models: Models
    let item: ShareDraft.Item
    /// All that VoiceOver can say of a picture.
    let place: String
    let isCover: Bool

    var body: some View {
        Button { models.shares.toggle(item.id) } label: {
            Color.clear.aspectRatio(1.5, contentMode: .fit)
                .overlay {
                    if case .made(let made) = item.picture {
                        GuestPictureView(shares: models.shares, name: made.photo.small)
                    } else {
                        SmallPicture(library: models.library, capture: item.id)
                    }
                }
                .opacity(item.isIn ? 1 : 0.55)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(item.isIn ? Palette.sage : Color(0x111111).opacity(0.4))
                        .overlay { if item.isIn { Icon(.check, 14).foregroundStyle(Color(0x0C1B10)) } else { Circle().strokeBorder(.white.opacity(0.7)) } }
                        .frame(width: 20, height: 20)
                        .padding(8)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let label {
                        Text(label).font(.ui(11, .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
                            .padding(.trailing, 8)
                            .padding(.bottom, 7)
                    }
                }
                .clipShape(.rect(cornerRadius: 6))
                .overlay { if item.isIn { RoundedRectangle(cornerRadius: 7).stroke(Palette.sage, lineWidth: 2).padding(-1) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Use as cover") { models.shares.makeCover(item.id) }
            Button(item.isIn ? "Leave out" : "Include") { models.shares.toggle(item.id) }
        }
        .help("Control-click to use it as the cover")
        .accessibilityLabel(place)
        .accessibilityValue([item.isIn ? "Included" : "Left out", label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(item.isIn ? .isSelected : [])
        .accessibilityAction(named: "Use as cover") { models.shares.makeCover(item.id) }
    }

    private var label: String? {
        switch item.picture {
        case .away where item.isIn: "Drive is away"
        case .undeveloped where item.isIn: "Edit isn't ready"
        case .failed where item.isIn: "Can't be kept"
        case .impossible: "Can't be read"
        default: isCover ? "Cover" : item.isIn ? nil : "Private"
        }
    }
}
