import FoliumKit
import SwiftUI

/// Everything the window works with.
struct Models {
    let navigator: Navigator
    let importer: ImportModel
    let sources: SourcesModel
    let albums: AlbumsModel
    @MainActor var library: LibraryModel { navigator.library }

    /// What the header calls the present place.
    @MainActor var title: String { navigator.title { albums.album($0)?.name } }

    /// A pinned view is called after its place and what narrows it.
    @MainActor var pinName: String {
        let narrowed = (library.search.isEmpty ? [] : ["“\(library.search)”"]) + library.view.filters.chips.map(\.name)
        let place = library.scope == .section(.all) && !narrowed.isEmpty ? [] : [library.scope.title ?? title]
        return (place + narrowed).joined(separator: " · ")
    }
}

/// What the window asks for in a dialog.
enum Asking: Identifiable {
    case newAlbum(with: [Int64])
    case albumName(AlbumInfo)
    case keyword
    case sources
    case help

    var id: String {
        switch self {
        case .newAlbum: "new"
        case .albumName: "name"
        case .keyword: "keyword"
        case .sources: "sources"
        case .help: "help"
        }
    }
}

/// The frame around all modules: the header, the rail and the sidebar.
struct MainWindow: View {
    let models: Models
    @State private var asking: Asking?
    @FocusState private var searching: Bool

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(models: models, asking: $asking, searching: $searching)
            HStack(spacing: 0) {
                if !navigator.isFocused {
                    Rail(navigator: navigator, asking: $asking)
                    if navigator.showsSidebar && navigator.module != .edit {
                        Sidebar(models: models, asking: $asking)
                    }
                }
                module.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas)
        .foregroundStyle(Palette.ivory)
        .font(.ui(13))
        .tint(Palette.sage)
        .ignoresSafeArea()
        .background { WindowSetup() }
        .modifier(Keys(models: models, asking: $asking, searching: $searching))
        .modifier(Upkeep(models: models))
        .sheet(item: $asking) { Dialog(asking: $0, models: models) }
        .sheet(isPresented: ruleShown) {
            if let editing = models.albums.editing {
                RuleEditor(model: models.albums, last: editing) { id in
                    Task { await navigator.show(.album(id)) }
                }
            }
        }
        .sheet(isPresented: pickerShown) { ItemPicker(model: models.importer) }
        .onChange(of: models.importer.card?.standing) { _, standing in
            // A new card has a question for the photographer.
            if standing == .asking { navigator.open(.importing) }
        }
    }

    @ViewBuilder private var module: some View {
        switch navigator.module {
        case .catalog: CatalogScreen(models: models, asking: $asking)
        case .explore: ExploreScreen(models: models, asking: $asking)
        case .edit: EditScreen(models: models)
        case .shared: SharedScreen(models: models)
        }
    }

    private var ruleShown: Binding<Bool> {
        Binding { models.albums.editing != nil } set: { if !$0 { models.albums.editing = nil } }
    }

    private var pickerShown: Binding<Bool> {
        Binding { models.importer.picker != nil } set: { if !$0 { models.importer.cancelPicker() } }
    }
}

/// Follows the catalog, the sources and the search field.
private struct Upkeep: ViewModifier {
    let models: Models

    func body(content: Content) -> some View {
        content
            .task(id: models.library.searchText) {
                // Waits for a pause in typing.
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { await models.library.find(models.library.searchText) }
            }
            .task { await models.library.follow() }
            .task {
                while !Task.isCancelled {
                    models.sources.refresh()
                    await models.albums.refresh()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .task(id: models.importer.isWorking) {
                // Progress is read from the engine, not pushed, so it cannot run ahead.
                while models.importer.isWorking && !Task.isCancelled {
                    models.importer.refresh()
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
    }
}

/// The window has no title bar of its own. Its buttons sit in the middle of the header.
private struct WindowSetup: NSViewRepresentable {
    final class Probe: NSView {
        private var watch: (any NSObjectProtocol)?
        private var firstKey: (any NSObjectProtocol)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            place(in: window)
            // AppKit gives the search field the focus, and then the keys of the Catalog are text.
            firstKey = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let seen = self?.firstKey { NotificationCenter.default.removeObserver(seen) }
                    self?.firstKey = nil
                    DispatchQueue.main.async { window?.makeFirstResponder(nil) }
                }
            }
            watch = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated { if let window { self?.place(in: window) } }
            }
        }

        private func place(in window: NSWindow) {
            let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let buttons = kinds.compactMap { window.standardWindowButton($0) }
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
    func updateNSView(_ view: Probe, context: Context) {}
}

// MARK: Header

struct HeaderBar: View {
    let models: Models
    @Binding var asking: Asking?
    var searching: FocusState<Bool>.Binding

    static let height: CGFloat = 60

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 0) {
            brand
            ways
            Text(models.title)
                .font(.ui(17, .semibold))
                .kerning(-0.25)
                .lineLimit(1)
                .frame(height: 23.8)
                .accessibilityAddTraits(.isHeader)
                .part("title")
                .padding(.leading, 12)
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
        .frame(width: 271, height: Self.height)
        .background(Palette.headerSide)
        .overlay(alignment: .trailing) { Palette.line.frame(width: 1) }
    }

    private var ways: some View {
        HStack(spacing: 3) {
            IconButton(name: "Back · ⌘[", sign: .back, width: 26) { Task { await navigator.goBack() } }
                .disabled(!navigator.canGoBack)
                .opacity(navigator.canGoBack ? 1 : 0.4)
                .part("back")
            IconButton(name: "Forward · ⌘]", sign: .forward, width: 26) {
                Task { await navigator.goForward() }
            }
            .disabled(!navigator.canGoForward)
            .opacity(navigator.canGoForward ? 1 : 0.4)
            .part("forward")
        }
        .padding(.leading, 10)
    }

    private var search: some View {
        @Bindable var library = library
        return HStack(spacing: 9) {
            Icon(.search).foregroundStyle(Palette.quiet)
            TextField("Search photos and tags", text: $library.searchText, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.ui(13))
                .hint("Search photos, tags", isShown: library.searchText.isEmpty, Color(0x929E95), 13)
                .focused(searching)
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
            IconButton(name: "Filters · F", sign: .filter, isOn: navigator.showsFilters,
                       width: 31, size: 17) { navigator.showsFilters.toggle() }
                .part("filters-toggle")
            IconButton(name: "Compare two photos · C", sign: .compare,
                       isOn: navigator.overlay == .compare, width: 31, size: 17) { navigator.toggleCompare() }
                .disabled(!navigator.canCompare)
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
                Toggle("Timeline", isOn: Binding { navigator.hasTimeline } set: { _ in
                    Task { await navigator.toggleTimeline() }
                })
                Toggle("Filters", isOn: $navigator.showsFilters)
                Toggle("Inspector", isOn: $navigator.showsInspector)
                Toggle("Sidebar", isOn: $navigator.showsSidebar)
                if let undo = library.undo {
                    Divider()
                    Button(undo.title) { Task { await library.undoLast() } }
                }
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
        Button { navigator.open(.shared) } label: {
            HStack(spacing: 8) {
                Icon(.share)
                Text("Share").font(.ui(13, .medium))
            }
                .foregroundStyle(Palette.ink)
                .frame(width: 93, height: 33)
                .background(Palette.sage, in: .capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(Color(0xA1C3AB)) }
                .contentShape(.capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .help("Shared albums")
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
    let navigator: Navigator
    @Binding var asking: Asking?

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
                               isOn: navigator.module == module) { navigator.open(module) } icon: { Icon(module.sign, 20) }
                }
            }
            Spacer()
            VStack(spacing: 6) {
                RailButton(name: "Lightbox", part: "rail-lightbox", isOn: false) {
                    Task { await navigator.show(.section(.lightbox)) }
                } icon: { Icon(.lightbox, 19) }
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
            if isOn {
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

/// The keys of the Catalog. They work wherever the focus is, except while text is
/// being typed.
private struct Keys: ViewModifier {
    let models: Models
    @Binding var asking: Asking?
    var searching: FocusState<Bool>.Binding
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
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
        if event.type == .keyDown { return handle(event) }
        // A click beside a text field ends the typing. The keys then belong to the photos.
        if let window = event.window, window.firstResponder is NSText {
            let target = window.contentView?.hitTest(event.locationInWindow)
            if !(target is NSText || target is NSTextField) { window.makeFirstResponder(nil) }
        }
        return false
    }

    private func handle(_ event: NSEvent) -> Bool {
        let (navigator, library) = (models.navigator, models.library)
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        guard asking == nil, models.albums.editing == nil, models.importer.picker == nil else { return false }
        if flags == .command {
            switch key {
            case "k": searching.wrappedValue = true
            case "[": Task { await navigator.goBack() }
            case "]": Task { await navigator.goForward() }
            default: return false
            }
            return true
        }
        if event.window?.firstResponder is NSText {
            guard key == "\u{1B}" else { return false }
            searching.wrappedValue = false
            event.window?.makeFirstResponder(nil)
            return true
        }
        if key == "\u{1B}" { return navigator.escape() }
        guard navigator.showsPhotos else { return false }
        if flags == .shift, key == "f" {
            navigator.toggleFocus()
            return true
        }
        guard flags.isEmpty else { return false }
        switch key {
        case "0", "1", "2", "3", "4", "5": Task { await library.rate(Int(key) ?? 0) }
        case "p": Task { await library.toggleFlag() }
        case "b": Task { await library.toggleLightbox() }
        case "c": navigator.toggleCompare()
        case "f": navigator.showsFilters.toggle()
        case "i": navigator.showsInspector.toggle()
        case "t": Task { await navigator.toggleTimeline() }
        case " ": navigator.toggleQuickLook()
        case "\u{F729}": library.go(to: 0)
        case "\u{F72B}": library.go(to: library.total - 1)
        case "\u{F702}": move(-1)
        case "\u{F703}": move(1)
        case "\u{F700}": move(-navigator.columns)
        case "\u{F701}": move(navigator.columns)
        default: return false
        }
        return true
    }

    private func move(_ offset: Int) {
        Task {
            guard let index = await models.library.moveSelection(by: offset) else { return }
            models.library.reveal(index)
        }
    }
}
