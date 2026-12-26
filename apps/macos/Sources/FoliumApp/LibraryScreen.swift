import FoliumKit
import SwiftUI

/// The grid with its date strip.
struct LibraryScreen: View {
    let model: LibraryModel
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var columns = 1
    @FocusState private var gridFocused: Bool

    private static let tile: CGFloat = 168
    private static let gap: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            if model.waitingPairs > 0 && model.scope == .section(.all) && model.search.isEmpty {
                PairBanner(model: model)
            }
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.copper)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            if model.total == 0 {
                empty
            } else {
                HStack(spacing: 0) {
                    grid
                    DateStrip(model: model) { index in
                        position.scrollTo(id: index, anchor: .top)
                    }
                }
            }
        }
        .background(Palette.canvas)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(model.isLoading ? "Loading" : title, systemImage: "photo.on.rectangle")
        } description: {
            Text(explanation)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var title: String {
        if !model.search.isEmpty { return "No file name contains “\(model.search)”" }
        return switch model.scope {
        case .section(.notArchived): "Nothing is missing"
        case .section: "No photos yet"
        case .album(_, undecided: true): "Everything could be decided"
        case .album, .rule: "No photos here"
        }
    }

    private var explanation: String {
        if !model.search.isEmpty { return "Folium searches file names for now." }
        return switch model.scope {
        case .section(.notArchived): "Every file Folium knows about has a verified copy on the archive."
        case .section: "Import a card, or scan an archive drive that already holds photos."
        case .album(_, undecided: true): "The files say enough for this rule."
        case .album: "A Smart Album fills itself. For any other album, select a photo and use Add to Album in the inspector."
        case .rule: "No photo matches the rule."
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: columns),
                      spacing: Self.gap) {
                ForEach(0..<model.total, id: \.self) { index in
                    PhotoTile(item: model.item(at: index),
                              picture: model.item(at: index).flatMap { model.thumbnails[$0.capture] },
                              isSelected: model.selectedIndex == index)
                        .onTapGesture {
                            gridFocused = true
                            model.select(index)
                        }
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        // A margin and not padding, so that going to a photo keeps it.
        .contentMargins(16, for: .scrollContent)
        .scrollPosition($position)
        .onChange(of: model.scope) { position.scrollTo(edge: .top) }
        .onChange(of: model.search) { position.scrollTo(edge: .top) }
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { shown in
            guard let first = shown.min(), let last = shown.max() else { return }
            Task { await model.look(at: first..<last + 1) }
        }
        .onGeometryChange(for: Int.self) { proxy in
            max(1, Int((proxy.size.width - 32 + Self.gap) / (Self.tile + Self.gap)))
        } action: { columns = $0 }
        .focusable()
        .focused($gridFocused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let offset = switch direction {
            case .left: -1
            case .right: 1
            case .up: -columns
            case .down: columns
            @unknown default: 0
            }
            Task {
                if let index = await model.moveSelection(by: offset) { position.scrollTo(id: index) }
            }
        }
        .accessibilityLabel("Photos")
    }
}

struct PhotoTile: View {
    let item: GridPhoto?
    let picture: Data?
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            frame
            Text(item?.name ?? " ")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(8)
        }
        .background(Palette.sidebar)
        .clipShape(.rect(cornerRadius: 6))
        .overlay { border }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenName)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var spokenName: String {
        item.map { "\($0.name), \($0.badge)" } ?? "Loading"
    }

    private var border: some View {
        let color: Color = isSelected ? Palette.copper : .white.opacity(0.06)
        return RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: isSelected ? 2 : 1)
    }

    private var frame: some View {
        Rectangle()
            .fill(.white.opacity(0.05))
            .aspectRatio(3 / 2, contentMode: .fit)
            .overlay { image }
            .clipped()
            .overlay(alignment: .topLeading) { badge }
    }

    @ViewBuilder private var badge: some View {
        if let badge = item?.badge {
            Text(badge)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.black.opacity(0.65), in: .rect(cornerRadius: 4))
                .padding(6)
        }
    }

    @ViewBuilder private var image: some View {
        if let picture, let image = NSImage(data: picture) {
            Image(nsImage: image).resizable().scaledToFill()
        } else if let item {
            // Videos have no poster frame yet. Other gaps fill when the archive returns.
            Image(systemName: item.hasVideo ? "video" : "photo")
                .font(.title2)
                .foregroundStyle(.tertiary)
        }
    }
}

/// Time runs down the side. Each mark is as wide as its share of photos.
struct DateStrip: View {
    let model: LibraryModel
    let jump: (Int) -> Void
    @State private var hovered: DateMark?

    var body: some View {
        let most = model.marks.map(\.captures).max() ?? 1
        ScrollView(showsIndicators: false) {
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(model.marks) { mark in
                    let isCurrent = model.currentMark == mark
                    Button { jump(mark.index) } label: {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(mark.title()).font(.caption2).lineLimit(1)
                            Capsule()
                                .frame(width: 10 + 60 * CGFloat(mark.captures) / CGFloat(most), height: 4)
                        }
                        .foregroundStyle(isCurrent ? Palette.copper : Palette.sage)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("\(mark.title())\n\(mark.contents)")
                    .accessibilityLabel("\(mark.title()), \(mark.contents)")
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
        }
        .frame(width: 100)
        .background(Palette.sidebar.opacity(0.6))
    }
}

/// RAW and JPEG files stay apart until the photographer says otherwise (ADR 002).
struct PairBanner: View {
    let model: LibraryModel

    var body: some View {
        HStack {
            Image(systemName: "square.on.square").accessibilityHidden(true)
            Text("\(counted(model.waitingPairs, "RAW and JPEG pair looks", "RAW and JPEG pairs look")) like one photo each. They match by name, folder and capture time.")
            Spacer()
            Button("Show as One Photo") { Task { await model.confirmPairs() } }
                .help("You can separate any pair later. No file is changed.")
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Palette.sidebar)
    }
}

struct Inspector: View {
    let model: LibraryModel
    let albums: AlbumsModel

    var body: some View {
        ScrollView {
            if let details = model.details, let first = details.files.first {
                VStack(alignment: .leading, spacing: 20) {
                    shot(details, first)
                    if details.lacksMotion {
                        Label("The motion of this Live Photo has not been found.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(Palette.copper)
                    }
                    ForEach(details.pairs, id: \.pairing) { pair in PairChoice(model: model, pair: pair) }
                    if let capture = model.selection {
                        AlbumMembership(model: albums, scope: model.scope, capture: capture)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("Files")
                        ForEach(details.files, id: \.name) { FileRow(file: $0) }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Select a photo to see its details.")
                    .foregroundStyle(.secondary)
                    .padding(18)
            }
        }
        .frame(width: 280)
        .background(Palette.sidebar)
        .textSelection(.enabled)
    }

    private func shot(_ details: LibraryDetails, _ first: LibraryFile) -> some View {
        // A RAW speaks for the photo. A JPEG fills in what the RAW leaves out.
        let known = details.files.first { $0.camera != nil } ?? first
        let sized = details.files.first { $0.width != nil }
        let index = model.selectedIndex
        return VStack(alignment: .leading, spacing: 8) {
            Text(index.flatMap { model.item(at: $0)?.name } ?? first.name).font(.title3).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if let captured = details.captured {
                Text(Self.time(captured)).foregroundStyle(.secondary)
            } else {
                Label("No capture date in the file", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(Palette.copper)
            }
            if let camera = known.camera { Label(camera, systemImage: "camera") }
            if let lens = known.lens { Text(lens).foregroundStyle(.secondary) }
            if let settings = known.settings { Text(settings).monospacedDigit() }
            if let sized, let width = sized.width, let height = sized.height {
                Text(verbatim: "\(width) × \(height)").foregroundStyle(.secondary)
            }
        }
    }

    /// The camera's own clock, shown as it is.
    static func time(_ text: String) -> String {
        let day = DateMark(period: String(text.prefix(10)), index: 0, captures: 0, videos: 0)
        return "\(day.title()) at \(text.dropFirst(11).prefix(5))"
    }
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(title)
    }
}

struct PairChoice: View {
    let model: LibraryModel
    let pair: PossiblePair

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
            HStack {
                if pair.together != true {
                    Button("Same Photo") { Task { await model.answer(pair, together: true) } }
                }
                if pair.together != false {
                    Button("Keep Separate") { Task { await model.answer(pair, together: false) } }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 8))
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

struct FileRow: View {
    let file: LibraryFile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(Int64(file.size).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
            }
            Label(file.archiveStatus, systemImage: file.archived ? "checkmark.seal" : "exclamationmark.triangle")
                .foregroundStyle(file.archived ? Palette.sage : Palette.copper)
            ForEach(Array(file.places.enumerated()), id: \.offset) { _, place in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(place.storage) · \(place.path)")
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(established(place)).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func established(_ place: FilePlace) -> String {
        guard let at = place.at else { return place.state.explanation }
        let date = Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .shortened)
        return "\(place.state.explanation), \(date)"
    }
}
