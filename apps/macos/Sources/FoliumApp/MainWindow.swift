import FoliumKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// What the window shows.
enum Place: Hashable {
    case library(LibrarySection)
    case importing
    case sources
}

struct MainWindow: View {
    @Bindable var library: LibraryModel
    let importer: ImportModel
    let sources: SourcesModel
    @Binding var place: Place
    @State private var showsInspector = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 216)
                .background(Palette.sidebar)
            VStack(spacing: 0) {
                switch place {
                case .library:
                    header
                    HStack(spacing: 0) {
                        LibraryScreen(model: library)
                        if showsInspector { Inspector(model: library) }
                    }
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
            if case .library(let section) = place { await library.show(section) }
        }
        .task(id: library.searchText) {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { await library.find(library.searchText) }
        }
        .task {
            while !Task.isCancelled {
                await library.refresh()
                sources.refresh()
                await library.makeThumbnails()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: importer.card?.standing) { _, standing in
            // A new card has a question for the photographer.
            if standing == .asking { place = .importing }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if case .library(let section) = place {
                Text(section.title).font(.title3).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            }
            Text(counted(library.total, "item")).foregroundStyle(.secondary).monospacedDigit()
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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Library").padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(LibrarySection.allCases) { section in
                SidebarRow(title: section.title, symbol: section.symbol, isSelected: place == .library(section)) {
                    place = .library(section)
                }
            }
            SidebarRow(title: "Import", symbol: "square.and.arrow.down", isSelected: place == .importing) {
                place = .importing
            }
            .padding(.top, 10)
            SidebarRow(title: "Sources", symbol: "tray.2", isSelected: place == .sources) {
                place = .sources
            }
            Spacer()
            SyntheticMacPanel(library: library, importer: importer, sources: sources)
            Divider()
            ArchiveStatus(model: library).padding(10)
        }
        .padding(10)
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
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Symbols differ in width, and the titles should still line up.
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
                Text(title)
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
