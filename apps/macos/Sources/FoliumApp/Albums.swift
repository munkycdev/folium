import FoliumKit
import SwiftUI

/// What went wrong with an album last, and the way back from the last change.
struct AlbumNotice: View {
    let models: Models

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = models.albums.message {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.copper)
            }
            if models.lastChange.isAboutAlbums, let title = models.lastChange.title {
                Button(title, systemImage: "arrow.uturn.backward") { Task { await models.lastChange.takeBack() } }
                    .buttonStyle(.link)
            }
        }
        .font(.ui(11.5))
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
        }
        .font(.ui(12))
        .buttonStyle(.plain)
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
                .font(.ui(11.5))
                .foregroundStyle(Palette.quiet)
        }
    }

    private func symbol(_ reason: RuleReason) -> String {
        if reason.answer == .unknown { return "questionmark.circle" }
        return reason.helps ? "checkmark.circle" : "xmark.circle"
    }

    @ViewBuilder private func choices(_ album: AlbumInfo, _ belonging: Belonging) -> some View {
        Group {
            if album.smart {
                if belonging.choice != .include { Button("Always include") { choose(.include, album) } }
                if belonging.choice != .exclude { Button("Keep out") { choose(.exclude, album) } }
                if belonging.choice != .unsaid { Button("Follow the rule") { choose(.unsaid, album) } }
            } else {
                Button("Take out of the album") { choose(.unsaid, album) }
                    .help("Changes the album only. The photo stays in the library.")
            }
        }
        .foregroundStyle(Palette.soft)
    }

    private func choose(_ choice: AlbumChoice, _ album: AlbumInfo) {
        Task { await model.choose(choice, for: [capture], in: album) }
    }
}
