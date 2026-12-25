import FoliumKit
import SwiftUI

/// The photographer's albums in the sidebar.
struct AlbumList: View {
    let model: AlbumsModel
    @Binding var place: Place
    @State private var naming: Naming?
    @State private var name = ""

    /// What the name in the dialog is for.
    enum Naming {
        case new
        case existing(AlbumInfo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionTitle("Albums")
                Spacer()
                Menu {
                    Button("New Album…") { ask(.new, "") }
                    Button("New Smart Album…") { model.startEditing() }
                } label: {
                    Image(systemName: "plus").accessibilityLabel("New album")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 10)
            ForEach(model.albums, id: \.id) { album in
                SidebarRow(title: album.name, symbol: album.smart ? "gearshape" : "rectangle.stack",
                           count: model.counts[album.id]?.photos, isSelected: isShown(album)) {
                    place = .album(album.id)
                }
                .contextMenu {
                    if album.smart { Button("Edit Rule…") { model.startEditing(album) } }
                    Button("Rename…") { ask(.existing(album), album.name) }
                    Button("Put Away") { Task { await model.putAway(album) } }
                }
            }
            if !model.putAway.isEmpty {
                DisclosureGroup("Put away") {
                    ForEach(model.putAway, id: \.id) { album in
                        Button("Bring Back “\(album.name)”") { Task { await model.bringBack(album) } }
                            .buttonStyle(.link)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
            }
        }
        .alert(title, isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) {
            naming in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save(naming) }
        }
    }

    private var title: String {
        if case .existing = naming { "Rename Album" } else { "New Album" }
    }

    private func isShown(_ album: AlbumInfo) -> Bool {
        if case .album(let id, _) = place { id == album.id } else { false }
    }

    private func ask(_ naming: Naming, _ name: String) {
        self.name = name
        self.naming = naming
    }

    private func save(_ naming: Naming) {
        let name = name
        Task {
            switch naming {
            case .new: if let id = await model.createAlbum(name) { place = .album(id) }
            case .existing(let album): await model.changeName(of: album, to: name)
            }
        }
    }
}

/// What went wrong with an album last, and the way back from the last change.
struct AlbumNotice: View {
    let model: AlbumsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.copper)
            }
            if let undo = model.undo {
                Button(undo.title, systemImage: "arrow.uturn.backward") { Task { await model.undoLast() } }
                    .buttonStyle(.link)
            }
        }
        .font(.caption)
        .padding(.horizontal, 10)
    }
}

/// Where the selected photo belongs, and why.
struct AlbumMembership: View {
    let model: AlbumsModel
    let scope: LibraryScope
    let capture: Int64
    @State private var belonging: Belonging?

    /// Asked again when any of this changes.
    private struct Question: Equatable {
        let album: Int64?
        let capture: Int64
        let revision: UInt64?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let album, let belonging {
                SectionTitle(album.name)
                if album.smart { reasons(belonging) }
                choices(album, belonging)
            }
            Menu("Add to Album") {
                ForEach(model.albums.filter { $0.id != album?.id }, id: \.id) { other in
                    Button(other.name) { choose(.include, other) }
                }
            }
            .fixedSize()
            .disabled(model.albums.allSatisfy { $0.id == album?.id })
        }
        .font(.callout)
        .task(id: Question(album: album?.id, capture: capture, revision: model.revision)) {
            belonging = album.flatMap { model.belonging(of: capture, in: $0.id) }
        }
    }

    private var album: AlbumInfo? {
        if case .album(let id, _) = scope { model.album(id) } else { nil }
    }

    @ViewBuilder private func reasons(_ belonging: Belonging) -> some View {
        Text(belonging.headline)
        ForEach(Array(belonging.reasons.enumerated()), id: \.offset) { _, reason in
            Label(reason.account(model.choices), systemImage: symbol(reason))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func symbol(_ reason: RuleReason) -> String {
        if reason.answer == .unknown { return "questionmark.circle" }
        return reason.helps ? "checkmark.circle" : "xmark.circle"
    }

    @ViewBuilder private func choices(_ album: AlbumInfo, _ belonging: Belonging) -> some View {
        if album.smart {
            if belonging.choice != .include { Button("Always Include") { choose(.include, album) } }
            if belonging.choice != .exclude { Button("Keep Out") { choose(.exclude, album) } }
            if belonging.choice != .unsaid { Button("Follow the Rule") { choose(.unsaid, album) } }
        } else {
            Button("Take Out of Album") { choose(.unsaid, album) }
                .help("Changes the album only. The photo stays in the library.")
        }
    }

    private func choose(_ choice: AlbumChoice, _ album: AlbumInfo) {
        Task { await model.choose(choice, for: [capture], in: album) }
    }
}
