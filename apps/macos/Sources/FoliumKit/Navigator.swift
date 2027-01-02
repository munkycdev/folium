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

    public var title: String { "Import" }
}

/// What is shown large over the grid.
public enum Overlay: Equatable, Sendable {
    case quickLook, compare
    /// The RAW file of a photo and its other picture.
    case files
}

/// Where the photographer is, what the window shows around the photos, and the
/// way back. The photos themselves belong to the library.
@MainActor
@Observable
public final class Navigator {
    public private(set) var module = Module.catalog
    /// Where Edit was opened, and where it leads back to.
    private var beforeEdit = Module.catalog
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
        set {
            frame.layout = newValue
            library.keepPlace()
        }
    }
    public var showsFilters: Bool {
        get { frame.showsFilters }
        set {
            frame.showsFilters = newValue
            library.keepPlace()
        }
    }
    public var showsInspector: Bool {
        get { frame.showsInspector }
        set {
            frame.showsInspector = newValue
            library.keepPlace()
        }
    }
    public var tab = InspectorTab.details
    public var showsSidebar = true { didSet { library.keepPlace() } }
    /// Whether the arrow keys go along the timeline.
    public var steersTimeline = false
    public private(set) var showsTimeline = true
    /// Leaves only the photos on the screen.
    public private(set) var isFocused = false
    /// The map of the page Places has the whole window. That ends with the page.
    public private(set) var isMapLarge = false
    /// Whether nothing stands around what the window shows.
    public var isBare: Bool { isFocused || isMapLarge }
    public private(set) var overlay: Overlay?
    /// Leaves only the picture of Quick Look on the screen.
    public private(set) var isDark = false
    /// The actual size of what is shown large.
    public let zoom = Zoom()
    /// What Compare shows.
    public private(set) var comparison: Comparison?
    /// Two files of the selected photo.
    public private(set) var beside: FilesBeside?
    public var compared: [Int64] { comparison.map { [$0.kept, $0.challenger] } ?? [] }
    /// How many photos the grid shows side by side, for the arrow keys.
    public var columns = 1
    /// The rows of the adaptive grid, while it is on the screen.
    public var arrangement: Arrangement?
    /// The width that a tile of the grid should have.
    public var tileWidth = 180.0 { didSet { library.keepPlace() } }

    public static let tileWidths = 120.0...240.0
    /// The height that a row of the adaptive grid should have.
    public var rowHeight: Double { 160 + (tileWidth - 180) * 1.1 }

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
        if module == .edit { beforeEdit = self.module == .explore ? .explore : .catalog }
        self.module = module
        // The rows are as they were, and the screen has to find its place again.
        if module == .catalog {
            library.go(to: catalogPlace.flatMap { $0.view == library.view ? $0.position : nil } ?? library.position)
        }
    }

    /// Back from Edit to the photos that it was opened from.
    public func leaveEdit() { if module == .edit { open(beforeEdit) } }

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

    /// Shows a place on the map, with its photos.
    public func showOnMap(_ place: PlaceInfo) async {
        leave()
        (module, page) = (.explore, .places)
        // A photo that was deleted at its source is in no other view.
        await library.show(.at(place, in: library.scope == .section(.departed) ? library.scope : .section(.all)))
    }

    /// Shows a view in the list, with the files of the selected photo beside it.
    public func showFiles(of view: LibraryView) async {
        await show(view)
        (layout, tab, showsInspector) = (.list, .files, true)
        if library.selection == nil && library.total > 0 { library.select(0) }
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
        close()
        (isMapLarge, steersTimeline) = (false, false)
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
        close()
        (isMapLarge, steersTimeline) = (false, false)
        (module, page, desk) = (stop.module, stop.page, stop.desk)
        await library.show(stop.view, selecting: stop.selected, lead: stop.lead, at: stop.position)
    }

    // MARK: Cards

    /// The insertion whose question was opened. Each is opened once.
    private var asked: String?
    /// The insertion whose files were listed for the picker.
    public private(set) var listed: String?

    /// Shows the question about a card that has just come.
    public func ask(about card: String) {
        guard card != asked else { return }
        asked = card
        if isFocused { toggleFocus() }
        open(.importing)
    }

    public func noteListing(of card: String) { listed = card }

    // MARK: Around the photos

    /// The timeline follows time. Asking for it restores that order.
    public func toggleTimeline() async {
        if library.view.followsTime {
            showsTimeline.toggle()
            library.keepPlace()
        } else {
            showsTimeline = true
            await library.sort(.newest)
        }
    }

    public func showTimeline() { showsTimeline = true }

    /// Gives the arrow keys to the timeline, and shows it.
    public func steer() async {
        guard module == .catalog, desk == nil, library.total > 0 else { return }
        if !hasTimeline { await toggleTimeline() }
        steersTimeline = true
    }

    public var hasTimeline: Bool {
        module == .catalog && desk == nil && showsTimeline && library.view.followsTime && !library.marks.isEmpty
    }

    public func toggleFocus() {
        isFocused.toggle()
        library.keepPlace()
    }

    /// Gives the whole window to the map, or puts back what stood around it.
    public func toggleLargeMap() { isMapLarge = !isMapLarge && module == .explore && page == .places && !isFocused }

    /// From the uniform grid to the one that follows the shapes of the photos, and back.
    public func toggleGrid() { layout = layout == .uniform ? .adaptive : .uniform }

    /// How far it is to the photo above or below.
    public func offset(down: Bool) -> Int {
        if layout == .adaptive, let arrangement, let index = library.selectedIndex {
            return arrangement.neighbour(of: index, down: down) - index
        }
        return down ? columns : -columns
    }

    public func close() {
        // Whoever has picked a winner goes on with that photo alone, and not with those that lost.
        if let comparison, comparison.hasWinner { library.show(winner: comparison.kept) }
        (overlay, isDark, comparison, beside) = (nil, false, nil, nil)
        zoom.end()
    }

    /// Shows the selected photo large, or puts it back. What is done there is done to this
    /// photo alone.
    public func toggleQuickLook() {
        guard overlay != .quickLook, let photo = library.selection else { return close() }
        if library.selected.count > 1 { library.select(capture: photo) }
        overlay = .quickLook
    }

    /// Shows two files of the selected photo beside each other.
    public func show(_ files: FilesBeside) {
        close()
        (overlay, beside) = (.files, files)
    }

    /// Leaves only the picture, or puts it back.
    public func toggleDark() {
        guard !isDark else { return close() }
        if overlay != .quickLook { toggleQuickLook() }
        isDark = overlay == .quickLook
    }

    /// Shows two photos beside each other: the first two that are selected, or one and the next.
    public func toggleCompare() async {
        guard overlay != .compare else { return close() }
        // What was pressed just before may still be choosing photos.
        await library.inTurn {}
        let (pair, photos) = await library.pair()
        guard pair.count == 2 else { return library.say("Widen your filters to compare two photos.") }
        comparison = Comparison(library: library, pair: pair, among: photos)
        (overlay, isDark) = (.compare, false)
    }

    /// Compares the selected photo with the others of its series. They do not get selected, because a later
    /// key would mark all of them.
    public func compareSeries() async {
        guard let (photos, chosen) = await library.series(), let place = photos.firstIndex(of: chosen) else { return }
        let next = photos[place + 1 < photos.count ? place + 1 : place - 1]
        comparison = Comparison(library: library, pair: [chosen, next], among: photos)
        (overlay, isDark) = (.compare, false)
    }

    /// The width a panel may have beside the photos of a window this wide.
    public static func width(_ wanted: Double, in limits: ClosedRange<Double>, window: Double) -> Double {
        max(limits.lowerBound, min(wanted, limits.upperBound, (window * 0.28).rounded(.down)))
    }
    public static let sidebarWidths = 186.0...325.0
    public static let inspectorWidths = 228.0...380.0

    /// What Escape does. Returns whether there was anything to leave.
    @discardableResult
    public func escape() -> Bool {
        if library.cancelDrag() {
            steersTimeline = false
        } else if overlay != nil {
            close()
        } else if steersTimeline {
            if !library.closePeriod() { steersTimeline = false }
        } else if isMapLarge {
            toggleLargeMap()
        } else if isFocused {
            toggleFocus()
        } else if library.selected.count > 1 {
            library.keepFirst()
        } else {
            return false
        }
        return true
    }
}
