import FoliumKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@main
struct FoliumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var models: Models?
    /// The folder of somebody's own, in the installed app and in its checks.
    @State private var own: OwnFolder?

    init() {
        do {
            if let own = OwnShowcase.own ?? Self.installed() {
                _own = State(initialValue: own)
                return
            }
            let trial = FirstLookStart.folder.map { FirstLookStart.open($0) }
            let models = Self.models(try trial ?? Folium.synthetic(catalogPath: nil))
            if trial == nil { models.library.folium.simulateArchive(volume: "field") }
            if Showcase.requested == .connected { models.importer.simulateCardInserted() } else { models.importer.startWork() }
            _models = State(initialValue: models)
        } catch {
            fatalError("The synthetic catalog could not be created: \(error.localizedDescription)")
        }
    }

    /// The one way to photos of somebody's own. Nil if this is no installed app.
    private static func installed() -> OwnFolder? {
        guard InstalledApp.isThis else { return nil }
        if let refusal = InstalledApp.refusal() { return OwnFolder(refusing: refusal) }
        let own = OwnFolder(system: FolderAccess().system)
        FolderAccess.watchDisks(for: own)
        return own
    }

    static func models(_ folium: Folium, own: OwnFolder? = nil, shares system: SharesSystem? = nil, desk: SaveDesk? = nil) -> Models {
        let importer = ImportModel(folium: folium, paceMilliseconds: own == nil ? 4 : 0, shrink: { shrink($0, to: 320) }, poster: poster)
        let library = LibraryModel(folium: folium, shrink: { shrink($0) }, poster: poster, enlarge: { shrink($0, to: 2560) }, open: pixels,
                                   meanings: PretendMeanings.forThisStart)
        // What today suggests must not change what a check finds.
        let albums = AlbumsModel(folium: folium, today: Showcase.requested == nil ? AlbumsModel.thisDay
                                    : { DayOfYear(month: 7, day: 19) }, changes: library.changes)
        let edit = EditModel(folium: folium, helper: .ofThisApp, changes: library.changes) { finished($0) }
        let export = ExportModel(folium: folium, edit: edit, desk: desk)
        let shares = SharesModel(folium: folium, edit: edit, system: system, draw: drawnForGuests)
        (AppDelegate.edit, AppDelegate.export, AppDelegate.shares) = (edit, export, shares)
        return Models(navigator: Navigator(library: library), importer: importer, sources: SourcesModel(folium: folium), albums: albums,
                      lastChange: LastChange(library: library, albums: albums), moves: MovesModel(importer: importer, changes: library.changes),
                      edit: edit, export: export, shares: shares, places: PlacesModel(folium: folium),
                      map: .forThisStart(isFirstLook: Home(folium).isFolder && own == nil), player: MoviePlayer(library: library),
                      tagging: .forThisStart(library, isFirstLook: Home(folium).isFolder && own == nil),
                      faces: .forThisStart(library, isFirstLook: Home(folium).isFolder && own == nil),
                      people: PeopleModel(library: library, cut: cutFace), own: own)
    }

    var body: some Scene {
        Window("Folium", id: "main") {
            // A group would give what follows to each of the two, and Folium would start again with the second.
            ZStack {
                if let models { MainWindow(models: models) } else if let own { StartPage(own: own) }
            }
            .frame(minWidth: 1080, minHeight: 640)
            .preferredColorScheme(.dark)
            .defaultAppStorage(Snapshot.settings)
            .onChange(of: own?.page) { if own?.page == .open, models == nil { showFolder() } }
            .task { await start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: Snapshot.size.width, height: Snapshot.size.height)
        .commands { if let models, !models.home.isFolder { ImportCommands(model: models.importer) } }
        // An app with a single window gets no Close from SwiftUI, and Command-W would do nothing.
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
                if let models, !models.isFirstLook { WaitingExports(model: models.export, navigator: models.navigator) }
            }
        }
    }

    private func start() async {
        if Acceptance.requested != nil || Snapshot.isRequested { Snapshot.fix() }
        if let own {
            await own.start()
            if InstalledApp.isRehearsal, Acceptance.requested != nil, own.page == .welcome {
                // The hand of the runner answers the dialog, and types nothing before it is there.
                Task {
                    while NSApp.mainWindow?.attachedSheet == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    print("FOLIUM-PICKS")
                    fflush(stdout)
                }
                await own.choose()
            }
            // A check of the first page has the photos behind it already.
            while models == nil, OwnShowcase.own == nil { try? await Task.sleep(for: .milliseconds(200)) }
        }
        guard let models = models ?? OwnShowcase.models else { return }
        if OwnShowcase.own != nil {
            await OwnShowcase.play(on: models)
        } else if models.isFirstLook {
            await FirstLookStart.play(on: models)
        } else if own == nil {
            await (Showcase.requested ?? .library).play(on: models)
        }
        if let steps = Acceptance.requested { await Acceptance.play(steps, on: models) }
        if Snapshot.isRequested { await Snapshot.printAndQuit() }
    }

    /// The folder is open, so the window can show it.
    private func showFolder() {
        guard let own, let folium = own.folium else { return }
        // Checks take pictures of the window and print what is in it.
        let isWatched = Acceptance.requested != nil || Snapshot.isRequested || CommandLine.arguments.contains("--accept")
        guard !isWatched || folium.isAllSynthetic() else {
            print("FOLIUM-PROBLEM A check may not look at real photos.")
            exit(1)
        }
        let models = OwnShowcase.models ?? Self.models(folium, own: own, shares: InstalledApp.shares, desk: InstalledApp.desk(own))
        own.onChange = { models.importer.startWork() }
        self.models = models
        models.importer.startWork()
    }
}

/// A Swift package has no bundle, so the app has to ask to be a regular one.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var edit: EditModel?
    @MainActor static var export: ExportModel?
    @MainActor static var shares: SharesModel?

    /// The last change to a photo is stored first, and a file that is being exported is written to its end.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Whoever was shut out may still be able to get in. That is said in the window first.
        if Self.shares?.mayQuit() == false { return .terminateCancel }
        let (edit, export) = (Self.edit, Self.export)
        guard edit?.hasToStore == true || export?.isWriting == true else { return .terminateNow }
        Task {
            if edit?.hasToStore == true { await edit?.storeBeforeQuit() }
            await export?.writeBeforeQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if !InstalledApp.isThis { AppIcon.show() }
        NSApp.activate()
    }

    /// A folder that comes from outside comes with the right to change it (ADR 028). Folium does not look at it, and with
    /// Folium that right ends.
    func application(_ application: NSApplication, open urls: [URL]) {
        if InstalledApp.isThis { application.terminate(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Exports that wait for their original, so that nobody has to open each photo to find them.
struct WaitingExports: View {
    let model: ExportModel
    /// Edit needs the helper for its own photo, so that no other one can be finished.
    let navigator: Navigator

    var body: some View {
        Divider()
        Menu("Exports That Wait") {
            ForEach(model.waiting, id: \.edit.id) { order in
                Button(order.folder.map { "\(order.fileName), to \($0)…" } ?? "\(order.fileName)…") { model.wanted = order.edit }
            }
        }
        .disabled(model.waiting.isEmpty || navigator.module == .edit)
    }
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

/// Opens the app in a given state with `--show NAME`, so a screen can be checked
/// repeatably. `tools/app.py --shots` draws them all.
enum Showcase: String {
    case library, files, list, adaptive, paired, search, gap, empty
    case asking, importing, picker, finished, resume, problem
    case sources, explore, gear, places, edit, shared, sharing
    /// With photos at home, which say what a trip is away from.
    case trips
    /// Six photos in a row that look alike are the newest of the library.
    case series
    /// A RAW file that can really be developed, opened in Edit.
    case editRaw = "edit-raw"
    /// Such a file with a JPEG of the same photo.
    case rawPair = "raw-pair"
    /// A RAW file with a small picture of the camera inside, which is all that macOS shows of it.
    case softRaw = "soft-raw"
    /// The library with a Live Photo, on a drive that is here.
    case moving
    /// The installed app with a folder that exists in memory only, and before one was picked.
    case own, ownStart = "own-start"
    /// A drive full of photos that Folium has listed and not read.
    case unread
    /// A drive with one file of each type that other programs write, and settings beside a photo.
    case types
    /// A drive with copies of photos, photos without a date, and an old folder for duplicates.
    case untidy, undated
    /// The same on a drive that cannot move files safely, and with a move that goes wrong.
    case untidyFormat = "untidy-exfat", untidyDamaged = "untidy-damaged"
    /// The same with a file of an unknown type in the folder for duplicates.
    case untidyUnread = "untidy-unread"
    /// A drive as in the library, and a source where photos were deleted before they were archived.
    case deleted
    /// The same drive, read in full. Then another program puts a photo on it.
    case added
    /// A drive that has lost most of what Folium knows.
    case lostMany = "lost-many"
    case quickLook = "quick-look"
    case smartAlbum = "smart-album"
    case ruleEditor = "rule-editor"
    case sourcesFilled = "sources-filled"
    case wrongDrive = "wrong-drive"
    case needsCard = "needs-card"
    /// Two cards that both wait for an answer.
    case twoCards = "two-cards"
    /// A card that was imported completely, and is here again.
    case again = "card-again"
    /// A card that takes seconds to import, so that Stop comes in time on any Mac.
    case slowCard = "slow-card"
    /// A card that was read while the archive drive was away.
    case trip
    /// The photos of a card, to choose from.
    case choosing
    /// A card that was there before Folium was.
    case connected

    static var requested: Showcase? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--show"), flag + 1 < arguments.count else { return nil }
        return Showcase(rawValue: arguments[flag + 1])
    }

    /// What the window asks from the start.
    var asks: Asking? {
        switch self {
        case .sources, .unread, .added, .lostMany: .archive(coverage: false)
        case .sourcesFilled: .archive(coverage: true)
        case .untidy, .untidyFormat, .untidyDamaged, .untidyUnread: .identical
        case .undated: .undated
        default: nil
        }
    }

    @MainActor
    func play(on models: Models) async {
        models.library.folium.simulateExportFolder(path: ExportFolder.simulated, fault: nil)
        switch self {
        case .sources, .sourcesFilled:
            // The window starts with the dialog.
            await models.sources.simulateSources()
            if self == .sourcesFilled { await models.sources.simulateGapsFilled() }
            await models.library.reload()
        case .trip:
            models.navigator.open(.importing)
            await playTrip(models)
        case .choosing:
            models.navigator.open(.importing)
            // So slow that the days fill while they are looked at.
            models.importer.folium.simulateSlowCard(milliseconds: 60)
            models.importer.simulateMixedCardInserted()
            await models.importer.settle()
            models.importer.chooseItems()
        case .asking, .importing, .picker, .finished, .resume, .problem, .wrongDrive, .needsCard, .twoCards, .again,
             .slowCard:
            models.navigator.open(.importing)
            await play(models.importer)
        default: await play(in: models)
        }
    }

    /// Looks at the drive and reads it, as the app does when the drive is connected.
    @MainActor
    private func readDrive(_ models: Models) async {
        models.importer.startWork()
        await models.importer.settleDrive()
        await models.library.reload()
    }

    /// What a check looks at large. All previews would take seconds at each start.
    @MainActor
    private func prepareLargePictures(_ models: Models) async {
        await models.albums.explore()
        // Guests get more than that, and their pictures are made while the drive is away.
        await models.library.look(at: 0..<(self == .sharing ? 14 : 8))
        for photo in Set(models.albums.firstCovers.values).union(models.library.visibleCaptures) {
            _ = await models.library.largePicture(photo)
        }
    }

    @MainActor
    private func playTrip(_ models: Models) async {
        let (importer, library) = (models.importer, models.library)
        importer.simulateArchive(nil)
        importer.simulateTripCardInserted()
        await importer.settle()
        importer.importNew()
        await importer.settle()
        await library.reload()
        repeat {
            await library.makeThumbnails()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMakingThumbnails
        await library.makePreviews()
        importer.refresh()
    }

    /// A drive that already holds a library is scanned, and then disconnected.
    @MainActor
    private func play(in models: Models) async {
        let library = models.library
        guard self != .empty else { return }
        library.folium.simulateSampleLibrary()
        if self == .types { library.folium.simulateOtherTypes() }
        if self == .unread {
            // So slow that the reading can be seen.
            library.folium.simulateSlowDriveReads(milliseconds: 60)
            models.importer.startWork()
            await models.importer.settle()
            return await library.reload()
        }
        if [.untidy, .undated, .untidyFormat, .untidyDamaged, .untidyUnread].contains(self) {
            library.folium.simulateUntidyDrive()
            if self == .untidyFormat { library.folium.simulateDriveWithoutMoves() }
            if self == .untidyDamaged { library.folium.simulateDamagingMove() }
            if self == .untidyUnread { library.folium.simulateFileOnArchive(path: "Duplicates/From before/Old notes.pdf", bytes: Data("notes".utf8)) }
        }
        if self == .editRaw { library.folium.simulateRawPhoto() }
        if self == .rawPair { library.folium.simulateRawPair() }
        if self == .softRaw { library.folium.simulateSoftRaw() }
        if self == .moving { library.folium.simulateLivePhoto() }
        if self == .trips { library.folium.simulateHomePhotos() }
        if self == .series { library.folium.simulateSeries() }
        await readDrive(models)
        if self == .softRaw { try? library.folium.simulateOnlyInside() }
        repeat {
            await library.makeThumbnails()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMakingThumbnails
        repeat {
            await library.measureColours()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMeasuring
        // So that nothing comes in the middle of a check.
        library.tellOfColours()
        if self == .deleted {
            try? library.folium.simulateDeletedAtSource()
            return await library.reload()
        }
        if self == .added {
            let photo = library.item(at: 0).flatMap { try? library.folium.thumbnail(capture: $0.capture) }
            library.folium.simulateFileOnArchive(path: "From another program/new.JPG", bytes: photo ?? Data())
            return
        }
        if [.untidy, .undated, .untidyFormat, .untidyDamaged, .untidyUnread].contains(self) { return await models.moves.refresh() }
        await prepareLargePictures(models)
        if self == .gap {
            library.folium.simulateFileVanished(path: "2026/2026-12-20/DSCF6069.RAF")
            await readDrive(models)
        }
        if self == .lostMany {
            await library.look(at: 0..<30)
            for photo in (0..<30).compactMap({ library.item(at: $0)?.capture }) {
                let files = (try? library.folium.libraryDetails(capture: photo).files) ?? []
                for place in files.flatMap(\.places) where place.onArchive {
                    library.folium.simulateFileVanished(path: place.path)
                }
            }
            models.importer.startWork()
            await models.importer.settle()
            return await library.reload()
        }
        if self == .paired { await library.confirmPairs() }
        // Developing needs the files themselves.
        if ![.edit, .editRaw, .moving, .rawPair, .softRaw].contains(self) { library.folium.simulateArchive(volume: nil) }
        await library.reload()
        switch self {
        case .gap: await library.show(.notArchived)
        case .search: await library.find("harbour")
        case .types: await library.find("Sample")
        case .explore: models.navigator.open(.explore)
        case .gear: models.navigator.open(ExplorePage.gear)
        case .places: models.navigator.open(ExplorePage.places)
        case .trips: models.navigator.open(ExplorePage.trips)
        case .shared: models.navigator.open(Module.shared)
        case .sharing: await shareAlbums(models)
        case .list: models.navigator.layout = .list
        case .adaptive: models.navigator.layout = .adaptive
        case .smartAlbum: await makeAlbums(models)
        case .ruleEditor: models.albums.startEditing(rule: Self.dusk, name: "")
        default: break
        }
        await library.look(at: 0..<min(library.total, 100))
        // It has no date, so it comes last.
        let raw = (0..<library.total).last { library.item(at: $0)?.name == "DSCF6072.DNG" }
        // An album opens with its first photo selected. Another one here would depend on which comes first.
        library.select(self == .smartAlbum ? 0 : self == .edit ? 1 : self == .editRaw ? raw : (0..<library.total).first { library.item(at: $0)?.hasRaw == true })
        if self == .rawPair { library.select((0..<library.total).first { library.item(at: $0)?.name == "DSCF6080.DNG" }) }
        if self == .softRaw {
            library.select((0..<library.total).first { library.item(at: $0)?.name == "DSCF6074.DNG" })
            // So slow that the developing can be seen. Until here it would only slow the start.
            library.folium.simulateSlowDriveReads(milliseconds: 700)
        }
        if self == .edit || self == .editRaw { models.navigator.open(Module.edit) }
        if self == .files { models.navigator.tab = .files }
        if self == .quickLook { models.navigator.toggleQuickLook() }
    }

    /// A rule with a group inside a group.
    private static let dusk = SmartRule.allOf(rules: [
        .condition(criterion: .kind(kind: .image)),
        .anyOf(rules: [
            .condition(criterion: .timeOfDay(from: 21, to: 5)),
            .condition(criterion: .exposure(range: ValueRange(low: 1, high: nil))),
        ]),
        .noneOf(rules: [.condition(criterion: .name(text: "Scans"))]),
    ])

    /// One album, and a Smart Album with an exception.
    @MainActor
    private func makeAlbums(_ models: Models) async {
        let (albums, library) = (models.albums, models.library)
        await library.look(at: 0..<min(library.total, 100))
        let some = (0..<3).compactMap { library.item(at: $0)?.capture }
        await albums.createAlbum("For the wall", with: some)
        albums.startEditing(rule: .allOf(rules: [
            .condition(criterion: .kind(kind: .raw)),
            .condition(criterion: .iso(range: ValueRange(low: 1600, high: nil))),
        ]), name: "RAW at ISO 1600")
        guard let id = await albums.saveDraft(), let album = albums.album(id) else { return }
        await albums.choose(.include, for: Array(some.prefix(1)), in: album)
        await models.navigator.show(.album(id))
    }

    /// Two shared albums as in the mockup, the second one made from an album of the library.
    @MainActor
    private func shareAlbums(_ models: Models) async {
        let (shares, library) = (models.shares, models.library)
        await library.look(at: 0..<min(library.total, 100))
        let photos = (0..<library.total).compactMap { library.item(at: $0) }.filter { !$0.isVideo && $0.hasImage }.map(\.capture)
        func share(_ some: [Int64], _ title: String) async {
            library.select(capture: some[0])
            for photo in some.dropFirst() {
                if let index = (0..<library.total).first(where: { library.item(at: $0)?.capture == photo }) { library.toggle(index) }
            }
            guard await shares.begin(from: library, named: title) else { return }
            let making = Task { await shares.makePictures() }
            for _ in 0..<600 where shares.draft?.obstacle != nil { try? await Task.sleep(for: .milliseconds(50)) }
            making.cancel()
            await shares.publish()
        }
        await share(Array(photos[8..<10]), "A walk in the woods")
        await models.albums.createAlbum("Golden hour", with: Array(photos[0..<6]))
        await models.albums.refresh()
        if let album = models.albums.albums.first(where: { $0.name == "Golden hour" }) {
            await library.show(.album(album.id))
            await share([photos[0]], "Evenings on the coast")
            await library.show(.section(.all))
        }
        models.navigator.open(Module.shared)
    }

    @MainActor
    private func play(_ model: ImportModel) async {
        let known = (1...6).flatMap { ["DSCF000\($0).RAF", "DSCF000\($0).JPG"] }
        try? model.folium.simulateAlreadyArchived(names: known)
        if self == .wrongDrive { model.simulateArchive("other") }
        if self == .problem { model.folium.simulateCorruptReadBack(corrupt: true) }
        if self == .slowCard { model.folium.simulateSlowDrive(milliseconds: 20) }
        model.simulateCardInserted()
        await model.settle()
        switch self {
        case .importing, .wrongDrive: model.importNew()
        case .finished:
            model.importNew()
            await model.settle()
        case .picker: model.chooseItems()
        case .problem:
            model.chooseItems()
            model.picker?.selection = ["DSCF0007.RAF", "DSCF0007.JPG"]
            model.importSelected()
            await model.settle()
            // The drive answers well again, so that trying again can work.
            model.folium.simulateCorruptReadBack(corrupt: false)
        case .needsCard, .resume:
            model.importNew()
            while (model.lastImport?.verified ?? 0) < 200 {
                try? await Task.sleep(for: .milliseconds(20))
                model.refresh()
            }
            model.simulateCardRemoved(betweenFiles: true)
            if self == .resume { model.simulateCardInserted() }
        case .twoCards: model.simulateOtherCardInserted()
        case .again:
            model.importNew()
            await model.settle()
            model.simulateCardRemoved()
            model.simulateCardInserted()
        // The other screens are played above.
        default: break
        }
    }
}

/// Draws the window for a check without a screen. The tools keep the picture,
/// because nothing in this package writes files.
@MainActor
enum Snapshot {
    /// The size of the mockups.
    static let size = CGSize(width: 1400, height: 860)
    static let isRequested = CommandLine.arguments.contains("--snapshot")

    /// A check starts with fresh settings, and leaves those of the user alone.
    static let settings: UserDefaults = {
        let name = "folium.checks"
        guard isRequested || Acceptance.requested != nil, let own = UserDefaults(suiteName: name) else { return .standard }
        own.removePersistentDomain(forName: name)
        return own
    }()

    /// Gives the window its size, whatever it had before.
    static func fix() {
        for window in NSApp.windows where window.isVisible {
            // AppKit makes a window fit its screen, and the screens of build machines are small.
            let keep: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, frame, _ in frame }
            let fit = #selector(NSWindow.constrainFrameRect(_:to:))
            if let kind = object_getClass(window), let method = class_getInstanceMethod(kind, fit) {
                class_replaceMethod(kind, fit, imp_implementationWithBlock(keep), method_getTypeEncoding(method))
            }
            window.setFrame(CGRect(origin: window.frame.origin, size: size), display: true)
        }
    }

    static func draw(_ window: NSWindow) {
        // The frame around the content holds the window's buttons.
        guard let view = window.contentView?.superview ?? window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        // The display has colours of its own. Those of the design are sRGB.
        let plain = image.converting(to: .sRGB, renderingIntent: .default) ?? image
        if let png = plain.representation(using: .png, properties: [:]) {
            print("FOLIUM-SNAPSHOT " + png.base64EncodedString())
        }
    }

    static func printAndQuit() async {
        try? await Task.sleep(for: .seconds(2))
        for window in NSApp.windows where window.isVisible { draw(window) }
        // An open sheet makes AppKit ignore a request to terminate.
        exit(0)
    }
}

/// Makes a small JPEG with the system's decoders. Runs away from the main thread.
@Sendable func shrink(_ image: Data, to pixels: Int = 480) -> Data? {
    let own = drawn(image, to: pixels)
    if let own, own.longest >= pixels { return jpeg(own) }
    // Of some RAW files macOS shows only the stamp at their beginning, and of others nothing.
    guard let inside = drawnInside(image, to: pixels), inside.longest > own?.longest ?? 0 else { return own.flatMap { jpeg($0) } }
    return jpeg(inside)
}

/// An image the right way up, and no longer than so many pixels.
private func drawn(_ image: Data, to pixels: Int) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
    ]
    return CGImageSourceCreateWithData(image as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
}

/// The same of the picture that the camera has put inside a RAW file. In its own size it is at most 65535 pixels long.
func drawnInside(_ raw: Data, to pixels: Int = 65535) -> CGImage? {
    pictureInside(content: raw).flatMap { drawn($0, to: pixels) }
}

/// The two pictures that guests get of a photo: upright, in sRGB, and no larger than the photo is.
@Sendable func drawnForGuests(_ image: Data, isInside: Bool) -> GuestDrawing? {
    let own = drawn(image, to: 2048)
    let inside = own.map { $0.longest < 2048 } ?? true ? drawnInside(image, to: 2048) : nil
    guard let best = [own, inside].compactMap({ $0 }).max(by: { $0.longest < $1.longest }),
          let large = inPlainColours(best, to: 2048).flatMap({ jpeg($0, quality: 0.85) }),
          let small = inPlainColours(best, to: 1024).flatMap({ jpeg($0, quality: 0.85) }) else { return nil }
    return GuestDrawing(small: small, large: large)
}

/// Not every guest has a screen with the colours of Apple's, so the picture is drawn once more in sRGB.
private func inPlainColours(_ picture: CGImage, to pixels: Int) -> CGImage? {
    let scale = min(1, Double(pixels) / Double(picture.longest))
    let (width, height) = (max(1, Int((Double(picture.width) * scale).rounded())), max(1, Int((Double(picture.height) * scale).rounded())))
    guard let plain = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: plain,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    let all = CGRect(x: 0, y: 0, width: width, height: height)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(all)
    context.interpolationQuality = .high
    context.draw(picture, in: all)
    return context.makeImage()
}

/// The pixels of a small picture, for measuring them. Fewer would say the same.
@Sendable func pixels(_ image: Data) -> OpenedPixels? {
    guard let plain = drawn(image, to: 96).flatMap({ inPlainColours($0, to: 96) }), let data = plain.dataProvider?.data as Data? else { return nil }
    // A row can end with bytes that belong to no pixel.
    let pixels = (0..<plain.height).reduce(into: Data()) { all, row in
        let start = data.startIndex + row * plain.bytesPerRow
        all.append(data[start..<start + plain.width * 4])
    }
    return OpenedPixels(pixels: pixels, width: plain.width)
}

extension CGImage {
    var longest: Int { max(width, height) }
}

/// The picture of a version as it is kept for good.
@Sendable func finished(_ picture: Developed) -> Data? { picture.image.flatMap { jpeg($0, quality: 0.92) } }

extension Darkroom.Helper {
    /// The one in the bundle of the installed app, or the one that `tools/develop.py` has built. Nil if there is none.
    @MainActor static var ofThisApp: Self? {
        if InstalledApp.isThis { return .inBundle }
        let develop = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../develop").standardizedFileURL
        let built = develop.appending(path: "target/debug/folium-develop")
        guard FileManager.default.isExecutableFile(atPath: built.path) else { return nil }
        return Self(program: built, sandbox: develop.appending(path: "src/helper.sb"))
    }
}

func jpeg(_ small: CGImage, quality: Double = 0.75, orientation: UInt8 = 1) -> Data? {
    let data = NSMutableData()
    let type = UTType.jpeg.identifier as CFString
    guard let output = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
    let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyOrientation: orientation]
    CGImageDestinationAddImage(output, small, properties as CFDictionary)
    return CGImageDestinationFinalize(output) ? data as Data : nil
}
