import FoliumKit
import SwiftUI

/// Everything about the selected photo.
struct InspectorPanel: View {
    let models: Models
    @Binding var asking: Asking?

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    var body: some View {
        VStack(spacing: 0) {
            tabs
            if let details = library.details, let first = details.files.first {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        switch navigator.tab {
                        case .details: DetailsTab(models: models, asking: $asking, details: details, first: first)
                        case .files: FilesTab(models: models, details: details)
                        case .versions: VersionsTab(details: details, first: first)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
                .textSelection(.enabled)
            } else {
                Text("Select a photo to see its details.")
                    .foregroundStyle(Palette.quiet)
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: 269)
        .background(Palette.inspector)
        .padding(.leading, 1)
        .background(Palette.line)
        .part("inspector")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(InspectorTab.allCases) { tab in
                let isOn = navigator.tab == tab
                Button { navigator.tab = tab } label: {
                    Text(tab.title)
                        .font(.ui(13, isOn ? .medium : .regular))
                        .foregroundStyle(isOn ? Palette.ivory : Palette.quiet)
                        .frame(maxWidth: .infinity)
                        .frame(height: 39)
                        .overlay(alignment: .bottom) { if isOn { Palette.sage.frame(height: 2) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part("tab-\(tab.rawValue)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }
}

/// A group of the inspector, with a line above it.
private struct Block<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Palette.line.frame(height: 1)
        content.padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailsTab: View {
    let models: Models
    @Binding var asking: Asking?
    let details: LibraryDetails
    let first: LibraryFile

    private var library: LibraryModel { models.library }
    /// A RAW speaks for the photo. A JPEG fills in what the RAW leaves out.
    private var known: LibraryFile { details.files.first { $0.camera != nil } ?? first }

    var body: some View {
        head.padding(.top, 16).padding(.bottom, 16)
        Block { capture }
        Block { keywords }
        Block { location }
        Block { locations }
        if !details.pairs.isEmpty || details.lacksMotion || !models.albums.albums.isEmpty {
            Block {
                VStack(alignment: .leading, spacing: 12) {
                    if details.lacksMotion {
                        Label("The motion of this Live Photo has not been found.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(Palette.copper)
                    }
                    ForEach(details.pairs, id: \.pairing) { PairChoice(model: library, pair: $0) }
                    if let capture = library.selection, library.selected.count == 1 {
                        AlbumMembership(model: models.albums, scope: library.scope, capture: capture)
                    }
                }
            }
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(name).font(.ui(16, .semibold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { models.navigator.tab = .files } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up").font(.ui(11))
                        Text(counted(details.files.count, "file")).font(.ui(12))
                    }
                    .foregroundStyle(Palette.quiet)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 22)
            HStack(spacing: 0) {
                Stars(rating: Int(details.rating), size: 17, width: 23, height: 26, part: "star") { stars in
                    Task { await library.rate(stars) }
                }
                .part("stars")
                Spacer()
                Button { Task { await library.toggleFlag() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: details.flagged ? "flag.fill" : "flag").font(.ui(12))
                        Text(details.flagged ? "Flagged" : "Flag").font(.ui(13, .medium))
                    }
                    .foregroundStyle(details.flagged ? Palette.soft : Palette.quiet)
                    .frame(width: 91, height: 33)
                    .background(details.flagged ? Palette.tint : .white.opacity(0.03), in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part("flag")
                .accessibilityAddTraits(details.flagged ? .isSelected : [])
            }
            .frame(height: 33)
            .padding(.top, 7)
            Button { models.navigator.open(.edit) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3").font(.ui(13))
                    Text("Edit photo").font(.ui(13, .medium))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(Palette.button, in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(0x4D6654)) }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("edit")
            .padding(.top, 13)
        }
    }

    private var name: String {
        library.selected.count > 1
            ? "\(library.selected.count.formatted()) selected"
            : library.selectedIndex.flatMap { library.item(at: $0)?.name } ?? first.name
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Capture").frame(height: 15)
            HStack(spacing: 10) {
                Image(systemName: "camera").font(.ui(13)).foregroundStyle(Palette.quiet).accessibilityHidden(true)
                Text(known.camera ?? "Camera not recorded")
                    .font(.ui(13, .medium))
                    .foregroundStyle(known.camera == nil ? Palette.quiet : Palette.ivory)
            }
            .frame(height: 18)
            .padding(.top, 12)
            Text(known.lens ?? " ").font(.ui(12.5)).foregroundStyle(Palette.quiet).lineLimit(1)
                .frame(height: 18)
                .padding(.top, 6)
            exposure.padding(.top, 12)
            VStack(spacing: 7) {
                if let captured = details.captured {
                    spec("Captured", PhotoTime.text(captured))
                } else {
                    spec("Captured", "No date in the file", warns: true)
                }
                if let sized = details.files.first(where: { $0.width != nil }), let width = sized.width,
                   let height = sized.height {
                    spec("Dimensions", "\(width) × \(height)")
                }
                spec("File size", Int64(details.files.reduce(0) { $0 + $1.size }).formatted(.byteCount(style: .file)))
            }
            .padding(.top, 18)
        }
    }

    private var exposure: some View {
        let parts = known.settings?.components(separatedBy: " · ") ?? []
        return HStack(spacing: 0) {
            if parts.isEmpty {
                Text("Exposure not recorded").foregroundStyle(Palette.quiet).frame(maxWidth: .infinity)
            }
            ForEach(parts, id: \.self) { part in
                if part != parts.first { Color.white.opacity(0.12).frame(width: 1, height: 16) }
                Text(part).monospacedDigit().frame(maxWidth: .infinity)
            }
        }
        .font(.ui(12.5))
        .foregroundStyle(Palette.calm)
        .padding(.horizontal, 8)
        .frame(height: 35)
        .background(Palette.sunken, in: .rect(cornerRadius: 6))
        .part("exposure")
    }

    private func spec(_ name: String, _ value: String, warns: Bool = false) -> some View {
        HStack {
            Text(name).foregroundStyle(Palette.quiet)
            Spacer()
            Text(value).foregroundStyle(warns ? Palette.copper : Palette.calm).monospacedDigit()
        }
        .font(.ui(12))
        .frame(height: 17)
        .accessibilityElement(children: .combine)
    }

    private var keywords: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                SectionTitle("Keywords")
                Spacer()
                IconButton(name: "Add keyword", symbol: "plus", width: 32, height: 32, size: 13) { asking = .keyword }
                    .part("add-keyword")
            }
            .frame(height: 32)
            if details.keywords.isEmpty {
                Text("No keywords yet").font(.ui(12)).foregroundStyle(Palette.quiet)
            } else {
                Flow {
                    ForEach(details.keywords, id: \.self) { word in
                        Menu {
                            Button("Find “\(word)”") { Task { await library.find(word) } }
                            Button("Take Off") { Task { await library.setKeyword(word, on: false) } }
                        } label: {
                            Text(word).font(.ui(12)).foregroundStyle(Palette.soft)
                                .padding(.horizontal, 8)
                                .frame(height: 25)
                                .background(Palette.chip, in: .rect(cornerRadius: 5))
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var location: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Location").frame(height: 15)
            VStack(alignment: .leading, spacing: 4) {
                Text("Not on a map yet").font(.ui(12.5, .medium)).foregroundStyle(Palette.calm)
                if let captured = details.captured {
                    Button("Show the whole day") {
                        var view = LibraryView()
                        view.filters.period = String(captured.prefix(10))
                        Task { await models.navigator.show(view) }
                    }
                    .buttonStyle(.plain)
                    .font(.ui(12))
                    .foregroundStyle(Palette.soft)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .bottomLeading)
            .background(Color(0x24342D), in: .rect(cornerRadius: 6))
            .help("Folium does not read positions from files yet.")
        }
    }

    private var locations: some View {
        let places = Self.places(details.files)
        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("File locations").frame(height: 15).padding(.bottom, 10)
            ForEach(places, id: \.name) { place in
                HStack(spacing: 10) {
                    Image(systemName: place.isArchive ? "externaldrive" : Sidebar.symbol(for: place.name))
                        .font(.ui(13)).foregroundStyle(Palette.quiet).frame(width: 16).accessibilityHidden(true)
                    Text(place.name).font(.ui(12.5)).foregroundStyle(Palette.calm).lineLimit(1)
                    Spacer()
                    Text(place.state).font(.ui(12)).foregroundStyle(place.isGood ? Palette.sage : Palette.copper)
                }
                .frame(height: 27)
                .accessibilityElement(children: .combine)
            }
            Button { models.navigator.tab = .files } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.ui(10))
                    Text(details.files.count == 1 ? "Inspect the file"
                        : details.files.count == 2 ? "Inspect both files" : "Inspect all files").font(.ui(13))
                }
                .foregroundStyle(Palette.quiet)
                .frame(height: 30)
                .padding(.leading, 13)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private struct Whereabouts {
        let name: String
        let isArchive: Bool
        let state: String
        let isGood: Bool
    }

    /// One line for each place. The least certain of its files speaks for it.
    private static func places(_ files: [LibraryFile]) -> [Whereabouts] {
        var names: [String] = []
        for place in files.flatMap(\.places) where !names.contains(place.storage) { names.append(place.storage) }
        return names.map { name in
            let here = files.map { file in file.places.filter { $0.storage == name } }
            let known = here.flatMap { $0 }
            let isArchive = known.contains(where: \.onArchive)
            if let trouble = known.first(where: { $0.state != .seen && $0.state != .verified }) {
                return Whereabouts(name: name, isArchive: isArchive, state: trouble.state.explanation, isGood: false)
            }
            guard isArchive else { return Whereabouts(name: name, isArchive: false, state: "Original", isGood: true) }
            let isWhole = here.allSatisfy { $0.contains { $0.state == .verified } }
            return Whereabouts(name: name, isArchive: true, state: isWhole ? "Verified" : "In part", isGood: isWhole)
        }
    }
}

private struct FilesTab: View {
    let models: Models
    let details: LibraryDetails

    var body: some View {
        ForEach(Array(details.files.enumerated()), id: \.offset) { index, file in
            FileRow(file: file).padding(.vertical, 16).part("file-\(index)")
            Palette.line.frame(height: 1)
        }
        ForEach(details.pairs, id: \.pairing) { PairChoice(model: models.library, pair: $0).padding(.top, 14) }
    }
}

private struct VersionsTab: View {
    let details: LibraryDetails
    let first: LibraryFile

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "camera").foregroundStyle(Palette.soft).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Original").font(.ui(13, .medium)).foregroundStyle(Palette.soft)
                    Text(first.name).font(.ui(12)).foregroundStyle(Palette.quiet)
                }
                Spacer()
            }
            .padding(12)
            .background(Palette.tint, in: .rect(cornerRadius: 6))
            .accessibilityElement(children: .combine)
            Text("Other versions appear here once Folium can edit. The original always stays as it is.")
                .font(.ui(12))
                .foregroundStyle(Palette.quiet)
        }
        .padding(.top, 16)
    }
}

enum PhotoTime {
    /// "Oct 8, 2025 · 18:24", by the camera's own clock.
    static func text(_ captured: String) -> String {
        let day = DateMark(period: String(captured.prefix(10)), index: 0, captures: 0, videos: 0)
        return "\(day.title()) · \(captured.dropFirst(11).prefix(5))"
    }
}

struct PairChoice: View {
    let model: LibraryModel
    let pair: PossiblePair

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
            HStack(spacing: 14) {
                if pair.together != true {
                    Button("Same Photo") { Task { await model.answer(pair, together: true) } }
                }
                if pair.together != false {
                    Button("Keep Separate") { Task { await model.answer(pair, together: false) } }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.soft)
        }
        .font(.ui(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.sunken, in: .rect(cornerRadius: 6))
    }

    private var text: String {
        switch pair.together {
        case nil: "\(pair.otherName) looks like the same photo."
        case true? where pair.automatic:
            "Shown as one photo with \(pair.otherName) automatically: \(pair.basis)."
        case true?: "Shown as one photo with \(pair.otherName)."
        case false?: "Kept separate from \(pair.otherName)."
        }
    }
}

/// One file, with every place that holds it.
struct FileRow: View {
    let file: LibraryFile

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(file.name).font(.ui(13, .medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(Int64(file.size).formatted(.byteCount(style: .file))).foregroundStyle(Palette.quiet)
            }
            Label(file.archiveStatus, systemImage: file.archived ? "checkmark.seal" : "exclamationmark.triangle")
                .foregroundStyle(file.archived ? Palette.sage : Palette.copper)
            ForEach(Array(file.places.enumerated()), id: \.offset) { _, place in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(place.storage) · \(place.path)")
                        .foregroundStyle(Palette.calm)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(established(place)).foregroundStyle(Palette.quiet)
                }
                .font(.ui(11.5))
            }
        }
        .font(.ui(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func established(_ place: FilePlace) -> String {
        guard let at = place.at else { return place.state.explanation }
        let date = Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .shortened)
        return "\(place.state.explanation), \(date)"
    }
}
