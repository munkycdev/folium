import FoliumKit
import SwiftUI

/// What is done with shared albums in a dialog (ADR 030).
enum Sharing: Equatable {
    /// Choosing the photos, and seeing them as guests will.
    case review, approve
    /// The same yes once more for an album that was closed.
    case approveAgain(Int64)
    /// What guests see of an album, or of the one that is about to be shared. `photo` is shown alone.
    case guest(Int64?, photo: Int?)
    case revoke(album: Int64, code: Int64)
    case close(Int64)
    case erase(Int64)
    /// Guests can still get in, and somebody quits.
    case quit
}

/// The page of the shared albums, after the mockup.
struct SharedScreen: View {
    let models: Models
    @Binding var asking: Asking?

    private var shares: SharesModel { models.shares }

    var body: some View {
        if let album = shares.shown {
            HStack(spacing: 0) {
                SharedDesk(models: models, asking: $asking, album: album)
                GuestAccess(models: models, asking: $asking, album: album)
            }
            .part("shared-page")
        } else {
            nothing.part("shared-page")
        }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Shared albums").font(.display(34)).accessibilityAddTraits(.isHeader)
            SendingRemark(shares: shares)
            ContentUnavailableView {
                Label { Text(about.title) } icon: { Icon(.people, 44) }
            } description: {
                Text(about.text)
            } actions: {
                HStack(spacing: 9) {
                    Button("Back to the Catalog") { models.navigator.open(.catalog) }.buttonStyle(.folium).part("shared-back")
                    wayBack
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
    }

    /// What the site has of another Mac.
    static let others = "Another Mac has published something on the site. It can be neither shown nor closed here."

    private var about: (title: String, text: String) {
        let lost = "Folium's list of them is missing or damaged. Guests may still see them, and nothing was changed."
        return switch shares.kept {
        case .lost(let taken?): ("Your shared albums can't be used", """
            \(lost) The newest copy is from \(Date(timeIntervalSince1970: TimeInterval(taken)).formatted(date: .long, time: .shortened)). \
            With it Folium asks the site what has changed since.

            Your photos are not affected.
            """)
        case .lost(nil): ("Your shared albums can't be used", """
            \(lost) There is no copy that can be used. If you have a backup of this Mac, quit and restore only the folder \
            “\(SharesSystem.name)” in “\(InstalledApp.keeps)” from it first. The folders beside it are fine. Otherwise Folium begins with what the site shows. You can close those albums \
            then, but Folium no longer knows their codes.

            Your photos are not affected.
            """)
        case .closed(let why): ("Your shared albums can't be opened", why)
        case _ where shares.canShare && shares.isUnsure: ("Folium doesn't know yet what guests can see", """
            It asks the site first. The albums that guests can open appear here then, and you can close them.
            """)
        case _ where shares.canShare: ("Nothing is shared", """
            Select photos in the Catalog, or open an album, and choose Share. Guests with a code will see only the pictures that you \
            have approved, without names, places or originals.\(shares.hasOthers ? "\n\n\(Self.others)" : "")
            """)
        // For the moment in which Folium opens them, and for a first look.
        default: ("Nothing is shared", models.own == nil ? "Photos of a first look can't be shared." : "")
        }
    }

    /// What helps if the list can't be used.
    @ViewBuilder private var wayBack: some View {
        switch shares.kept {
        case .lost(_?): Button("Restore the copy") { Task { await shares.restore() } }.buttonStyle(.foliumPrimary).part("shares-restore")
        case .lost(nil): Button("Begin with what the site shows") { Task { await shares.beginAnew() } }.buttonStyle(.folium).fixedSize().part("shares-anew")
        case .closed: Button("Try again") { Task { await shares.open() } }.buttonStyle(.foliumPrimary).part("shares-again")
        case .open, nil: EmptyView()
        }
    }
}

/// The album as guests see it, and what has to be known about it.
private struct SharedDesk: View {
    let models: Models
    @Binding var asking: Asking?
    let album: SharedAlbumInfo
    @State private var height = 800.0

    private var shares: SharesModel { models.shares }

    var body: some View {
        SteadyScroll {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    Text("Shared albums").font(.display(34)).kerning(-0.8).frame(height: 41.5).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button { asking = .share(.guest(album.id, photo: nil)) } label: { Signed("Guest preview", .eye) }
                        .buttonStyle(.folium)
                        .part("guest-preview")
                }
                SendingRemark(shares: shares).padding(.top, 13)
                if let remark = album.remark(shares.trouble) {
                    // What was refused is asked again only when somebody wants it.
                    Remark(text: remark, part: "album-remark") { if album.refused != nil { TryAgain(shares: shares) } }.padding(.top, 13)
                }
                if shares.needsReview {
                    Remark(text: """
                        The list of shared albums was restored. An album that you closed since, or a code that you revoked, can be open \
                        again. Look through the albums that are live, and close what guests should not see.
                        """, part: "shares-review") {
                        Button("I have looked") { Task { await shares.reviewed() } }.buttonStyle(FoliumButtonStyle(size: 12)).part("shares-reviewed")
                    }
                    .padding(.top, 13)
                }
                GuestHero(shares: shares, album: album.guestAlbum, name: album.name, access: album.access)
                    // The mockup gives it three tenths of the window.
                    .frame(height: min(380, max(190, ((height + HeaderBar.height) * 0.3).rounded())))
                    .part("shared-hero")
                    .padding(.top, 17)
                    .padding(.bottom, 20)
                if !album.introduction.isEmpty {
                    Words(album.introduction).textSelection(.enabled).padding(.bottom, 16).part("shared-introduction")
                }
                Text("Approved selection").font(.ui(15, .semibold)).frame(height: 34)
                    .accessibilityAddTraits(.isHeader)
                GuestGrid(shares: shares, photos: album.photos, part: "shared-photo").padding(.top, 13)
            }
            .padding(.top, 22)
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
        .background(Palette.canvas)
        .part("shared-desk")
        .id(album.id)
    }
}

/// Why nothing is sent, and what helps. Nothing if all is well.
private struct SendingRemark: View {
    let shares: SharesModel

    var body: some View {
        if let trouble = shares.troubleSentence {
            Remark(text: trouble, part: "sending-trouble") {
                if let key = shares.keyToCopy {
                    Button("Copy key") {
                        Clipboard.copy(key)
                        shares.saysCopied("Key")
                    }
                    .buttonStyle(FoliumButtonStyle(size: 12)).part("copy-key")
                }
                TryAgain(shares: shares)
            }
        }
    }
}

private struct TryAgain: View {
    let shares: SharesModel

    var body: some View {
        Button("Try again") { Task { await shares.tryAgain() } }.buttonStyle(FoliumButtonStyle(size: 12)).part("try-again")
    }
}

/// Something that somebody should know and not only find.
struct Remark<Ways: View>: View {
    let text: String
    let part: String
    /// What can be done about it.
    @ViewBuilder var ways: Ways

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.ui(12)).foregroundStyle(Color(0xE8C7A5)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            ways
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(0x302B24), in: .rect(cornerRadius: 7))
        .part(part)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Who can open it

private struct GuestAccess: View {
    let models: Models
    @Binding var asking: Asking?
    let album: SharedAlbumInfo
    @AppStorage("inspector width") private var width = 270.0
    @Environment(\.windowWidth) private var window

    private var shares: SharesModel { models.shares }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Guest access").font(.ui(15, .semibold)).frame(height: 19.5).accessibilityAddTraits(.isHeader)
                code.padding(.top, 16)
                ForEach(album.otherCodes, id: \.id) { other in
                    line(other.code ?? "Another code", other.standing)
                }
                line(album.viewing.title, album.viewing.text).part("viewing").padding(.top, 16)
                if shares.hasOthers { line("Of another Mac", SharedScreen.others).part("shares-others") }
                line("Viewing copies only", "No file names, places, camera details or original files.")
                privateLibrary.padding(.top, 17)
            }
            .padding(.top, 22)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .frame(width: Navigator.width(width, in: Navigator.inspectorWidths, window: window) - 1)
        .background(Palette.inspector)
        .padding(.leading, 1)
        .background(Palette.line)
        .part("guest-access")
        .overlay(alignment: .leading) {
            PanelEdge(panel: "inspector", width: $width, usual: 270, limits: Navigator.inspectorWidths, isLeading: false)
                .offset(x: -3)
        }
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Guest access")
    }

    private var code: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Invite code").frame(height: 14.7)
            // One that was revoked can still work for some seconds, and that is said first.
            if album.needsCode, album.mainCode?.state != .takingBack {
                Text("Nobody has a code").foregroundStyle(Palette.quiet).frame(height: 33.6).padding(.top, 5)
            } else if let main = album.mainCode {
                CodeText(code: main.code ?? "Not on this Mac").opacity(main.state == .takenBack || main.state == .neverSent ? 0.45 : 1)
                    .part("share-code")
                    .padding(.top, 5)
                Text(main.standing).font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(2).frame(minHeight: 15).padding(.top, 3)
                if main.state == .good || main.state == .waiting, let code = main.code, let link = main.link {
                    HStack(spacing: 8) {
                        copy("Copy link", link, "Link").part("copy-link")
                        copy("Copy code", code, "Code").part("copy-code")
                    }
                    .padding(.top, 11)
                }
            }
            if album.needsCode {
                Button("Make a new code") { run { await shares.makeCode($0) } }
                    .buttonStyle(FoliumButtonStyle(size: 12, isWide: true))
                    .part("new-code")
                    .padding(.top, 8)
            }
            if !models.home.isFolder {
                Text("Pretend site · Nothing is uploaded").font(.ui(12)).foregroundStyle(Palette.quiet).frame(height: 15).padding(.top, 10)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .part("code-well")
        .accessibilityElement(children: .contain)
    }

    private func copy(_ title: String, _ text: String, _ what: String) -> some View {
        Button(title) {
            Clipboard.copy(text)
            shares.saysCopied(what)
        }
        .buttonStyle(FoliumButtonStyle(size: 12, isWide: true))
    }

    private func line(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(13, .semibold))
            Words(text, size: 12, line: 1.4)
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var privateLibrary: some View {
        let source = album.album.flatMap { models.albums.album($0) }
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Private library").frame(height: 14.7)
            Text(source?.name ?? "Handpicked photos").font(.ui(14, .medium)).lineLimit(2).padding(.top, 12)
            Words("New photos and later edits stay private.", size: 12, line: 1.4).padding(.top, 6)
            if let source {
                Button { Task { await models.navigator.show(.album(source.id)) } } label: { Signed("Open private album", .album) }
                    .buttonStyle(FoliumButtonStyle(isWide: true))
                    .part("open-private")
                    .padding(.top, 12)
            }
            VStack(spacing: 2) { ways }.padding(.top, 10)
        }
    }

    /// What can be done with it now.
    @ViewBuilder private var ways: some View {
        if let main = album.mainCode, main.canBeRevoked {
            way("Revoke code…", .lock, "revoke-code") { asking = .share(.revoke(album: album.id, code: main.id)) }
        }
        switch album.state {
        case .waiting:
            way("Stop publishing", .close, "stop-sharing") { run { await shares.stop($0) } }
        case .live, .unknown:
            way("Close album…", .close, "close-shared") { asking = .share(.close(album.id)) }
        case .closed, .stopped, .needsApproval:
            if !album.isErased {
                way("Share again…", .share, "share-again") { asking = .share(.approveAgain(album.id)) }
                if album.state != .needsApproval {
                    way("Erase title and introduction…", .pencil, "erase-words") { asking = .share(.erase(album.id)) }
                }
            }
        case .closing, .stopping: EmptyView()
        }
    }

    private func way(_ title: String, _ sign: Glyph, _ part: String, _ action: @escaping () -> Void) -> some View {
        QuietButton(title, sign, action: action).part(part).frame(maxWidth: .infinity)
    }

    private func run(_ work: @escaping (Int64) async -> Void) {
        let id = album.id
        Task { await work(id) }
    }
}

/// A code, large enough to read it to somebody.
struct CodeText: View {
    let code: String

    var body: some View {
        Text(code)
            .font(.system(size: 16, design: .monospaced))
            .kerning(0.4)
            .foregroundStyle(Color(0xB7D8BE))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .textSelection(.enabled)
            .frame(height: 33.6)
            // Otherwise it is read as words.
            .speechSpellsOutCharacters()
    }
}

/// What can be pasted elsewhere. A check looks at it here and leaves the clipboard of the Mac alone.
@MainActor
enum Clipboard {
    private(set) static var last = ""

    static func copy(_ text: String) {
        last = text
        guard Acceptance.requested == nil else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: The list

/// All albums that are or were shared, in place of the sidebar.
struct SharedList: View {
    let models: Models

    private var shares: SharesModel { models.shares }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shared albums").font(.ui(11, .semibold)).kerning(0.2).foregroundStyle(Palette.heading)
                .padding(.leading, 6)
                .frame(height: 23)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, -3)
            ForEach(Array(shares.albums.enumerated()), id: \.element.id) { index, album in
                row(album).part("shared-row-\(index)")
            }
            QuietButton("Back to catalog", .back) { models.navigator.open(.catalog) }.part("shared-back")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ album: SharedAlbumInfo) -> some View {
        let isShown = album.id == shares.shown?.id
        return Button { shares.chosen = album.id } label: {
            VStack(alignment: .leading, spacing: 0) {
                GuestPictureView(shares: shares, name: album.guestAlbum.top?.small)
                    .frame(height: 80)
                    .clipShape(.rect(cornerRadius: 5))
                Text(album.name).font(.ui(14, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(minHeight: 19.6).padding(.top, 7)
                HStack(spacing: 6) {
                    Circle().fill(colour(album.light)).frame(width: 6, height: 6)
                    Text("\(album.standing) · \(counted(album.photos.count, "photo"))").lineLimit(1)
                }
                .font(.ui(12))
                .foregroundStyle(Palette.quiet)
                .frame(height: 16.8)
                .padding(.top, 4)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isShown ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(album.name)
        .accessibilityValue("\(album.standing), \(counted(album.photos.count, "photo"))")
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func colour(_ light: SharedAlbumInfo.Light) -> Color {
        switch light {
        case .on: Palette.sage
        case .between: Palette.copper
        case .off: Palette.faint
        }
    }
}
