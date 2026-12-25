import FoliumBindings
import Observation

/// The parts of Folium, in the order of the rail.
public enum Module: String, CaseIterable, Identifiable, Sendable {
    case catalog, explore, edit, shared
    public var id: Self { self }

    public var title: String {
        switch self {
        case .catalog: "Catalog"
        case .explore: "Explore"
        case .edit: "Edit"
        case .shared: "Shared"
        }
    }
}

public enum PhotoLayout: String, CaseIterable, Identifiable, Sendable {
    case adaptive, uniform, list
    public var id: Self { self }

    public var title: String {
        switch self {
        case .adaptive: "Adaptive grid"
        case .uniform: "Uniform grid"
        case .list: "List"
        }
    }
}

public enum InspectorTab: String, CaseIterable, Identifiable, Sendable {
    case details, files, versions
    public var id: Self { self }
    public var title: String { rawValue.capitalized }
}

/// What takes the place of the grid in the Catalog.
public enum Desk: String, Sendable {
    /// Bringing in a card.
    case importing
    /// What each source and the archive cover.
    case archive

    public var title: String { self == .importing ? "Import" : "Archive status" }
}

/// What is shown large over the grid.
public enum Overlay: Equatable, Sendable {
    case quickLook, compare
}

/// Where the photographer is, what the window shows around the photos, and the
/// way back. The photos themselves belong to the library.
@MainActor
@Observable
public final class Navigator {
    public private(set) var module = Module.catalog
    /// The page of Explore.
    public private(set) var page = ExplorePage.home
    public private(set) var desk: Desk?
    /// What surrounds the photos. The Catalog and Explore each keep their own.
    private struct Frame {
        var layout = PhotoLayout.uniform
        var showsFilters = true
        var showsInspector = true
    }

    private var catalog = Frame()
    private var explore = Frame(layout: .adaptive, showsFilters: false, showsInspector: false)
    private var frame: Frame {
        get { module == .explore ? explore : catalog }
        set { if module == .explore { explore = newValue } else { catalog = newValue } }
    }

    public var layout: PhotoLayout {
        get { frame.layout }
        set { frame.layout = newValue }
    }
    public var showsFilters: Bool {
        get { frame.showsFilters }
        set { frame.showsFilters = newValue }
    }
    public var showsInspector: Bool {
        get { frame.showsInspector }
        set { frame.showsInspector = newValue }
    }
    public var tab = InspectorTab.details
    public var showsSidebar = true
    public private(set) var showsTimeline = true
    /// Leaves only the photos on the screen.
    public private(set) var isFocused = false
    public private(set) var overlay: Overlay?
    /// How many photos the grid shows side by side, for the arrow keys.
    public var columns = 1
    /// The width that a tile of the grid should have.
    public var tileWidth = Navigator.tileWidths.lowerBound + 60

    public static let tileWidths = 120.0...300.0

    public let library: LibraryModel

    /// A place in the history, as it was when the photographer left it.
    private struct Stop {
        let module: Module
        let page: ExplorePage
        let desk: Desk?
        let view: LibraryView
        let selected: Set<Int64>
        let lead: Int64?
        let position: Int
    }

    /// Where the Catalog was. Explore shows the same photos from their start.
    private var catalogPlace: (view: LibraryView, position: Int)?
    private var before: [Stop] = []
    private var after: [Stop] = []

    public init(library: LibraryModel) { self.library = library }

    // MARK: Places

    public var canGoBack: Bool { !before.isEmpty }
    public var canGoForward: Bool { !after.isEmpty }

    public func open(_ module: Module) {
        guard module != self.module else { return }
        leave()
        self.module = module
        // The rows are as they were, and the screen has to find its place again.
        if module == .catalog {
            library.go(to: catalogPlace.flatMap { $0.view == library.view ? $0.position : nil } ?? library.position)
        }
    }

    /// Whether photos are on the screen, with everything that can be done with them.
    public var showsPhotos: Bool { module == .explore || module == .catalog && desk == nil }

    /// Shows what Explore found in the Catalog.
    public func showInCatalog() {
        leave()
        (module, desk) = (.catalog, nil)
        library.go(to: library.position)
    }

    public func open(_ page: ExplorePage) {
        guard module != .explore || page != self.page else { return }
        leave()
        (module, self.page) = (.explore, page)
    }

    public func open(_ desk: Desk) {
        guard module != .catalog || desk != self.desk else { return }
        leave()
        (module, self.desk) = (.catalog, desk)
    }

    /// Shows a place in the Catalog.
    public func show(_ scope: LibraryScope) async {
        guard module != .catalog || desk != nil || library.scope != scope else { return }
        leave()
        (module, desk) = (.catalog, nil)
        await library.show(scope)
    }

    /// Shows a view in the Catalog.
    public func show(_ view: LibraryView) async {
        guard module != .catalog || desk != nil || library.view != view else { return }
        leave()
        (module, desk) = (.catalog, nil)
        await library.show(view)
    }

    public func open(_ pin: PinnedView) async {
        if let view = LibraryView(pinned: pin.view) { await show(view) }
    }

    /// What the header calls the place. An album has to be looked up.
    public func title(album: (Int64) -> String?) -> String {
        switch module {
        case .catalog:
            if let desk { return desk.title }
            if case .album(let id, _) = library.scope { return album(id) ?? "Album" }
            return library.scope.title ?? ""
        case .explore: return page.title
        case .edit, .shared: return module.title
        }
    }

    private var here: Stop {
        Stop(module: module, page: page, desk: desk, view: library.view, selected: library.selected,
             lead: library.selection, position: library.position)
    }

    private func leave() {
        overlay = nil
        if module == .catalog { catalogPlace = (library.view, library.position) }
        before.append(here)
        if before.count > 100 { before.removeFirst() }
        after = []
    }

    public func goBack() async {
        guard let stop = before.popLast() else { return }
        after.append(here)
        await arrive(at: stop)
    }

    public func goForward() async {
        guard let stop = after.popLast() else { return }
        before.append(here)
        await arrive(at: stop)
    }

    private func arrive(at stop: Stop) async {
        (module, page, desk, overlay) = (stop.module, stop.page, stop.desk, nil)
        await library.show(stop.view, selecting: stop.selected, lead: stop.lead, at: stop.position)
    }

    // MARK: Around the photos

    /// The timeline follows time. Asking for it restores that order.
    public func toggleTimeline() async {
        if library.view.followsTime {
            showsTimeline.toggle()
        } else {
            showsTimeline = true
            await library.sort(.newest)
        }
    }

    public var hasTimeline: Bool {
        module == .catalog && desk == nil && showsTimeline && library.view.followsTime && !library.marks.isEmpty
    }

    public func toggleFocus() { isFocused.toggle() }

    /// Shows the selected photo large, or puts it back.
    public func toggleQuickLook() {
        overlay = overlay == .quickLook ? nil : library.selection == nil ? nil : .quickLook
    }

    /// Two photos can be compared.
    public var canCompare: Bool { library.selected.count == 2 }

    public func toggleCompare() {
        overlay = overlay == .compare ? nil : canCompare ? .compare : overlay
    }

    /// What Escape does. Returns whether there was anything to leave.
    @discardableResult
    public func escape() -> Bool {
        if overlay != nil {
            overlay = nil
        } else if isFocused {
            isFocused = false
        } else {
            return false
        }
        return true
    }
}
