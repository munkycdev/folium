import FoliumKit
import SwiftUI

/// Everything the window works with.
struct Models {
    let navigator: Navigator
    let importer: ImportModel
    let sources: SourcesModel
    let albums: AlbumsModel
    let lastChange: LastChange
    let moves: MovesModel
    let edit: EditModel
    let export: ExportModel
    let shares: SharesModel
    let places: PlacesModel
    let map: OnlineMap
    let player: MoviePlayer
    let tagging: TaggingModel
    let faces: FacesModel
    let people: PeopleModel
    /// The folder of somebody's own that Folium shows, in the installed app.
    var own: OwnFolder?
    @MainActor var home: Home { Home(library.folium) }
    @MainActor var isFirstLook: Bool { home.isFolder && own == nil }
    /// What Folium does with the folder now.
    @MainActor var work: OwnFolder.Work { importer.isWorking ? .listing : importer.isReadingDrive ? .reading : .nothing }
    @MainActor var library: LibraryModel { navigator.library }

    /// Under a check they are only made when it asks for them, and the state of the Mac says nothing.
    @MainActor static var makesSmallOriginals = false

    /// Makes smaller copies of the photos that matter most, so that they can be edited without the drive (ADR 038). It waits
    /// until nothing else has made a picture for a while.
    @MainActor func makeSmallOriginals() async {
        guard !isFirstLook else { return }
        let isChecked = Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested
        var (pictures, since) = (-1, ContinuousClock.now)
        await edit.keepMakingSmallOriginals {
            if isChecked { return Self.makesSmallOriginals }
            if library.picturesMade != pictures { (pictures, since) = (library.picturesMade, .now) }
            return .now - since > .seconds(5) && !library.isScanning && !importer.isWorking && !importer.isReadingDrive && MacState.now.hasTime
        }
    }

    /// What the header calls the present place.
    @MainActor var title: String { navigator.title { albums.album($0)?.name } }

    /// What the place is called that the photos are from.
    @MainActor var placeName: String {
        if case .album(let id, _) = library.scope { return albums.album(id)?.name ?? "Album" }
        return library.scope.title ?? ""
    }

    /// A pinned view is called after its place and what narrows it.
    @MainActor var pinName: String {
        let narrowed = (library.search.isEmpty ? [] : ["“\(library.search)”"]) + library.view.filters.chips.map(\.name)
        let place = library.scope == .section(.all) && !narrowed.isEmpty ? [] : [library.scope.title ?? title]
        return (place + narrowed).joined(separator: " · ")
    }

    /// The latest of what was said.
    @MainActor var notice: Notice? {
        [albums.notice, library.notice, edit.notice, export.notice, shares.notice].compactMap { $0 }.max { $0.at < $1.at }
    }

    /// Opens the selected photo for editing. Of a video there is only a still to see.
    @MainActor func startEdit() {
        guard library.details?.isVideo == true else { return navigator.open(.edit) }
        if navigator.showsPhotos && navigator.overlay == nil {
            navigator.toggleQuickLook()
        } else {
            library.say("A video cannot be edited.")
        }
    }

    /// Shows the RAW file of the selected photo beside its other picture, or closes that.
    @MainActor func toggleBeside() {
        guard navigator.overlay != .files else { return navigator.close() }
        guard library.selected.count == 1, let photo = library.selection else {
            return library.say("Select one photo to see its RAW file and its JPEG side by side.")
        }
        let overlay = navigator.overlay
        Task {
            guard let files = await edit.filesBeside(of: photo) else {
                return library.say("This photo has no RAW file with a JPEG beside it.")
            }
            // Something else may have been opened while the catalog was asked.
            if library.selection == photo, navigator.showsPhotos, navigator.overlay == overlay { navigator.show(files) }
        }
    }

    /// Shows the selected video large and plays it.
    @MainActor func play() async {
        guard let photo = library.selection else { return }
        if navigator.overlay == nil { navigator.toggleQuickLook() }
        await player.show(photo)
        if player.state == .ready { await player.toggle() }
    }

    /// Finds the version to export: the one on the page in Edit, and otherwise the one that the Catalog shows.
    @MainActor func export(_ ask: @escaping @MainActor (Asking) -> Void) {
        // Before anybody edits a photo only to export it.
        if isFirstLook { return ask(.onlyReading) }
        Task {
            if navigator.module == .edit {
                if let version = await edit.versionToExport() { ask(.export(version)) }
            } else if library.selected.count > 1 {
                library.say("Select one photo. Folium exports one version at a time.")
            } else if let photo = library.selection {
                let listed = await edit.list(photo)
                if let version = listed.versions.first(where: { $0.id == listed.chosen }) { return ask(.export(version)) }
                library.say(listed.versions.isEmpty ? "This photo has no version yet. Edit it first."
                    : "The Catalog shows the original. Choose a version under Versions first.")
            }
        }
    }

    /// Takes the last change back. An album that goes away with it is not left on the screen.
    @MainActor func takeBack() async {
        let shown = albums.albums
        await lastChange.takeBack(in: navigator.comparison)
        edit.readAgain()
        guard case .album(let id, _) = library.scope, shown.contains(where: { $0.id == id }),
              albums.album(id)?.putAway == true else { return }
        await navigator.show(.section(.all))
    }

    /// Moves the selection, and brings it to the screen.
    @MainActor func step(_ offset: Int) {
        Task {
            guard let index = await library.moveSelection(by: offset) else { return }
            library.reveal(index)
        }
    }

    /// Shows everything from the day of the selected photo, which stays selected.
    @MainActor func showDay() {
        guard let captured = library.details?.captured, let photo = library.selection else { return }
        var view = LibraryView()
        view.filters.period = String(captured.prefix(10))
        navigator.close()
        Task {
            await navigator.show(view)
            library.select(capture: photo)
            if let index = library.selectedIndex { library.reveal(index) }
        }
    }
}

/// The frame around all modules: the header, the rail and the sidebar.
struct MainWindow: View {
    let models: Models
    @State private var asking = Showcase.requested?.asks
    @FocusState private var searching: Bool

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }
    private var edit: EditModel { models.edit }

    var body: some View {
        window
            // What lies over the window has the clicks, the keys and VoiceOver to itself.
            .blur(radius: isCovered ? 4 : 0)
            .allowsHitTesting(!isCovered)
            .accessibilityHidden(isCovered)
            .overlay { Viewer(models: models) { models.share(onlySelection: true) { asking = $0 } } }
            .onChange(of: navigator.overlay == .quickLook) { if navigator.overlay != .quickLook { models.player.stop() } }
            .overlay { if edit.isDark { EditAlone(models: models) } }
            .overlay { Dialog(asking: $asking, models: models).opacity(models.shares.asksBeforeQuit ? 0 : 1).disabled(models.shares.asksBeforeQuit).accessibilityHidden(models.shares.asksBeforeQuit) }
            // It takes the place of everything else, and what somebody was about to write is still there afterwards.
            .overlay { if models.shares.asksBeforeQuit { Dialog(asking: quitting, models: models) } }
            .overlay(alignment: .bottom) { Toast(models: models) }
            .background(Palette.canvas)
            .foregroundStyle(Palette.ivory)
            .font(.ui(13))
            .tint(Palette.sage)
            .environment(edit)
            .environment(\.home, models.home)
            .ignoresSafeArea()
            .background { WindowSetup(isFocused: navigator.isBare || navigator.isDark || edit.isDark, isFixed: navigator.isMapLarge, isAsking: hasDialog) }
            .modifier(Keys(models: models, asking: $asking, searching: $searching))
            .modifier(Upkeep(models: models))
            .onChange(of: models.export.wanted) { _, wanted in
                models.export.wanted = nil
                if let wanted, !hasDialog { asking = .export(wanted) }
            }
            .onChange(of: goesOn, initial: true) { library.goesOn = goesOn }
            .onChange(of: question, initial: true) { _, card in
                // A new card has a question for the photographer.
                if let card { navigator.ask(about: card) }
            }
            .onChange(of: models.importer.picker != nil) { _, isOpen in
                if isOpen, let card = models.importer.card { navigator.noteListing(of: card.mount) }
            }
    }

    @State private var width = 1400.0
    fileprivate static let goesOnKey = "next photo after a rating"
    @AppStorage(MainWindow.goesOnKey) private var goesOn = false

    private var quitting: Binding<Asking?> { Binding { .share(.quit) } set: { models.shares.asksBeforeQuit = $0 != nil } }
    private var hasDialog: Bool { asking != nil || models.shares.asksBeforeQuit || models.albums.editing != nil || models.importer.picker != nil }
    private var isCovered: Bool { hasDialog || navigator.overlay != nil || edit.isDark }

    /// The card that asks. It waits for what lies over the window, and closes nothing.
    private var question: String? {
        guard let card = models.importer.card, card.standing == .asking, !isCovered else { return nil }
        return card.mount
    }

    private var window: some View {
        VStack(spacing: 0) {
            if !navigator.isBare { HeaderBar(models: models, asking: $asking, searching: $searching) }
            HStack(spacing: 0) {
                if !navigator.isBare {
                    Rail(models: models, asking: $asking)
                    if navigator.showsSidebar && navigator.module != .edit {
                        Sidebar(models: models, asking: $asking)
                    }
                }
                module.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if models.isFirstLook { FirstLookLine() }
        }
        .overlay(alignment: .topTrailing) { if navigator.isFocused { leaveFocus } }
        .environment(\.windowWidth, width)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }

    private var leaveFocus: some View {
        Button { navigator.toggleFocus() } label: {
            HStack(spacing: 7) {
                Icon(.focus)
                Text("Exit focus").font(.ui(13, .semibold))
            }
            .foregroundStyle(Palette.ivory)
            .frame(width: 113, height: 34)
            .background(Color(0x171916).opacity(0.867), in: .capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(.white.opacity(0.098)) }
            .contentShape(.capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .part("exit-focus")
        .padding(.top, 13)
        // Beside the timeline, whose year it would cover.
        .padding(.trailing, navigator.hasTimeline ? 17 + TimelineStrip.width : 17)
    }

    @ViewBuilder private var module: some View {
        switch navigator.module {
        case .catalog: CatalogScreen(models: models, asking: $asking)
        case .explore: ExploreScreen(models: models, asking: $asking)
        case .edit: EditScreen(models: models, asking: $asking)
        case .shared: SharedScreen(models: models, asking: $asking)
        }
    }
}

/// Follows the catalog, the sources and the search field.
private struct Upkeep: ViewModifier {
    let models: Models

    func body(content: Content) -> some View {
        content
            .task(id: models.library.searchText) {
                // Waits for a pause in typing.
                await Parts.whileUnderway {
                    try? await Task.sleep(for: .milliseconds(150))
                    if !Task.isCancelled { await models.library.find(models.library.searchText) }
                }
            }
            // A scene says itself which photos have a large picture. Otherwise a slow Mac has more.
            .task { await models.library.follow(makesPreviews: Showcase.requested == nil) }
            .task(priority: .utility) { await models.tagging.run() }
            .task(priority: .utility) { await models.faces.run() }
            .task(priority: .utility) { await models.makeSmallOriginals() }
            .onChange(of: models.navigator.module, initial: true) { _, module in
                if module != .edit { models.edit.close() }
                // The photo stays, also if an import takes it out of the view meanwhile.
                Task { await models.library.holdOn(module == .edit) }
            }
            .onChange(of: models.edit.notice) { Task { await models.library.refresh() } }
            .onChange(of: models.albums.notice) {
                // What it says must be true of the photos on the screen, too.
                Task { await models.library.refresh() }
            }
            .task {
                while !Task.isCancelled {
                    models.sources.refresh()
                    await models.albums.refresh()
                    models.edit.finishVersions()
                    models.export.tend()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .task { await models.shares.keepSending() }
            .task {
                // A check moves the folder itself.
                guard let own = models.own, Acceptance.requested == nil else { return }
                while !Task.isCancelled {
                    await own.tend(models.work)
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in models.own?.cameToFront(models.work) }
            .task(id: models.importer.isWorking) {
                // Progress is read from the engine, not pushed, so it cannot run ahead.
                while models.importer.isWorking && !Task.isCancelled {
                    models.importer.refresh()
                    try? await Task.sleep(for: .milliseconds(100))
                }
                // After that the pictures of the card are still being made.
                while models.importer.picturesLeft > 0 && !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    models.importer.refresh()
                }
            }
    }
}

/// Folium ends with its window. So the question before quitting has to come while there is still a window to ask it in.
private final class ClosingQuestion: NSObject, NSWindowDelegate {
    /// Everything else stays with whoever looked after the window before.
    nonisolated(unsafe) private weak var before: NSObject?

    init(before: NSObject?) { self.before = before }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard AppDelegate.shares?.mayQuit() != false else { return false }
        return (before as? any NSWindowDelegate)?.windowShouldClose?(sender) ?? true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || before?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { before }
}

/// The window has no title bar of its own. Its buttons sit in the middle of the header.
private struct WindowSetup: NSViewRepresentable {
    /// Nothing but the photos is on the screen then.
    let isFocused: Bool
    /// A drag at the upper edge moves what is there then, and not the window.
    let isFixed: Bool
    let isAsking: Bool

    final class Probe: NSView {
        private var watch: (any NSObjectProtocol)?
        private var back: (any NSObjectProtocol)?
        private var firstKey: (any NSObjectProtocol)?
        /// A dialog has the focus then, and keeps it.
        var isAsking = false
        /// Whether somebody has clicked or typed in the window. A field that has the keys then was chosen, and keeps them.
        static var isInUse = false
        private var closing: ClosingQuestion?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            place(in: window)
            if !(window.delegate is ClosingQuestion) {
                let question = ClosingQuestion(before: window.delegate as? NSObject)
                (closing, window.delegate) = (question, question)
            }
            // AppKit gives the search field the focus, and then the keys of the Catalog are text.
            // It does so when the window opens, which can be long before it is in front.
            DispatchQueue.main.async { [weak window] in window?.makeFirstResponder(nil) }
            firstKey = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let seen = self?.firstKey { NotificationCenter.default.removeObserver(seen) }
                    self?.firstKey = nil
                    // The window can have had the keys before anybody listened. Then this is the first time that it gets them back.
                    DispatchQueue.main.async { if self?.isAsking != true, !Self.isInUse { window?.makeFirstResponder(nil) } }
                }
            }
            watch = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated { if let window { self?.place(in: window) } }
            }
            // The last change of size on the way back from full screen comes too early.
            back = NotificationCenter.default.addObserver(
                forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated { if let window { self?.place(in: window) } }
            }
        }

        private func buttons(of window: NSWindow) -> [NSButton] {
            let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            return kinds.compactMap { window.standardWindowButton($0) }
        }

        func hideButtons(_ areHidden: Bool) {
            guard let window, let first = buttons(of: window).first, first.isHidden != areHidden else { return }
            for button in buttons(of: window) { button.isHidden = areHidden }
            guard !areHidden else { return }
            // AppKit puts them back in the corner when it shows them again.
            place(in: window)
            DispatchQueue.main.async { [weak self, weak window] in if let window { self?.place(in: window) } }
        }

        private func place(in window: NSWindow) {
            let buttons = buttons(of: window)
            guard !window.styleMask.contains(.fullScreen), let bar = buttons.first?.superview?.superview else { return }
            bar.frame = NSRect(x: 0, y: window.frame.height - HeaderBar.height, width: window.frame.width,
                               height: HeaderBar.height)
            for (index, button) in buttons.enumerated() {
                button.setFrameOrigin(NSPoint(x: 17 + CGFloat(index) * 20,
                                              y: (HeaderBar.height - button.frame.height) / 2))
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.hideButtons(isFocused)
        view.isAsking = isAsking
        if let window = view.window, window.isMovable == isFixed { window.isMovable = !isFixed }
    }
}

// MARK: Header

struct HeaderBar: View {
    let models: Models
    @Binding var asking: Asking?
    var searching: FocusState<Bool>.Binding
    @AppStorage("sidebar width") private var sidebar = 216.0
    @AppStorage(MainWindow.goesOnKey) private var goesOn = false
    @Environment(\.windowWidth) private var window

    static let height: CGFloat = 60

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 0) {
            brand
            ways
            title.padding(.leading, 12)
            if navigator.showsPhotos {
                Text(counted(library.total, "item"))
                    .font(.ui(12))
                    .foregroundStyle(Palette.quiet)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 10)
            }
            Spacer(minLength: 12)
            search
            if navigator.showsPhotos { tools.padding(.leading, 12) }
            share.padding(.leading, 12).padding(.trailing, 16)
        }
        .frame(height: Self.height)
        .background(Palette.header)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .part("header")
    }

    /// What the present place is called. For an album, it opens the details.
    @ViewBuilder private var title: some View {
        let name = Text(models.title)
            .font(.ui(17, .semibold))
            .kerning(-0.25)
            .lineLimit(1)
            .frame(height: 23.8)
            .accessibilityAddTraits(.isHeader)
            .part("title")
        if navigator.module == .catalog, navigator.desk == nil, case .album(let id, _) = library.scope {
            Button { asking = .albumDetails(id) } label: {
                HStack(spacing: 9) {
                    name
                    Icon(.open, 13).foregroundStyle(Palette.quiet)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Album details")
            .accessibilityLabel(models.title)
            .accessibilityHint("Album details")
            .part("album-details")
        } else {
            name
        }
    }

    private var brand: some View {
        HStack(spacing: 0) {
            Text("Folium")
                .font(.display(23))
                .kerning(-0.5)
                .accessibilityHidden(true)
                .part("wordmark")
                .padding(.leading, 89)
            Spacer()
            IconButton(name: navigator.showsSidebar ? "Hide sidebar" : "Show sidebar", sign: .sidebar, size: 18) {
                navigator.showsSidebar.toggle()
            }
            .part("sidebar-toggle")
            .padding(.trailing, 11)
        }
        // It ends where the sidebar does.
        .frame(width: 55 + Navigator.width(sidebar, in: Navigator.sidebarWidths, window: window), height: Self.height)
        .background(Palette.headerSide)
        .overlay(alignment: .trailing) { Palette.line.frame(width: 1) }
    }

    private var ways: some View {
        HStack(spacing: 3) {
            IconButton(name: "Back · ⌘[", sign: .back, width: 26) { Task { await navigator.goBack() } }
                .disabled(!navigator.canGoBack)
                .opacity(navigator.canGoBack ? 1 : 0.28)
                .part("back")
            IconButton(name: "Forward · ⌘]", sign: .forward, width: 26) {
                Task { await navigator.goForward() }
            }
            .disabled(!navigator.canGoForward)
            .opacity(navigator.canGoForward ? 1 : 0.28)
            .part("forward")
        }
        .padding(.leading, 10)
    }

    private var search: some View {
        @Bindable var library = library
        return HStack(spacing: 9) {
            Icon(.search).foregroundStyle(Palette.quiet)
            TextField("Search photos, tags and places", text: $library.searchText, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.ui(13))
                .hint("Search photos, tags, places", isShown: library.searchText.isEmpty, Color(0x929E95), 13)
                .focused(searching)
                .disabled(asking != nil)
                .onSubmit {
                    searching.wrappedValue = false
                    Task { await navigator.show(library.view) }
                }
            if library.searchText.isEmpty {
                Text("⌘ K").font(.ui(12)).foregroundStyle(Palette.quiet).accessibilityHidden(true)
            } else {
                IconButton(name: "Clear the search", sign: .close, width: 20, height: 20, size: 13) {
                    library.searchText = ""
                }
            }
        }
        .padding(.horizontal, 11)
        .frame(minWidth: 130, maxWidth: 364)
        .frame(height: 35)
        .background(.white.opacity(0.04), in: .capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(.white.opacity(searching.wrappedValue ? 0.25 : 0.047)) }
        .contentShape(.capsule(style: .circular))
        .onTapGesture { searching.wrappedValue = true }
        .part("search")
    }

    private var tools: some View {
        @Bindable var navigator = navigator
        return HStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(PhotoLayout.allCases) { layout in
                    IconButton(name: layout.title, sign: layout.sign, isOn: navigator.layout == layout,
                               width: 34, height: 28) { navigator.layout = layout }
                        .part("layout-\(layout.rawValue)")
                }
            }
            .padding(3)
            .background(.white.opacity(0.024), in: .capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(.white.opacity(0.063)) }
            .padding(.trailing, 6)
            IconButton(name: "Filters · F", sign: .filter, isOn: navigator.showsFilters || library.view.isNarrowed,
                       width: 31, size: 17) { navigator.showsFilters.toggle() }
                .part("filters-toggle")
            IconButton(name: "Compare two photos · C", sign: .compare,
                       isOn: navigator.overlay == .compare, width: 31, size: 17) {
                Task { await navigator.toggleCompare() }
            }
                .part("compare")
            IconButton(name: "Focus mode · Shift F", sign: .focus, isOn: navigator.isFocused, width: 31, size: 17) {
                navigator.toggleFocus()
            }
            .part("focus-mode")
            IconButton(name: "Inspector · I", sign: .inspector, isOn: navigator.showsInspector, width: 31,
                       size: 18) {
                navigator.showsInspector.toggle()
            }
            .part("inspector-toggle")
            Menu {
                ForEach(PhotoLayout.allCases) { layout in
                    Toggle(layout.title, isOn: Binding { navigator.layout == layout } set: { _ in navigator.layout = layout })
                }
                Divider()
                Toggle("Filters  F", isOn: $navigator.showsFilters)
                Toggle("Inspector  I", isOn: $navigator.showsInspector)
                Toggle("Sidebar", isOn: $navigator.showsSidebar)
                Button("Compare photos  C") { Task { await navigator.toggleCompare() } }.disabled(library.total < 2)
                Toggle("Focus mode  ⇧F", isOn: Binding { navigator.isFocused } set: { _ in navigator.toggleFocus() })
                Toggle("Next photo after a rating", isOn: $goesOn)
                Divider()
                Toggle("Timeline  T", isOn: Binding { navigator.hasTimeline } set: { _ in
                    Task { await navigator.toggleTimeline() }
                })
                Button("Go to a date  D") { asking = .date }.disabled(library.total == 0)
                Button("Browse by date with the arrow keys  ⇧T") { Task { await navigator.steer() } }
                    .disabled(library.total == 0)
                Divider()
                Button(library.pin == nil ? "Pin this view" : "Unpin this view") {
                    Task { await library.togglePin(named: models.pinName) }
                }
                if !models.isFirstLook { Button("Suggested tags…") { asking = .suggestedTags } }
                Button("Guide and shortcuts") { asking = .help }
                Divider()
                Button("\(models.lastChange.title ?? "Nothing to Take Back")  ⌘Z") { Task { await models.takeBack() } }
                    .disabled(models.lastChange.title == nil)
            } label: {
                Icon(.more, 17).foregroundStyle(Palette.quiet)
                    .frame(width: 31, height: 32).contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("View options")
            .accessibilityLabel("View options")
            .part("view-options")
        }
    }

    private var share: some View {
        // It has the green of the mockup where Folium can share.
        let isOn = models.shares.canShare
        let isNew = isOn && navigator.module == .shared
        return Button { models.share { asking = $0 } } label: {
            HStack(spacing: 8) {
                Icon(.share)
                Text(isNew ? "New share" : "Share").font(.ui(13, isOn ? .semibold : .medium))
            }
                .foregroundStyle(isOn ? Palette.ink : Palette.quiet)
                .frame(width: isNew ? 124 : 93, height: 33)
                .background(isOn ? Palette.sage : .clear, in: .capsule(style: .circular))
                .overlay { if !isOn { Capsule(style: .circular).strokeBorder(Palette.line) } }
                .contentShape(.capsule(style: .circular))
        }
        .buttonStyle(Undimmed())
        .disabled(navigator.showsPhotos && library.total == 0)
        .compositingGroup()
        .opacity(navigator.showsPhotos && library.total == 0 ? 0.4 : 1)
        .help(isOn ? "Share the selected photos or this album" : "Shared albums")
        .part("share")
    }
}

extension PhotoLayout {
    var sign: Glyph {
        switch self {
        case .adaptive: .adaptive
        case .uniform: .uniform
        case .list: .list
        }
    }
}

// MARK: Rail

struct Rail: View {
    let models: Models
    @Binding var asking: Asking?

    private var navigator: Navigator { models.navigator }

    var body: some View {
        VStack(spacing: 0) {
            ApertureMark(module: navigator.module)
                .frame(width: 27, height: 27)
                .frame(width: 37, height: 57)
                .overlay(alignment: .bottom) { Palette.line.frame(height: 1).offset(y: 1) }
                .padding(.bottom, 12)
            VStack(spacing: 6) {
                ForEach(Module.allCases) { module in
                    RailButton(name: module.title, part: "rail-\(module.rawValue)",
                               isOn: navigator.module == module) {
                        if module == .edit { models.startEdit() } else { navigator.open(module) }
                    } icon: { Icon(module.sign, 20) }
                        .disabled(module == .edit && navigator.library.total == 0)
                        .opacity(module == .edit && navigator.library.total == 0 ? 0.4 : 1)
                }
            }
            Spacer()
            VStack(spacing: 6) {
                RailButton(name: "Lightbox · ⇧⌘B", part: "rail-lightbox", isOn: isInLightbox, hasBar: false) {
                    Task { await navigator.show(.section(.lightbox)) }
                } icon: { Icon(.lightbox, 19) }
                .overlay(alignment: .topLeading) { collected }
                .modifier(PhotoTarget(models: models, place: .lightbox))
                RailButton(name: "Guide and shortcuts", part: "rail-help", isOn: false) { asking = .help } icon: {
                    Icon(.help, 18)
                }
            }
            .padding(.bottom, 13)
        }
        .frame(width: 55)
        .background(Palette.rail)
        .overlay(alignment: .trailing) { Palette.line.frame(width: 1) }
        .part("rail")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modules")
    }

    private var isInLightbox: Bool {
        navigator.module == .catalog && navigator.desk == nil && navigator.library.scope == .section(.lightbox)
    }

    /// How many photos the Lightbox holds.
    @ViewBuilder private var collected: some View {
        if let count = navigator.library.tally?.lightbox, count > 0 {
            Text(count.formatted())
                .font(.ui(10, .semibold))
                .foregroundStyle(Color(0x191B19))
                .padding(.horizontal, 4)
                .frame(minWidth: 15, minHeight: 15)
                .background(Palette.copper, in: .capsule)
                .part("lightbox-count")
                .offset(x: 32, y: 23)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension Module {
    var sign: Glyph {
        switch self {
        case .catalog: .uniform
        case .explore: .map
        case .edit: .edit
        case .shared: .people
        }
    }
}

struct RailButton<Sign: View>: View {
    let name: String
    let part: String
    let isOn: Bool
    var hasBar = true
    let action: () -> Void
    @ViewBuilder let icon: Sign

    var body: some View {
        Button(action: action) {
            icon
                .foregroundStyle(isOn ? Color(0xEDAA71) : Color(0xB1BCB4))
                .frame(width: 38, height: 38)
                .background(isOn ? Palette.copper.opacity(0.11) : .clear, in: .rect(cornerRadius: 11))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .part(part)
        .padding(.leading, 8)
        .frame(width: 55, alignment: .leading)
        .overlay(alignment: .leading) {
            if isOn && hasBar {
                UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                    .fill(Palette.copper)
                    .frame(width: 3, height: 21)
                    .accessibilityHidden(true)
            }
        }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Keys

/// The search field takes the keys a moment after it was asked for. What is typed meanwhile belongs
/// to it, and must not rate, flag or open a photo.
@MainActor
private final class EarlyKeys {
    private var kept: [NSEvent]?

    /// Whether the key was kept for the field.
    func keep(_ event: NSEvent) -> Bool {
        kept?.append(event)
        return kept != nil
    }

    func wait(for window: NSWindow) {
        guard kept == nil else { return }
        kept = []
        // Another field that has the keys is not the one that was asked for.
        window.makeFirstResponder(nil)
        Task {
            for _ in 0..<100 where !(window.firstResponder is NSText) { try? await Task.sleep(for: .milliseconds(10)) }
            let keys = kept ?? []
            kept = nil
            // If the field never came, nobody can say what they were meant for.
            guard window.firstResponder is NSText else { return }
            // In front of those that were typed since.
            for key in keys.reversed() { NSApp.postEvent(key, atStart: true) }
        }
    }
}

/// The keys of the Catalog. They work wherever the focus is, except while text is
/// being typed.
private struct Keys: ViewModifier {
    let models: Models
    @Binding var asking: Asking?
    var searching: FocusState<Bool>.Binding
    @State private var monitor: Any?
    @State private var early = EarlyKeys()

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .scrollWheel]) { event in
                    MainActor.assumeIsolated { take(event) } ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the event ends here.
    private func take(_ event: NSEvent) -> Bool {
        if event.type == .keyUp {
            if event.charactersIgnoringModifiers == " " { models.edit.masking.movesPhoto = false }
            return false
        }
        // A window that hangs on this one, such as the one for a folder, has its own keys.
        // The click that brings the window to the front is not meant for a field.
        if event.type != .scrollWheel, event.window?.isKeyWindow == true { WindowSetup.Probe.isInUse = true }
        if event.window?.isSheet == true || event.window?.attachedSheet != nil { return false }
        if event.type == .keyDown { return handle(event) }
        if event.type == .scrollWheel { return scroll(event) }
        // A click beside a text field ends the typing. The keys then belong to the photos.
        if let window = event.window, window.firstResponder is NSText {
            let target = window.contentView?.hitTest(event.locationInWindow)
            if !(target is NSText || target is NSTextField) { window.makeFirstResponder(nil) }
        }
        return false
    }

    /// Where the map has the window there is no page to scroll, so the wheel and two fingers bring it closer or further away.
    private func scroll(_ event: NSEvent) -> Bool {
        guard navigator.isMapLarge, asking == nil, !models.shares.asksBeforeQuit, models.importer.picker == nil, models.albums.editing == nil,
              let window = event.window, window.parent == nil,
              let view = window.contentView else { return false }
        // What rolls on after the fingers have left would lead too far.
        guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return true }
        let steps = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.2)
        let place = view.convert(event.locationInWindow, from: nil)
        models.places.pinch(by: min(max(steps, -1), 1), at: CGPoint(x: place.x, y: view.isFlipped ? place.y : view.bounds.height - place.y))
        return true
    }

    private func handle(_ event: NSEvent) -> Bool {
        let library = models.library
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isEscape = key == "\u{1B}"
        if early.keep(event) { return true }
        if models.shares.asksBeforeQuit {
            if isEscape { models.shares.asksBeforeQuit = false }
            return isEscape
        }
        if let picker = models.importer.picker {
            if isEscape { models.importer.cancelPicker() }
            return isEscape || picker.handle(key, flags)
        }
        if models.albums.editing != nil {
            if isEscape { models.albums.editing = nil }
            return isEscape
        }
        if asking != nil {
            if case .share(.guest(_, photo: _?)) = asking, ["\u{F702}", "\u{F703}"].contains(key) {
                models.stepInGuestPreview(key == "\u{F702}" ? -1 : 1, &asking)
                return true
            }
            if isEscape { asking = asking?.before }
            return isEscape
        }
        if isEscape, navigator.overlay == nil, asksAboutCard {
            models.importer.leaveAlone()
            return true
        }
        let isTyping = event.window?.firstResponder is NSText
        if navigator.overlay == nil, flags == .command, ["k", "[", "]"].contains(key) {
            switch key {
            case "k": find(in: event.window)
            case "[": Task { await navigator.goBack() }
            default: Task { await navigator.goForward() }
            }
            return true
        }
        if isTyping {
            guard isEscape else { return false }
            searching.wrappedValue = false
            event.window?.makeFirstResponder(nil)
            return true
        }
        // A key that is held moves on, but it marks one photo and not all that follow.
        if event.isARepeat, !Self.moves(key) { return true }
        if navigator.module == .edit, navigator.overlay == nil, handleEdit(key, flags, isRepeated: event.isARepeat) { return true }
        if isEscape { return navigator.escape() }
        // No photo is on the screen then, so no key may mark one.
        if navigator.isMapLarge { return false }
        if flags == .command, key == "z" {
            Task { await models.takeBack() }
            return true
        }
        if navigator.overlay == .quickLook, flags == [.command, .shift], key == "e" {
            models.export { asking = $0 }
            return true
        }
        if navigator.overlay != nil {
            if flags == .shift, key == "c", navigator.overlay != .compare {
                models.toggleBeside()
                return true
            }
            if flags == .shift, navigator.zoom.isOn { return moveZoom(key, navigator.zoom) }
            return flags.isEmpty && handleLarge(key)
        }
        if flags == [.command, .shift], key == "b" {
            Task { await navigator.show(.section(.lightbox)) }
            return true
        }
        guard navigator.showsPhotos else { return false }
        switch flags {
        case .command where key == "a": Task { await library.selectAll() }
        case [.command, .shift] where key == "e": models.export { asking = $0 }
        case .shift where key == "c": models.toggleBeside()
        case .shift where key == "f": navigator.toggleFocus()
        case .shift where key == "t": Task { await navigator.steer() }
        case []: return handlePlain(key, in: event.window)
        default: return false
        }
        return true
    }

    /// The keys of Edit. Those that take back a rating or an album do not reach the photos from here.
    private func handleEdit(_ key: String, _ flags: NSEvent.ModifierFlags, isRepeated: Bool) -> Bool {
        let edit = models.edit
        switch (flags, key) {
        case ([], "\u{1B}") where edit.isCropping: edit.cancelCropping()
        case ([], "\r") where edit.isCropping: edit.endCropping()
        case ([], "\u{F700}") where edit.isCropping: edit.nudge(right: 0, down: -1, isRepeated: isRepeated)
        case ([], "\u{F701}") where edit.isCropping: edit.nudge(right: 0, down: 1, isRepeated: isRepeated)
        case ([], "\u{F702}") where edit.isCropping: edit.nudge(right: -1, down: 0, isRepeated: isRepeated)
        case ([], "\u{F703}") where edit.isCropping: edit.nudge(right: 1, down: 0, isRepeated: isRepeated)
        case ([], "\u{1B}") where !edit.isDark && edit.leaveMask(): break
        case ([], "\u{F700}") where edit.showsMask && edit.mask != nil: moveMask(0, -1, isRepeated)
        case ([], "\u{F701}") where edit.showsMask && edit.mask != nil: moveMask(0, 1, isRepeated)
        case ([], "\u{F702}") where edit.showsMask && edit.mask != nil: moveMask(-1, 0, isRepeated)
        case ([], "\u{F703}") where edit.showsMask && edit.mask != nil: moveMask(1, 0, isRepeated)
        case ([], "o") where edit.mask != nil: edit.showVeil(!edit.masking.showsVeil)
        case ([], "[") where edit.mask != nil: edit.masking.brush.size -= 10
        case ([], "]") where edit.mask != nil: edit.masking.brush.size += 10
        case ([], " ") where edit.showsMask && edit.zoom.isOn: edit.masking.movesPhoto = true
        case ([], "\u{1B}") where edit.zoom.isOn: edit.toggleClose()
        case ([], "z"): if edit.zoom.isOn || edit.canLookClose || edit.isSmall { edit.toggleClose() }
        case (.shift, _) where edit.zoom.isOn && Self.moves(key):
            guard moveZoom(key, edit.zoom) else { return false }
            edit.rest()
        case ([], "\u{1B}"): if edit.isDark { edit.isDark = false } else { models.leaveEdit() }
        case (.command, "z"): edit.undo()
        case ([.command, .shift], "z"): edit.redo()
        case ([.command, .shift], "e"): models.export { asking = $0 }
        case ([], "l"): if edit.isDark || edit.after != nil { edit.isDark.toggle() }
        case ([], "\u{F702}"): models.stepInEdit(-1)
        case ([], "\u{F703}"): models.stepInEdit(1)
        default: return false
        }
        return true
    }

    /// What is only painted stays where it is. The next photo does not come by mistake either.
    private func moveMask(_ right: Int, _ down: Int, _ isRepeated: Bool) {
        if models.edit.mask?.shape != nil {
            models.edit.nudgeMask(right: right, down: down, isRepeated: isRepeated)
        } else if !isRepeated {
            models.edit.say("A painted mask cannot be moved. Close it with Escape to go to another photo.")
        }
    }

    /// The arrow keys, and those that go by pages.
    private static func moves(_ key: String) -> Bool { key.unicodeScalars.first.map { 0xF700...0xF72F ~= $0.value } ?? false }

    /// Shows another part of a photo in its actual size.
    private func moveZoom(_ key: String, _ zoom: Zoom) -> Bool {
        switch key {
        case "\u{F700}": zoom.move(down: -1)
        case "\u{F701}": zoom.move(down: 1)
        case "\u{F702}": zoom.move(right: -1)
        case "\u{F703}": zoom.move(right: 1)
        default: return false
        }
        return true
    }

    /// Escape has one meaning while the question is on the screen.
    private var asksAboutCard: Bool {
        navigator.module == .catalog && navigator.desk == .importing && models.importer.card?.standing == .asking
    }

    private func find(in window: NSWindow?) {
        if navigator.isFocused { navigator.toggleFocus() }
        if navigator.isMapLarge { navigator.toggleLargeMap() }
        if !searching.wrappedValue, let window { early.wait(for: window) }
        // The field has to be on the screen first.
        DispatchQueue.main.async { searching.wrappedValue = true }
    }

    private var navigator: Navigator { models.navigator }

    /// The keys of Quick Look and Compare. The photos behind them stay as they are.
    private func handleLarge(_ key: String) -> Bool {
        let isAlone = navigator.overlay == .quickLook
        if navigator.overlay == .files {
            // Both files are one photo, so there is nothing to mark or to go to.
            if key == "z" { navigator.zoom.toggle() } else if key == " " { navigator.close() }
            return true
        }
        switch key {
        case _ where !isAlone: return handleCompare(key)
        case "\r" where !navigator.zoom.isOn: Task { await Parts.whileUnderway { await models.player.toggle() } }
        case " ": navigator.close()
        case "l" where navigator.isDark: navigator.close()
        case "l": navigator.toggleDark()
        case "z": navigator.zoom.toggle()
        case "\u{F702}": models.step(-1)
        case "\u{F703}": models.step(1)
        case "e": models.startEdit()
        default: return handleMark(key)
        }
        return true
    }

    private func handleCompare(_ key: String) -> Bool {
        guard let pair = navigator.comparison else { return false }
        switch key {
        case "c": navigator.close()
        case "z": navigator.zoom.toggle()
        case "\u{F702}": pair.step(-1)
        case "\u{F703}": pair.step(1)
        case "\r": pair.pick()
        case "\t": pair.side = pair.side.other
        case "0", "1", "2", "3", "4", "5": pair.rate(Int(key) ?? 0)
        case "p": pair.toggleFlag()
        case "x": pair.toggleRejection()
        case "b": pair.toggleLightbox()
        default: return false
        }
        return true
    }

    private func handleMark(_ key: String) -> Bool {
        switch key {
        case "0", "1", "2", "3", "4", "5": Task { await models.library.rate(Int(key) ?? 0) }
        case "p": Task { await models.library.toggleFlag() }
        case "x": Task { await models.library.toggleRejection() }
        case "b": Task { await models.library.toggleLightbox() }
        default: return false
        }
        return true
    }

    /// The keys that go along the timeline.
    private func steer(_ key: String) -> Bool {
        if key == "\r", let mark = models.library.currentMark {
            Task { await models.library.open(mark) }
            return true
        }
        let steps = ["\u{F700}": -1, "\u{F702}": -1, "\u{F701}": 1, "\u{F703}": 1,
                     "\u{F72C}": -3, "\u{F72D}": 3, "\u{F729}": -1_000_000, "\u{F72B}": 1_000_000]
        guard let step = steps[key] else { return false }
        models.library.step(dates: step)
        return true
    }

    private func handlePlain(_ key: String, in window: NSWindow?) -> Bool {
        let library = models.library
        // These need the parts that Focus hides.
        if navigator.isFocused, ["f", "i"].contains(key) { navigator.toggleFocus() }
        if navigator.steersTimeline, navigator.hasTimeline, steer(key) { return true }
        switch key {
        case "/": find(in: window)
        case "c": Task { await navigator.toggleCompare() }
        case "d": if navigator.module == .catalog, library.total > 0 { asking = .date }
        case "e": if library.selection != nil { models.startEdit() }
        case "f": navigator.showsFilters.toggle()
        case "g": navigator.toggleGrid()
        case "i": navigator.showsInspector.toggle()
        case "l": navigator.toggleDark()
        case "s": Task { await library.selectSeries() }
        case "t": Task { await navigator.toggleTimeline() }
        case " ": navigator.toggleQuickLook()
        case "\u{F729}": library.go(to: 0)
        case "\u{F72B}": library.go(to: library.total - 1)
        case "\u{F702}": models.step(-1)
        case "\u{F703}": models.step(1)
        case "\u{F700}": models.step(navigator.offset(down: false))
        case "\u{F701}": models.step(navigator.offset(down: true))
        default: return handleMark(key)
        }
        return true
    }
}
