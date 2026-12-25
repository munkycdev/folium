import FoliumKit
import SwiftUI

/// The small questions of the window.
struct Dialog: View {
    let asking: Asking
    let models: Models
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var library: LibraryModel { models.library }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.display(22)).accessibilityAddTraits(.isHeader)
            switch asking {
            case .help: help
            case .sources: sources
            default: field
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(Palette.inspector)
        .foregroundStyle(Palette.ivory)
        .font(.ui(13))
        .tint(Palette.sage)
    }

    private var title: String {
        switch asking {
        case .newAlbum: "New album"
        case .albumName: "Rename album"
        case .keyword: "Add a keyword"
        case .pinName: "Pin this view"
        case .sources: "Add a source"
        case .help: "Guide and shortcuts"
        }
    }

    // MARK: Names

    private var field: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .padding(10)
                .background(Palette.sunken, in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.12)) }
                .focused($isTyping)
                .onSubmit(save)
            if case .keyword = asking, !known.isEmpty {
                Flow {
                    ForEach(known, id: \.self) { word in
                        Button(word) { text = word; save() }.buttonStyle(.folium)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.folium).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.foliumPrimary).disabled(trimmed.isEmpty)
            }
        }
        .onAppear {
            switch asking {
            case .albumName(let album): text = album.name
            case .pinName: text = models.title
            default: break
            }
            isTyping = true
        }
    }

    private var prompt: String { if case .keyword = asking { "Keyword" } else { "Name" } }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Keywords that other photos have.
    private var known: [String] {
        let here = Set(library.details?.keywords ?? [])
        return models.albums.choices.keywords.filter {
            !here.contains($0) && (trimmed.isEmpty || $0.localizedStandardContains(trimmed))
        }.prefix(8).map { $0 }
    }

    private func save() {
        let name = trimmed
        guard !name.isEmpty else { return }
        Task {
            switch asking {
            case .newAlbum(let photos):
                if let id = await models.albums.createAlbum(name, with: photos), photos.isEmpty {
                    await models.navigator.show(.album(id))
                }
            case .albumName(let album): await models.albums.changeName(of: album, to: name)
            case .keyword: await library.setKeyword(name)
            case .pinName: await library.pinView(named: name)
            case .sources, .help: break
            }
        }
        dismiss()
    }

    // MARK: Sources

    private var sources: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("OneDrive, Apple Photos and Google Photos are not connected in this build. Folium will only ever read from a source, and each one waits for your permission.")
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("See the coverage") { models.navigator.open(.archive); dismiss() }.buttonStyle(.folium)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.foliumPrimary).keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: Help

    private static let shortcuts = [
        ("Space", "Look at the photo large"), ("← → ↑ ↓", "Move through the grid"),
        ("1 to 5, 0", "Rate, or take the rating off"), ("P", "Flag"), ("B", "Lightbox"),
        ("C", "Compare two photos"), ("F", "Filters"), ("⇧ F", "Focus mode"), ("I", "Inspector"),
        ("T", "Timeline"), ("Home, End", "First and last photo"), ("⌘ K", "Search"),
        ("⌘ [ and ⌘ ]", "Back and forward"), ("Esc", "Leave what is open"),
    ]

    private var help: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Originals stay as they are. Folium never deletes a photo or a video.")
                .foregroundStyle(Palette.soft)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(Self.shortcuts, id: \.0) { key, meaning in
                    GridRow {
                        Text(key).font(.ui(12.5, .medium))
                        Text(meaning).font(.ui(12.5)).foregroundStyle(Palette.quiet)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.foliumPrimary).keyboardShortcut(.cancelAction)
            }
        }
    }
}
