import FoliumKit
import SwiftUI

@main
struct FoliumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: ImportModel
    @State private var library: LibraryModel
    @State private var sources: SourcesModel
    @State private var albums: AlbumsModel
    @State private var place: Place

    init() {
        do {
            // The engine has no other constructor. This build cannot open real media.
            let model = ImportModel(folium: try Folium.synthetic(catalogPath: nil), paceMilliseconds: 4)
            model.folium.simulateArchive(volume: "field")
            _model = State(initialValue: model)
            _library = State(initialValue: LibraryModel(folium: model.folium, shrink: shrink))
            _sources = State(initialValue: SourcesModel(folium: model.folium))
            _albums = State(initialValue: AlbumsModel(folium: model.folium))
            _place = State(initialValue: Showcase.requested?.place ?? .library(.all))
        } catch {
            fatalError("The synthetic catalog could not be created: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        Window("Folium", id: "main") {
            MainWindow(library: library, importer: model, sources: sources, albums: albums, place: $place)
                .frame(minWidth: 940, minHeight: 560)
                .preferredColorScheme(.dark)
                .task {
                    await (Showcase.requested ?? .library).play(on: model, library, sources, albums) { place = $0 }
                    if CommandLine.arguments.contains("--snapshot") { await Snapshot.printAndQuit() }
                }
        }
        .defaultSize(width: 1240, height: 780)
        .commands { ImportCommands(model: model) }
    }
}

/// A Swift package has no bundle, so the app has to ask to be a regular one.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// The same commands as the buttons, for the menu bar and the keyboard.
struct ImportCommands: Commands {
    let model: ImportModel

    var body: some Commands {
        CommandMenu("Import") {
            Button("Import New") { model.importNew() }
                .keyboardShortcut("i")
                .disabled(!model.canDecide)
            Button("Choose Items…") { model.chooseItems() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!model.canDecide)
            Button("Resume Import") { model.resumeImport() }
                .keyboardShortcut("r")
                .disabled(!model.canDecide || (model.card?.resumable ?? 0) == 0)
            Divider()
            Button("Stop Import") { model.leaveAlone() }
                .keyboardShortcut(".")
                .disabled(model.card?.standing != .approved)
        }
    }
}

/// Opens the app in a given state, so a screen can be checked repeatably.
/// Use `--show library`, `inspector`, `paired`, `search`, `gap`, `empty`,
/// `sources`, `sources-filled`, `explore`, `smart-album` or `rule-editor`, or for
/// importing `asking`, `importing`, `picker`, `wrong-drive`, `needs-card`,
/// `resume`, `problem` or `finished`.
enum Showcase: String {
    case library, inspector, paired, search, gap, empty
    case asking, importing, picker, finished, resume, problem
    case sources, explore
    case smartAlbum = "smart-album"
    case ruleEditor = "rule-editor"
    case sourcesFilled = "sources-filled"
    case wrongDrive = "wrong-drive"
    case needsCard = "needs-card"

    static var requested: Showcase? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--show"), flag + 1 < arguments.count else { return nil }
        return Showcase(rawValue: arguments[flag + 1])
    }

    /// Where the window starts.
    var place: Place {
        switch self {
        case .library, .inspector, .paired, .search, .empty, .explore, .smartAlbum, .ruleEditor: .library(.all)
        case .gap: .library(.notArchived)
        case .sources, .sourcesFilled: .sources
        default: .importing
        }
    }

    @MainActor
    func play(on model: ImportModel, _ library: LibraryModel, _ sources: SourcesModel, _ albums: AlbumsModel,
              open: (Place) -> Void) async {
        if place == .sources {
            await sources.simulateSources()
            if self == .sourcesFilled { await sources.simulateGapsFilled() }
        } else if case .library = place {
            await play(in: library)
            switch self {
            case .explore: open(.explore)
            case .smartAlbum: await makeAlbums(albums, library, open)
            case .ruleEditor: albums.startEditing(Self.dusk)
            default: break
            }
        } else {
            await play(on: model)
        }
    }

    /// A drive that already holds a library is scanned, and then disconnected.
    @MainActor
    private func play(in library: LibraryModel) async {
        guard self != .empty else { return }
        library.folium.simulateSampleLibrary()
        await library.scanArchive()
        repeat {
            await library.makeThumbnails()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMakingThumbnails
        if self == .gap {
            library.folium.simulateFileVanished(path: "2026/2026-12-20/DSCF6069.RAF")
            await library.scanArchive()
        }
        if self == .paired { await library.confirmPairs() }
        library.folium.simulateArchive(volume: nil)
        if self == .search {
            library.searchText = "harbour"
            await library.find(library.searchText)
        }
        await library.reload()
        if [.library, .explore, .smartAlbum, .ruleEditor].contains(self) { return }
        await library.look(at: 0..<min(library.total, 100))
        library.select((0..<library.total).first { library.item(at: $0)?.hasRaw == true })
    }

    /// A rule with a group inside a group.
    private static let dusk = DiscoveryInfo(
        key: "showcase", theme: .longExposures,
        rule: .allOf(rules: [
            .condition(criterion: .kind(kind: .image)),
            .anyOf(rules: [
                .condition(criterion: .timeOfDay(from: 21, to: 5)),
                .condition(criterion: .exposure(range: ValueRange(low: 1, high: nil))),
            ]),
            .noneOf(rules: [.condition(criterion: .name(text: "Scans"))]),
        ]), photos: 0)

    /// One album, and a Smart Album with an exception.
    @MainActor
    private func makeAlbums(_ albums: AlbumsModel, _ library: LibraryModel, _ open: (Place) -> Void) async {
        await library.look(at: 0..<min(library.total, 100))
        let some = (0..<3).compactMap { library.item(at: $0)?.capture }
        await albums.createAlbum("For the wall", with: some)
        albums.startEditing(Self.dusk)
        albums.editing?.name = "RAW at ISO 1600"
        albums.editing?.draft = RuleDraft(editing: .allOf(rules: [
            .condition(criterion: .kind(kind: .raw)),
            .condition(criterion: .iso(range: ValueRange(low: 1600, high: nil))),
        ]))
        guard let id = await albums.saveDraft(), let album = albums.album(id) else { return }
        await albums.choose(.include, for: Array(some.prefix(1)), in: album)
        open(.album(id))
        await library.show(.album(id))
        library.select(1)
    }

    @MainActor
    private func play(on model: ImportModel) async {
        let known = (1...6).flatMap { ["DSCF000\($0).RAF", "DSCF000\($0).JPG"] }
        try? model.folium.simulateAlreadyArchived(names: known)
        if self == .wrongDrive { model.simulateArchive("other") }
        if self == .problem { model.folium.simulateCorruptReadBack(corrupt: true) }
        model.simulateCardInserted()
        await model.settle()
        switch self {
        // The library's own screens are played above.
        case .library, .inspector, .paired, .search, .gap, .empty, .sources, .sourcesFilled, .explore, .smartAlbum,
             .ruleEditor, .asking: break
        case .importing, .wrongDrive: model.importNew()
        case .finished:
            model.importNew()
            await model.settle()
        case .picker: model.chooseItems()
        case .problem:
            model.chooseItems()
            model.selection = ["DSCF0007.RAF", "DSCF0007.JPG"]
            model.importSelected()
        case .needsCard, .resume:
            model.importNew()
            while (model.lastImport?.verified ?? 0) < 200 {
                try? await Task.sleep(for: .milliseconds(20))
                model.refresh()
            }
            model.simulateCardRemoved()
            if self == .resume { model.simulateCardInserted() }
        }
    }
}

/// Draws the window for a check without a screen. `tools/app.py --shots` keeps
/// the picture, because nothing in this package writes files.
enum Snapshot {
    @MainActor
    static func printAndQuit() async {
        try? await Task.sleep(for: .seconds(2))
        for window in NSApp.windows where window.isVisible {
            guard let view = window.contentView,
                  let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: image)
            if let png = image.representation(using: .png, properties: [:]) {
                print("FOLIUM-SNAPSHOT " + png.base64EncodedString())
            }
        }
        // An open sheet makes AppKit ignore a request to terminate.
        exit(0)
    }
}
