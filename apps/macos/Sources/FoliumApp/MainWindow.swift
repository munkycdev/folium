import FoliumKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// What the window shows.
enum Place: Hashable {
    case library(LibrarySection)
    case explore
    /// An album. `undecided` shows the photos its rule cannot judge.
    case album(Int64, undecided: Bool = false)
    /// What a suggestion finds, and its name.
    case found(SmartRule, String)
    case importing
    case sources

    /// What the grid shows, if this place has a grid.
    var scope: LibraryScope? {
        switch self {
        case .library(let section): .section(section)
        case .album(let id, let undecided): .album(id, undecided: undecided)
        case .found(let rule, _): .rule(rule)
        case .explore, .importing, .sources: nil
        }
    }
}

struct MainWindow: View {
    @Bindable var library: LibraryModel
    let importer: ImportModel
    let sources: SourcesModel
    let albums: AlbumsModel
    @Binding var place: Place
    @State private var showsInspector = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 216)
                .background(Palette.sidebar)
            VStack(spacing: 0) {
                switch place {
                case .library, .album, .found:
                    header
                    HStack(spacing: 0) {
                        LibraryScreen(model: library)
                        if showsInspector { Inspector(model: library, albums: albums) }
                    }
                case .explore:
                    ExploreScreen(model: albums) { place = $0 }
                case .importing:
                    ImportScreen(model: importer).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .sources:
                    SourcesScreen(model: sources)
                }
            }
        }
        .background(Palette.canvas)
        .foregroundStyle(Palette.ivory)
        .tint(Palette.copper)
        .task(id: place) {
            if let scope = place.scope { await library.show(scope) }
        }
        .task(id: library.searchText) {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { await library.find(library.searchText) }
        }
        .task { await library.follow() }
        .task {
            while !Task.isCancelled {
                sources.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            while !Task.isCancelled {
                await albums.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .sheet(isPresented: Binding { albums.editing != nil } set: { if !$0 { albums.editing = nil } }) {
            if let editing = albums.editing {
                RuleEditor(model: albums, last: editing) { place = .album($0) }
            }
        }
        .onChange(of: importer.card?.standing) { _, standing in
            // A new card has a question for the photographer.
            if standing == .asking { place = .importing }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(title).font(.title3).fontWeight(.semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
            Text(counted(library.total, "item")).foregroundStyle(.secondary).monospacedDigit()
            aside
            Spacer()
            TextField("Search file names", text: $library.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
            Button("Inspector", systemImage: "sidebar.right") { showsInspector.toggle() }
                .labelStyle(.iconOnly)
                .help(showsInspector ? "Hide the inspector" : "Show the inspector")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var title: String {
        switch place {
        case .library(let section): section.title
        case .album(let id, _): albums.album(id)?.name ?? "Album"
        case .found(_, let name): name
        case .explore, .importing, .sources: ""
        }
    }

    /// The way to related photos, or back.
    @ViewBuilder private var aside: some View {
        switch place {
        case .album(let id, undecided: false):
            if let undecided = albums.counts[id]?.undecided, undecided > 0 {
                Button("\(undecided.formatted()) cannot be decided") { place = .album(id, undecided: true) }
                    .buttonStyle(.link)
                    .help("The files of these photos do not say enough for the rule.")
            }
        case .album(let id, undecided: true):
            Text("cannot be decided").foregroundStyle(.secondary)
            Button("Show Album") { place = .album(id) }.buttonStyle(.link)
        case .found:
            Button("Back to Explore") { place = .explore }.buttonStyle(.link)
        default: EmptyView()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(showsIndicators: false) { places }
            AlbumNotice(model: albums)
            SyntheticMacPanel(library: library, importer: importer, sources: sources)
            Divider()
            ArchiveStatus(model: library).padding(10)
        }
        .padding(10)
    }

    private var places: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Library").padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(LibrarySection.allCases) { section in
                SidebarRow(title: section.title, symbol: section.symbol, isSelected: place == .library(section)) {
                    place = .library(section)
                }
            }
            SidebarRow(title: "Explore", symbol: "sparkles", isSelected: place == .explore) {
                place = .explore
            }
            SidebarRow(title: "Import", symbol: "square.and.arrow.down", isSelected: place == .importing) {
                place = .importing
            }
            .padding(.top, 10)
            SidebarRow(title: "Sources", symbol: "tray.2", isSelected: place == .sources) {
                place = .sources
            }
            AlbumList(model: albums, place: $place).padding(.top, 14)
        }
    }
}

extension LibrarySection {
    var symbol: String {
        switch self {
        case .all: "photo.on.rectangle"
        case .raw: "camera.aperture"
        case .videos: "video"
        case .notArchived: "externaldrive.badge.questionmark"
        }
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    var count: UInt32?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Symbols differ in width, and the titles should still line up.
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
                Text(title).lineLimit(1)
                if let count {
                    Spacer(minLength: 4)
                    Text(count.formatted()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? .white.opacity(0.1) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Coverage of known files, kept apart from what the scans have not established.
struct ArchiveStatus: View {
    let model: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Archive").fontWeight(.semibold)
                Spacer()
                Text(model.archive?.connected == true ? "Connected" : "Offline")
                    .foregroundStyle(model.archive?.connected == true ? Palette.sage : Palette.copper)
            }
            if let archive = model.archive {
                Text(archive.coverage).foregroundStyle(.secondary)
                ForEach(archive.gaps, id: \.self) { Text($0).foregroundStyle(.secondary) }
            }
            if model.isScanning {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Scanning")
                }
            } else if model.archive?.connected == true {
                Button("Scan Archive") { Task { await model.scanArchive() } }
                    .help("Reads what the drive holds. Nothing on it is changed.")
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Stands in for the real devices. A shipping build has nothing like it.
struct SyntheticMacPanel: View {
    let library: LibraryModel
    let importer: ImportModel
    let sources: SourcesModel

    var body: some View {
        DisclosureGroup("Synthetic Mac") {
            VStack(alignment: .leading, spacing: 6) {
                Text("No real card, drive or photo is used.").foregroundStyle(.secondary)
                Button("Insert Card") { importer.simulateCardInserted() }.disabled(importer.card != nil)
                Button("Remove Card") { importer.simulateCardRemoved() }.disabled(importer.card == nil)
                Button("Connect Archive") { connect("field") }
                Button("Connect Another Drive") { connect("other") }
                Button("Disconnect Drive") { connect(nil) }
                Button("Connect Sources") { Task { await sources.simulateSources() } }
                    .disabled(!sources.sources.isEmpty)
                Button("Deliver Missing Files") { Task { await sources.simulateGapsFilled() } }
                    .disabled(sources.sources.isEmpty)
            }
            .buttonStyle(.link)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
        .font(.caption)
        .padding(10)
    }

    private func connect(_ volume: String?) {
        importer.simulateArchive(volume)
        Task { await library.reload() }
    }
}

/// Makes a small JPEG with the system's decoders. Runs away from the main thread.
@Sendable func shrink(_ image: Data) -> Data? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 480,
    ]
    guard let source = CGImageSourceCreateWithData(image as CFData, nil),
          let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let data = NSMutableData()
    let type = UTType.jpeg.identifier as CFString
    guard let output = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
    CGImageDestinationAddImage(output, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
    return CGImageDestinationFinalize(output) ? data as Data : nil
}
