import FoliumBindings
import Foundation
import Observation
import Synchronization

/// The library screen. It holds counts for everything and rows only for what is
/// near the screen, so its cost does not grow with the library.
@MainActor
@Observable
public final class LibraryModel {
    public private(set) var view = LibraryView()
    /// What the photographer is typing. It takes effect after a pause.
    public var searchText = ""
    public private(set) var marks: [DateMark] = []
    public private(set) var total = 0
    /// How many photos in *Deleted at source* the search finds when it finds nothing here.
    public private(set) var matchesGone = 0
    /// What the search could find besides.
    public private(set) var wider = Wider()
    /// The near words of what is on the screen, also while another view is read.
    public private(set) var nearShown: [NearWords] = []
    /// What reads the library now.
    private var reading: Task<Result<Snapshot, any Error>, Never>?
    public private(set) var isLoading = false
    public private(set) var waitingPairs = 0
    public private(set) var archive: ArchiveReport?
    public private(set) var isMakingThumbnails = false
    public private(set) var isScanning = false
    public private(set) var message: String?
    /// How many photos each place in the sidebar holds.
    public private(set) var tally: LibraryTally?
    /// The years in the library, with their photos.
    public private(set) var years: [LibraryDay] = []
    public private(set) var pins: [PinnedView] = []
    /// The selected photos.
    public private(set) var selected: Set<Int64> = []
    /// The photo that the inspector shows, and its place in the grid if that is known.
    public private(set) var selection: Int64?
    public private(set) var selectedIndex: Int?
    /// Where the selected photo was before it left this view, while `holdsOn` keeps it selected.
    public private(set) var leftAt: Int?
    /// Whether a photo stays selected although it leaves this view, such as one that is being edited.
    public private(set) var holdsOn = false
    /// Where a selection with Shift starts.
    private var anchor: Int?
    public private(set) var details: LibraryDetails?
    /// What the selected photos add up to, if there are several.
    public private(set) var sum: PhotoSum?
    /// Small pictures by photo. A photo that has none is absent.
    public private(set) var thumbnails: [Int64: Data] = [:]
    /// The edit that each of them shows, or would show if its picture were finished.
    private var picturedEdits: [Int64: Int64] = [:]
    /// The state of the catalog in which every finished edit had its small picture.
    private var smallEditsMade: UInt64?
    /// How many small pictures were made since the start, for those who wait for one.
    public private(set) var picturesMade = 0
    /// Width divided by height of each of them.
    public private(set) var shapes: [Int64: Double] = [:]
    /// The shapes on each page that was on the screen, for the rows of the adaptive grid.
    public private(set) var pageShapes: [Int: [Double]] = [:]
    /// Where the grid should go next. The screen follows it.
    public private(set) var destination: Destination?
    /// The ways back from what was said about photos and albums.
    public let changes: ChangeLog
    /// Whether a mark on the one selected photo goes on to the next one.
    public var goesOn = false
    /// What was done last.
    public private(set) var notice: Notice?

    /// A photo to bring to the screen. Each is new, even for the same photo.
    public struct Destination: Equatable, Sendable {
        public let index: Int
        /// Whether it belongs at the top. Otherwise the grid moves as little as it can.
        public let onTop: Bool
        let id = UUID()
    }

    public var scope: LibraryScope { view.scope }
    public var search: String { view.search }

    public nonisolated static let pageSize = 100
    /// How many marks the timeline has room for.
    public var marksShown = 20
    static let pagesHeld = 30
    static let thumbnailsHeld = 1500

    public let folium: Folium
    private let shrink: @Sendable (Data) -> Data?
    let open: (@Sendable (Data) -> OpenedPixels?)?
    public internal(set) var isMeasuring = false
    /// Whether colours were measured of which the window has not heard, and when it last heard of some.
    var hasUntoldColours = false
    var coloursTold: ContinuousClock.Instant?
    var coloursPause = Duration.seconds(10)
    private let poster: Poster
    private let meanings: (any WordMeanings)?
    private let enlarge: @Sendable (Data) -> Data?
    private var days: [LibraryDay] = []
    private var starts: [Int] = []
    private var pages: [Int: [GridPhoto]] = [:]
    private var visible: Range<Int> = 0..<0
    /// How many photos the first row on the screen holds. A date can begin anywhere in it.
    public var firstRow = 1
    /// The date that a jump along the timeline is marking for a moment.
    public private(set) var landed: DateMark?
    /// How long that stays marked. A slow Mac needs longer to look at it in a check.
    public var markLasts = Duration.milliseconds(870)
    /// The date that the last jump asked for.
    private var aimed: DateMark?
    /// The periods that were opened on the timeline, each inside the one before.
    public private(set) var opened: [String] = []
    /// Whether photos of the opened period were on the screen since.
    private var isInPeriod = false
    private var hours: [LibraryDay] = []
    private var showsHours = false
    /// Where a drag along the timeline began, and whether Escape has ended it.
    private var drag: (start: Int, isCancelled: Bool)?
    /// The state of the catalog that is shown.
    public private(set) var revision: UInt64?
    private var generation = 0
    /// What to select once the photos are known: what was selected before, as far as it is
    /// still shown, or else the first photo.
    private var wanted: (photos: Set<Int64>, lead: Int64?)? = ([], nil)
    /// The view that the rows belong to. While another one is read, they are still on the screen.
    private var answered: LibraryView?
    /// The last thing that was asked for, for whatever has to wait for it.
    private var turn: Task<Void, Never>?
    /// Counts what somebody selects, so that a slow answer does not undo a later click.
    private var choices = 0

    /// `shrink` turns an encoded image into a small JPEG, away from the main thread.
    /// `poster` does the same with a video, whose content it asks for in parts.
    /// `enlarge` makes a JPEG that fills a screen.
    /// `open` turns a small JPEG into pixels of sRGB, four bytes each, of which the last says nothing.
    public init(folium: Folium, shrink: @escaping @Sendable (Data) -> Data?,
                poster: @escaping Poster = { _, _ in nil },
                enlarge: @escaping @Sendable (Data) -> Data? = { $0 },
                open: (@Sendable (Data) -> OpenedPixels?)? = nil, meanings: (any WordMeanings)? = nil, changes: ChangeLog? = nil) {
        self.changes = changes ?? ChangeLog()
        self.folium = folium
        self.shrink = shrink
        self.poster = poster
        self.enlarge = enlarge
        self.open = open
        self.meanings = meanings
    }

    // MARK: What to show

    public func show(_ section: LibrarySection) async {
        await show(.section(section))
    }

    /// Another place, without the filters and the search of the last one.
    public func show(_ scope: LibraryScope) async {
        guard scope != self.scope else { return }
        var next = LibraryView(scope)
        next.order = view.order
        await show(next)
    }

    public func find(_ text: String) async {
        searchText = text
        await narrow { $0.search = text }
    }

    /// Reads the same view again, and looks for near words anew.
    func searchAnew() async {
        view.near = nil
        await reload()
    }

    public func sort(_ order: LibraryOrder) async { await narrow { $0.order = order } }

    /// Changes the search, the filters or the order, and stays in the same place.
    public func narrow(_ change: (inout LibraryView) -> Void) async {
        var next = view
        change(&next)
        // What is shown already stays where it is.
        if next != view { await show(next) }
    }

    /// Shows a view, with the selection and the position it had if they are known.
    public func show(_ next: LibraryView, selecting photos: Set<Int64> = [], lead: Int64? = nil,
                     at position: Int = 0) async {
        if next != view {
            // Filters and orders keep what is selected. Another place starts anew.
            if !photos.isEmpty {
                wanted = nil
            } else if next.scope != view.scope {
                wanted = ([], nil)
            } else if !selected.isEmpty || wanted == nil {
                wanted = (selected, selection)
            }
            choices += 1
            let near = next.asksTheSame(as: view) ? view.near : nil
            (view, pageShapes) = (next, [:])
            view.near = near
            searchText = next.search
            visible = position..<position + Self.pageSize
            (selected, selection, selectedIndex, anchor) = (photos, lead, nil, nil)
            readDetails()
            await reload()
        }
        go(to: position)
    }

    /// Asks the screen to bring a photo to the top.
    public func go(to index: Int) {
        aimed = nil
        destination = Destination(index: min(max(index, 0), max(total - 1, 0)), onTop: true)
    }

    /// Asks the screen to show a photo, wherever it fits.
    public func reveal(_ index: Int) { destination = Destination(index: index, onTop: false) }

    /// The rule that finds what is shown, if there is one, for a Smart Album.
    public func rule() -> SmartRule? {
        view.rule(searching: try? folium.librarySearchRule(text: view.search, also: view.near ?? []))
    }

    /// The first photo on the screen.
    public var position: Int { visible.lowerBound }

    /// Keeps the first photo at the top while the space around the photos changes. At the
    /// start there is nothing to keep, and the page stays at its own top.
    func keepPlace() { if position > 0 { go(to: position) } }

    /// The files of all photos that are shown. It is counted only when somebody asks.
    public func countFiles() async -> Int? {
        let (folium, filter) = (folium, view.filter)
        return await Task.detached { (try? folium.libraryFileCount(filter: filter)).map(Int.init) }.value
    }

    /// Reads the library again if anything in it has changed.
    public func refresh() async {
        guard revision != folium.libraryRevision() else { return }
        let (view, before, top) = (view, total, visible.lowerBound)
        // A mark can move a photo in these orders, and nobody wants to go after it.
        let first = top > 0 && ![.rating, .safety].contains(view.order) ? item(at: top)?.capture : nil
        await reload()
        // Photos that came in above must not push away what somebody looks at.
        guard let first, view == self.view, total != before, visible.lowerBound == top else { return }
        let folium = folium
        let place = await Task.detached {
            try? folium.libraryPlace(filter: view.filter, order: view.order, capture: first)
        }.value
        guard let place, place.shown, place.index != top, view == self.view, visible.lowerBound == top else { return }
        destination = Destination(index: Int(place.index), onTop: true)
    }

    // MARK: One after another

    /// Does what somebody asked for once everything before it is done and on the screen. A
    /// second key can come before the catalog has answered the first, and means the next photo.
    /// Whoever cannot wait starts a task for it, as every key does, so that they stay in order.
    func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let before = turn
        let mine = Task {
            await before?.value
            await answer()
            await work()
        }
        turn = mine
        await mine.value
    }

    /// Those who wait for an answer to be on the screen.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private func answer() async {
        while isLoading { await withCheckedContinuation { waiting.append($0) } }
    }

    private func answerCame() {
        (isLoading, answered) = (false, view)
        for one in waiting { one.resume() }
        waiting = []
    }

    /// Whether the rows on the screen belong to what was asked for last. They do while the same is read again.
    public var isCurrent: Bool { answered == view }

    private struct Snapshot: Sendable {
        var revision: UInt64
        var days: [LibraryDay]
        var starts: [Int]
        var pages: [Int: [GridPhoto]]
        var waitingPairs: Int
        var archive: ArchiveReport
        var hours: [LibraryDay]
        var tally: LibraryTally
        var years: [LibraryDay]
        var matchesGone: Int
        var near: [NearWords]
        var wider: Wider?
        var pins: [PinnedView]
        var places: Places?
    }

    /// Where the selection is in a new answer.
    private struct Places: Sendable {
        /// What was asked about.
        var photos: Set<Int64>
        var lead: Int64
        /// Those that are still shown.
        var shown: Set<Int64>
        /// The first photo of the inspector, or the one that has taken its place.
        var index: Int?
        var photo: Int64?
        /// The page around it.
        var page: [GridPhoto]
    }

    /// Finds the selection wherever it is. A photo that has left the view, because of a mark
    /// or an album, gives its place to the next one, so that a series can be worked through.
    private nonisolated static func places(
        of photos: Set<Int64>, _ lead: Int64, last: Int?, total: Int,
        _ folium: Folium, _ view: LibraryView, _ days: [LibraryDay], _ starts: [Int]
    ) throws -> Places {
        let filter = view.filter
        let shown = Set(try folium.libraryShown(filter: filter, captures: Array(photos)))
        var found = Places(photos: photos, lead: lead, shown: shown, page: [])
        guard total > 0, let place = try folium.libraryPlace(filter: filter, order: view.order, capture: lead)
        else { return found }
        // Several can be selected, and the first of them can have left without the others.
        guard place.shown || shown.isEmpty else { return found }
        // A mark can change where the order would put it. It has left from where it was.
        let index = place.shown || view.order != .rating ? Int(place.index) : last ?? 0
        found.index = min(index, total - 1)
        found.page = try fetch(found.index! / pageSize, folium, view, days, starts)
        let offset = found.index! % pageSize
        found.photo = offset < found.page.count ? found.page[offset].capture : nil
        return found
    }

    /// Replaces the counts and the visible rows in one step, so that the grid
    /// never mixes two answers.
    public func reload() async {
        generation += 1
        let (mine, folium, asked, visible, opened, meanings) = (generation, folium, view, visible, opened, meanings)
        // Nothing is selected while another view is read, but it may be again afterwards.
        let waits = selected.isEmpty ? wanted : nil
        let (photos, lead, last) = waits.map { ($0.photos, $0.lead, nil) } ?? (selected, selection, selectedIndex ?? leftAt)
        isLoading = true
        reading?.cancel()
        // Whatever comes to an empty page takes nothing away from it, so the words are looked for again.
        let looks = view.near == nil || total == 0
        let reading = Task.detached {
            Result {
                let revision = folium.libraryRevision()
                var view = asked
                // If only the photos have changed, what was found for the words before still holds.
                let found = looks ? try Wider.look(&view, in: folium, by: meanings) : nil
                let filter = view.filter
                let days = view.arranged(try found?.1 ?? folium.libraryDays(filter: filter))
                var starts: [Int] = []
                var total = 0
                for day in days {
                    starts.append(total)
                    total += Int(day.captures)
                }
                var pages: [Int: [GridPhoto]] = [:]
                let shown = visible.isEmpty ? 0..<1 : visible
                for page in Self.pages(covering: shown) where page * Self.pageSize < total {
                    pages[page] = try Self.fetch(page, folium, view, days, starts)
                }
                let places = try lead.map {
                    try Self.places(of: photos, $0, last: last, total: total, folium, view, days, starts)
                }
                // A single day is told apart by its hours.
                let hours = days.count == 1 && !days[0].day.isEmpty || opened.last?.count == 10
                    ? view.arranged(try folium.libraryHours(filter: filter)) : []
                // Whoever looks for a photo that is gone should learn where it is listed.
                let isFoundAsItStands = total > 0 && (view.near ?? []).isEmpty
                let asksGone = !isFoundAsItStands && !view.search.isEmpty && view.scope != .section(.departed)
                let gone = asksGone ? try folium.libraryDays(filter: view.amongGone.filter) : []
                return Snapshot(revision: revision, days: days, starts: starts, pages: pages,
                                waitingPairs: Int(try folium.waitingPairs()),
                                archive: try folium.archiveReport(), hours: hours,
                                tally: try folium.libraryTally(), years: try Self.years(folium),
                                matchesGone: gone.reduce(0) { $0 + Int($1.captures) },
                                near: view.near ?? [], wider: found?.0,
                                pins: try folium.pinnedViews(), places: places)
            }
        }
        self.reading = reading
        let result = await reading.value
        guard mine == generation else { return }
        // Rows still on their way belong to the answer that this one replaces.
        generation += 1
        switch result {
        case .success(let new):
            (revision, days, starts, pages) = (new.revision, new.days, new.starts, new.pages)
            (tally, years, pins) = (new.tally, new.years, new.pins)
            (view.near, nearShown) = (new.near, new.near)
            if let found = new.wider { wider = found }
            let before = total
            total = days.reduce(0) { $0 + Int($1.captures) }
            matchesGone = new.matchesGone
            if total != before { pageShapes = [:] }
            // Another view has another timeline.
            if answered != view { self.opened = [] }
            // The screen still has the positions from before, so it says nothing about the opened period.
            isInPeriod = false
            let needsHours = new.hours.isEmpty && self.opened.last?.count == 10
            if !needsHours { hours = new.hours }
            markTimeline()
            // A day was opened while this was read.
            if needsHours { Task { if await readHours() { markTimeline() } } }
            waitingPairs = new.waitingPairs
            archive = new.archive
            message = nil
            answerCame()
            if wanted != nil, total > 0 { begin(new.places) } else if let places = new.places {
                settle(places)
            } else {
                findSelectionAgain()
            }
        case .failure(let error):
            // What was here belongs to another question.
            (days, starts, pages, marks, total, matchesGone) = ([], [], [:], [], 0, 0)
            (view.near, nearShown, wider) = ([], [], Wider())
            answerCame()
            message = error.sentence
        }
        // The screen may have moved while this was read.
        await look(at: self.visible)
    }

    // MARK: Following the catalog

    /// Shows changes and makes pictures until the task is cancelled. Making
    /// pictures can take hours, and new photos should not have to wait for it.
    public func follow(every pause: Duration = .seconds(1), makesPreviews: Bool = true) async {
        async let pictures: Void = repeating(pause) {
            await $0.makeThumbnails()
            if makesPreviews { await $0.makePreviews() }
        }
        async let colours: Void = repeating(pause) { await $0.measureColours() }
        await repeating(pause) { await $0.refresh() }
        _ = await (pictures, colours)
    }

    private func repeating(_ pause: Duration, _ step: @MainActor (LibraryModel) async -> Void) async {
        while !Task.isCancelled {
            await step(self)
            try? await Task.sleep(for: pause)
        }
    }

    // MARK: Rows

    /// The photo at a position, once its page has arrived.
    public func item(at index: Int) -> GridPhoto? {
        guard let page = pages[index / Self.pageSize] else { return nil }
        let offset = index % Self.pageSize
        return offset < page.count ? page[offset] : nil
    }

    /// Says which positions are on screen. Their rows and pictures are fetched,
    /// and pages far away are let go.
    public func look(at range: Range<Int>) async {
        visible = range.clamped(to: 0..<max(total, 0))
        guard !visible.isEmpty else { return }
        leavePeriod()
        let mine = generation
        for page in Self.pages(covering: visible) where pages[page] == nil {
            let (folium, view, days, starts) = (folium, view, days, starts)
            let result = await Task.detached {
                Result { try Self.fetch(page, folium, view, days, starts) }
            }.value
            guard mine == generation else { return }
            switch result {
            case .success(let items): pages[page] = items
            case .failure(let error): message = error.sentence
            }
        }
        if pages.count > Self.pagesHeld {
            let near = visible.lowerBound / Self.pageSize
            pages = pages.filter { abs($0.key - near) <= Self.pagesHeld / 3 }
        }
        await showThumbnails()
    }

    nonisolated static func pages(covering range: Range<Int>) -> ClosedRange<Int> {
        (range.lowerBound / pageSize)...((range.upperBound - 1) / pageSize)
    }

    nonisolated static func fetch(
        _ page: Int, _ folium: Folium, _ view: LibraryView, _ days: [LibraryDay], _ starts: [Int]
    ) throws -> [GridPhoto] {
        let (first, filter) = (page * pageSize, view.filter)
        if view.order != .newest {
            return try folium.libraryPageInOrder(filter: filter, order: view.order, skip: UInt32(first),
                                                 limit: UInt32(pageSize))
        }
        // Something can still ask about photos that a search has just taken away.
        guard !days.isEmpty else { return [] }
        let day = place(of: first, in: starts)
        return try folium.libraryPage(filter: filter, day: days[day].day,
                                      skip: UInt32(first - starts[day]), limit: UInt32(pageSize))
    }

    /// The last day that starts at or before a position.
    nonisolated static func place(of index: Int, in starts: [Int]) -> Int {
        var (low, high) = (0, starts.count)
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= index { low = middle } else { high = middle }
        }
        return low
    }

    // MARK: Timeline

    /// Makes the marks again. An opened period without photos closes.
    private func markTimeline() {
        guard view.followsTime else { return (marks, opened) = ([], []) }
        while let period = opened.last, !days.contains(where: { $0.day.hasPrefix(period) }) { opened.removeLast() }
        // Hours only tell apart what is in one day.
        showsHours = days.count == 1 || opened.last?.count == 10
        marks = Timeline.marks(days, hours: showsHours ? hours : [], in: opened.last ?? "", fitting: marksShown)
    }

    /// Whether the timeline can show what is inside a mark.
    public func canOpen(_ mark: DateMark) -> Bool {
        // Among the hours, a day has photos without a time.
        mark.captures > 1 && (mark.period.count == 10 ? !showsHours : 4...7 ~= mark.period.count)
    }

    private func readHours() async -> Bool {
        let (folium, view) = (folium, view)
        let found = await Task.detached { (try? folium.libraryHours(filter: view.filter)) ?? [] }.value
        guard view == self.view, !found.isEmpty else { return false }
        hours = view.arranged(found)
        return true
    }

    /// Shows the months, days or hours of a mark in place of the others. The photos go to its first one.
    public func open(_ mark: DateMark) async {
        guard canOpen(mark), marks.contains(mark) else { return }
        // Photos can come in meanwhile, and its position changes with them.
        if mark.period.count == 10 {
            guard await readHours(), !showsHours, marks.contains(where: { $0.period == mark.period }) else { return }
        }
        opened.append(mark.period)
        isInPeriod = false
        markTimeline()
        if let first = marks.first { go(to: first) }
    }

    /// Goes from an opened period to the one around it. Returns whether there was one. The photos stay where they are.
    @discardableResult
    public func closePeriod() -> Bool {
        guard let period = opened.popLast() else { return false }
        markTimeline()
        aimed = marks.last { period.hasPrefix($0.period) && !$0.period.isEmpty }
        return true
    }

    /// Whoever scrolls out of an opened period sees the whole timeline again.
    private func leavePeriod() {
        guard !opened.isEmpty, let first = marks.first, let last = marks.last else { return }
        if visible.overlaps(first.index..<last.index + last.captures) {
            isInPeriod = true
        } else if isInPeriod {
            opened = []
            markTimeline()
        }
    }

    private nonisolated static func years(_ folium: Folium) throws -> [LibraryDay] {
        var years: [LibraryDay] = []
        for day in try folium.libraryDays(filter: LibraryFilter()) where !day.day.isEmpty {
            if years.last?.day == String(day.day.prefix(4)) {
                years[years.count - 1].captures += day.captures
            } else {
                years.append(LibraryDay(day: String(day.day.prefix(4)), captures: day.captures,
                                        videos: day.videos, flagged: day.flagged))
            }
        }
        return years
    }

    /// The timeline at a height, with room for as many marks as that allows.
    public func timeline(height: Double) -> Timeline {
        Timeline(marks: marks, total: total, height: height)
    }

    /// Up to three photos from across a mark, with their pictures.
    public func preview(of mark: DateMark) async -> [Data] {
        let (folium, view, days, starts) = (folium, view, days, starts)
        return await Task.detached {
            let wanted = Set([0, mark.captures / 2, mark.captures - 1].map { mark.index + $0 }).sorted()
            return wanted.compactMap { index in
                let page = try? Self.fetch(index / Self.pageSize, folium, view, days, starts)
                let offset = index % Self.pageSize
                guard let page, offset < page.count else { return nil }
                return (try? folium.thumbnail(capture: page[offset].capture)).flatMap { $0 }
            }
        }.value
    }

    /// The mark for the top of the screen. The last photos never get there, so at the end
    /// it is the one that was asked for, or else the last. A date that was asked for also
    /// counts when it begins further along the first row.
    public var currentMark: DateMark? {
        if visible.lowerBound > 0, visible.upperBound >= total {
            if let aimed, visible.contains(aimed.index) { return aimed }
            return marks.last
        }
        if let aimed, (visible.lowerBound..<visible.lowerBound + firstRow).contains(aimed.index) { return aimed }
        return marks.last { $0.index <= visible.lowerBound } ?? marks.first
    }

    /// Goes to a date and marks its photos for a moment. The selection stays.
    public func go(to mark: DateMark) {
        go(to: mark.index)
        (aimed, landed) = (mark, mark)
        Task {
            try? await Task.sleep(for: markLasts)
            if landed == mark { landed = nil }
        }
    }

    /// Goes some dates further along the timeline, and stops at its ends.
    public func step(dates: Int) {
        guard let now = currentMark.flatMap({ marks.firstIndex(of: $0) }) else { return }
        go(to: marks[min(max(now + dates, 0), marks.count - 1)])
    }

    /// Follows the pointer along the timeline.
    public func drag(to height: Double, on timeline: Timeline) {
        if drag == nil { drag = (position, false) }
        guard drag?.isCancelled == false, let index = timeline.index(at: height) else { return }
        go(to: index)
        aimed = timeline.mark(at: height)
    }

    /// Ends a drag where it is, and marks the date.
    public func endDrag() {
        if drag?.isCancelled == false, let aimed {
            let place = destination
            go(to: aimed)
            destination = place
        }
        drag = nil
    }

    /// Puts the photos back where they were before the drag. Returns whether there was one.
    public func cancelDrag() -> Bool {
        guard let start = drag?.start, drag?.isCancelled == false else { return false }
        drag?.isCancelled = true
        go(to: start)
        return true
    }

    /// How many photos each day of a month has, for a month such as `2026-12`.
    public func captures(inMonth month: String) -> [Int: Int] {
        var found: [Int: Int] = [:]
        for day in days where day.day.hasPrefix(month) {
            if let number = Int(day.day.suffix(2)) { found[number, default: 0] += Int(day.captures) }
        }
        return found
    }

    /// Goes to a day, or to the nearest one with photos, and returns the one it found.
    /// Asking for a day needs an order that follows time.
    public func go(toDay day: String) async -> String? {
        if !view.followsTime { await sort(.newest) }
        guard let wanted = Self.date(day) else { return nil }
        let dated = days.indices.compactMap { index in Self.date(days[index].day).map { (index, $0) } }
        guard let nearest = dated.min(by: { abs($0.1.timeIntervalSince(wanted)) < abs($1.1.timeIntervalSince(wanted)) })
        else { return nil }
        let found = days[nearest.0]
        if !opened.isEmpty {
            opened = []
            markTimeline()
        }
        go(to: DateMark(period: found.day, index: starts[nearest.0], captures: Int(found.captures),
                        videos: Int(found.videos), flagged: Int(found.flagged)))
        aimed = marks.last { $0.index <= starts[nearest.0] }
        return found.day
    }

    private static func date(_ day: String) -> Date? {
        try? Date(day, strategy: .iso8601.year().month().day())
    }

    // MARK: Selection and inspector

    /// Selects one photo, or none. A click on a row of the last place, before the rows of this
    /// one have come, selects nothing.
    public func select(_ index: Int?) {
        guard isCurrent else { return }
        choices += 1
        show(selected: index)
    }

    /// Selects a photo because of something else that was asked for. That is nobody's choice.
    private func show(selected index: Int?) {
        selectedIndex = index
        anchor = index
        selection = index.flatMap { item(at: $0)?.capture }
        selected = selection.map { [$0] } ?? []
        readDetails()
    }

    /// Selects one photo, wherever it is.
    public func select(capture: Int64) {
        choices += 1
        (selected, selection) = ([capture], capture)
        findSelectionAgain()
    }

    /// Selects the photo that has won in Compare, unless something else is selected by then.
    /// If it has left the view nothing is, so that no mark reaches those that lost.
    func show(winner photo: Int64) {
        let mine = choices
        Task {
            await inTurn {
                guard mine == self.choices, await !self.goTo(photo: photo), mine == self.choices else { return }
                self.show(selected: nil)
            }
        }
    }

    /// Selects a photo that is asked about, unless it is one of several that are selected.
    public func include(_ index: Int) {
        guard let photo = item(at: index)?.capture, !selected.contains(photo) else { return }
        select(index)
    }

    /// The selected photos that come first in the grid.
    public func firstSelected(_ count: Int) -> [Int64] {
        var found: [Int64] = []
        for page in pages.keys.sorted() {
            for photo in pages[page] ?? [] where selected.contains(photo.capture) {
                found.append(photo.capture)
                if found.count == count { return found }
            }
        }
        // The rest is far from the screen.
        return found + selected.subtracting(found).sorted().prefix(count - found.count)
    }

    /// Leaves only the first of several selected photos.
    public func keepFirst() { if let first = firstSelected(1).first { select(capture: first) } }

    /// How far from a photo Compare can go, in each direction.
    static let compareReach = 500

    /// Two photos to look at together, and those that can take their places. With several
    /// selected these are the selected ones, otherwise one photo and what follows it.
    func pair() async -> (pair: [Int64], among: [Int64]) {
        guard total > 1 else { return ([], []) }
        guard selected.count < 2 else {
            let (folium, view, photos) = (folium, view, Array(selected))
            let found = await Task.detached {
                (try? folium.libraryArranged(filter: view.filter, order: view.order, captures: photos)) ?? []
            }.value
            return view == self.view ? (Array(found.prefix(2)), found) : ([], [])
        }
        let (folium, view, photo) = (folium, view, selection)
        let place = await Task.detached {
            try? photo.flatMap { try folium.libraryPlace(filter: view.filter, order: view.order, capture: $0) }
        }.value
        guard view == self.view else { return ([], []) }
        let index = place.map { Int($0.index) } ?? 0
        let near = max(index - Self.compareReach, 0)..<min(index + Self.compareReach, total)
        guard let photos = await captures(in: near)?.photos, photos.count == near.count else { return ([], []) }
        guard let place = photo.map(photos.firstIndex(of:)) ?? 0 else { return ([], []) }
        // The last photo has nothing after it, so the one before challenges it.
        return ([photos[place], photos[place + 1 < photos.count ? place + 1 : place - 1]], photos)
    }

    /// Adds a photo to the selection or takes it out, as a click with Command does.
    public func toggle(_ index: Int) {
        guard isCurrent, let photo = item(at: index)?.capture else { return }
        choices += 1
        if selected.remove(photo) == nil {
            selected.insert(photo)
            (selection, selectedIndex, anchor) = (photo, index, index)
        } else if selection == photo {
            selection = selected.first
            findSelectionAgain()
        }
        readDetails()
    }

    /// Selects everything from the last photo to this one, as a click with Shift does.
    public func extend(to index: Int) async {
        guard isCurrent, let photo = item(at: index)?.capture else { return }
        choices += 1
        let mine = choices
        await inTurn {
            // A mark can have moved the photo since the click.
            guard mine == self.choices, self.item(at: index)?.capture == photo else { return }
            guard let anchor = self.anchor else { return self.select(index) }
            let range = min(anchor, index)..<max(anchor, index) + 1
            guard let (found, isLatest) = await self.captures(in: range), mine == self.choices else { return }
            (self.selected, self.selection, self.selectedIndex) = (Set(found).union([photo]), photo, index)
            self.readDetails()
            if !isLatest { await self.findSelectionFarAway() }
        }
    }

    public func selectAll() async {
        choices += 1
        let mine = choices
        await inTurn {
            guard let (found, isLatest) = await self.captures(in: 0..<self.total), mine == self.choices,
                  let first = found.first else { return }
            self.selected = Set(found)
            if self.selection.map(self.selected.contains) != true { (self.selection, self.selectedIndex) = (first, 0) }
            self.readDetails()
            if !isLatest { await self.findSelectionFarAway() }
        }
    }

    /// The series of the selected photo as far as the view has it, and that photo. Says why there is none.
    func series() async -> (photos: [Int64], chosen: Int64)? {
        guard let photo = selection else {
            say("Select a photo first.")
            return nil
        }
        let (folium, view, mine) = (folium, view, choices)
        let found = await Task.detached {
            (try? folium.librarySeries(filter: view.filter, order: view.order, capture: photo)) ?? []
        }.value
        guard view == self.view, mine == choices else { return nil }
        if found.count > 1, found.contains(photo) { return (found, photo) }
        say(found.isEmpty ? "This photo is in no series." : "Widen your filters to see more of this series.")
        return nil
    }

    /// Selects the series of the selected photo, as far as the view has it.
    public func selectSeries() async {
        choices += 1
        let mine = choices
        await inTurn {
            guard mine == self.choices, let found = await self.series() else { return }
            self.selected = Set(found.photos)
            self.readDetails()
        }
    }

    /// The photos at these positions, and whether the grid still shows the same answer. There
    /// are none if it shows something else by now, so that nothing unseen gets selected.
    private func captures(in range: Range<Int>) async -> (photos: [Int64], isLatest: Bool)? {
        guard !range.isEmpty else { return ([], true) }
        let (folium, view, mine) = (folium, view, generation)
        let photos = await Task.detached {
            (try? folium.libraryCaptures(filter: view.filter, order: view.order, skip: UInt32(range.lowerBound),
                                         limit: UInt32(range.count))) ?? []
        }.value
        return view == self.view ? (photos, mine == generation) : nil
    }

    /// Moves by a number of photos, as the arrow keys do, and returns the new position.
    @discardableResult
    public func moveSelection(by offset: Int) async -> Int? {
        var place: Int?
        await inTurn {
            guard self.total > 0 else { return }
            if self.selection != nil && self.selectedIndex == nil { await self.findSelectionFarAway() }
            let next = min(max((self.selectedIndex ?? (offset > 0 ? -1 : self.total)) + offset, 0), self.total - 1)
            if self.item(at: next) == nil { await self.look(at: next..<next + 1) }
            self.select(next)
            place = next
        }
        return place
    }

    /// Selects again what is still shown, or the first photo. A photo that cannot be found is
    /// let go, so that no mark is given to one that is not shown.
    private func begin(_ places: Places?) {
        let before = wanted?.photos
        wanted = nil
        guard selected.isEmpty else { return places.map(settle) ?? findSelectionAgain() }
        guard let places, places.photos == before, !places.shown.isEmpty else { return select(0) }
        (selected, selection) = (places.photos, places.lead)
        settle(places)
    }

    /// Takes over what was found, unless something else was selected in the meantime.
    private func settle(_ places: Places) {
        guard selected == places.photos, selection == places.lead else { return findSelectionAgain() }
        if holdsOn, !places.shown.contains(places.lead) {
            (leftAt, selectedIndex) = (places.index ?? leftAt ?? selectedIndex, nil)
            return readDetails()
        }
        leftAt = nil
        if places.shown.isEmpty {
            guard let photo = places.photo else {
                (selected, selection, selectedIndex, anchor) = ([], nil, nil, nil)
                return readDetails()
            }
            (selected, selection, anchor) = ([photo], photo, nil)
        } else {
            selected = places.shown
            // It can have joined another photo, or have left without the others.
            if !selected.contains(places.lead) {
                selection = places.photo.flatMap { selected.contains($0) ? $0 : nil } ?? firstSelected(1).first
            }
        }
        guard let index = places.index, places.photo == selection else { return findSelectionAgain() }
        if pages[index / Self.pageSize] == nil { pages[index / Self.pageSize] = places.page }
        // Photos that arrive above move both ends of a selection.
        anchor = anchor.map { min(max($0 + index - (selectedIndex ?? index), 0), total - 1) } ?? index
        selectedIndex = index
        readDetails()
    }

    /// Keeps the selected photo, also after it has left this view, until it is let go again. Then
    /// its neighbour is selected.
    public func holdOn(_ holds: Bool) async {
        guard holds != holdsOn else { return }
        holdsOn = holds
        if !holds, selection != nil, selectedIndex == nil { await inTurn { await self.reload() } }
    }

    /// Finds the selected photo on a page that was let go.
    private func findSelectionFarAway() async {
        guard let selection else { return }
        let (photos, folium, view, days, starts, total) = (selected, folium, view, days, starts, total)
        let (mine, last) = (generation, selectedIndex ?? leftAt)
        let found = await Task.detached {
            try? Self.places(of: photos, selection, last: last, total: total, folium, view, days, starts)
        }.value
        if let found, mine == generation { settle(found) }
    }

    private func findSelectionAgain() {
        guard let selection else { return }
        selectedIndex = pages.lazy.compactMap { page, items in
            items.firstIndex { $0.capture == selection }.map { page * Self.pageSize + $0 }
        }.first
        anchor = selectedIndex
        readDetails()
    }

    private func readDetails() {
        // Looking at another photo does not mend what went wrong before.
        do { details = try selection.map { try folium.libraryDetails(capture: $0) } } catch { message = error.sentence }
        guard selected.count > 1 else { return sum = nil }
        let photos = selected
        Task {
            let found = await self.added(photos)
            if selected == photos { sum = found }
        }
    }

    // MARK: Marks

    private var marked: [Int64] { selected.sorted() }

    private func added(_ photos: Set<Int64>) async -> PhotoSum? {
        let folium = folium
        return await Task.detached { try? folium.sumOf(captures: Array(photos)) }.value
    }

    public func say(_ text: String) { notice = Notice(text) }

    /// Takes the button off a message whose change is not the last thing any more.
    func hideUndo() { if let notice, notice.change != nil { say(notice.text) } }

    /// Gives the selected photos stars. The same number again takes them off.
    public func rate(_ stars: Int) async {
        await inTurn {
            guard let details = self.details else { return }
            let isSame = Int(details.rating) == stars && self.selected.count == 1
            await self.give(isSame ? 0 : stars, to: self.marked, goingOn: self.goesOn)
        }
    }

    /// Gives stars to the photo at a position, as a click on them does. If it is one of
    /// several selected photos, they stay selected and get none.
    public func rate(_ stars: Int, only index: Int) async {
        guard isCurrent, let photo = item(at: index) else { return }
        if !selected.contains(photo.capture) { select(index) }
        await inTurn {
            let rating = (try? self.folium.libraryDetails(capture: photo.capture))?.rating ?? photo.rating
            await self.give(Int(rating) == stars ? 0 : stars, to: [photo.capture])
        }
    }

    /// Gives stars to one photo, wherever it is, and leaves the selection alone.
    func rate(_ stars: Int, photo: Int64) async {
        await inTurn {
            let rating = (try? self.folium.libraryDetails(capture: photo))?.rating ?? 0
            await self.give(Int(rating) == stars ? 0 : stars, to: [photo])
        }
    }

    private func give(_ stars: Int, to photos: [Int64], goingOn: Bool = false) async {
        let text = stars == 0 ? "Rating cleared" : "\(named(photos, goingOn)) rated \(stars) / 5"
        await mark(photos, .rating(stars: UInt8(stars)), "Undo Rating", text, goingOn: goingOn && stars > 0)
    }

    /// Flags the selected photos, or one that is not about the selection, or takes the flag
    /// off if all have one.
    public func toggleFlag(of photo: Int64? = nil) async {
        await inTurn {
            let photos = photo.map { [$0] } ?? self.marked
            let goesOn = self.goesOn && photo == nil
            guard let sum = await self.added(Set(photos)), sum.photos > 0 else { return }
            let lost = sum.rejects == 0 ? "" : " · \(counted(Int(sum.rejects), "rejection")) taken back"
            await self.mark(photos, .judged(verdict: sum.flagged ? .undecided : .pick),
                            sum.flagged ? "Undo Unflag" : "Undo Flag",
                            sum.flagged ? "Flag cleared" : "Flagged \(self.named(photos, goesOn))\(lost)",
                            goingOn: goesOn && !sum.flagged)
        }
    }

    /// Rejects the selected photos, or takes that back if all of them are. They stay in every
    /// view, and nothing happens to their files.
    public func toggleRejection(of photo: Int64? = nil) async {
        await inTurn {
            let photos = photo.map { [$0] } ?? self.marked
            let goesOn = self.goesOn && photo == nil
            guard let sum = await self.added(Set(photos)), sum.photos > 0 else { return }
            let lost = sum.picks == 0 ? "" : " · \(counted(Int(sum.picks), "flag")) taken off"
            await self.mark(photos, .judged(verdict: sum.rejected ? .undecided : .reject),
                            sum.rejected ? "Undo Take Rejection Back" : "Undo Reject",
                            sum.rejected ? "Rejection taken back" : "Rejected \(self.named(photos, goesOn))\(lost)",
                            goingOn: goesOn && !sum.rejected)
        }
    }

    /// Collects the selected photos in the Lightbox, or puts them back if all are there.
    public func toggleLightbox(of photo: Int64? = nil) async {
        await inTurn {
            let photos = photo.map { [$0] } ?? self.marked
            guard let sum = await self.added(Set(photos)), sum.photos > 0 else { return }
            let on = !sum.inLightbox
            let text = on ? "Collected in Lightbox" : "Removed from Lightbox"
            await self.mark(photos, .lightbox(on: on), on ? "Undo Add to Lightbox" : "Undo Take Out of Lightbox",
                            "\(text) · \(counted(Int(self.tally?.lightbox ?? 0), "item"))")
        }
    }

    /// Whether all selected photos are in the Lightbox.
    public var isInLightbox: Bool {
        if selected.count > 1 { return sum?.inLightbox ?? false }
        guard let selection else { return false }
        return pages.values.joined().first { $0.capture == selection }?.inLightbox ?? false
    }

    private func mark(_ photos: [Int64], _ mark: PhotoMark, _ title: String,
                      _ text: @autoclosure () -> String, goingOn: Bool = false) async {
        guard !photos.isEmpty else { return }
        let goingOn = goingOn && photos.count == 1 && selected == Set(photos)
        // New photos and the mark itself can move everything, so the next one is known by itself.
        let mine = choices
        let next = goingOn ? await following() : nil
        let isLast = goingOn && next == nil && selectedIndex == total - 1
        let isDone = await change(text() + (isLast ? " · That was the last photo" : "")) { folium in
            let before = try folium.markPhotos(captures: photos, mark: mark)
            return Change(title: title, photo: photos.count == 1 ? photos[0] : nil) {
                try $0.restoreMarks(before: before)
            }
        }
        if isDone, let next, mine == choices { await goTo(photo: next) }
    }

    /// What the message calls the photos. After going on, another one is on the screen, so
    /// the name says which was meant.
    private func named(_ photos: [Int64], _ goingOn: Bool) -> String {
        guard goingOn, photos.count == 1, let photo = selectedIndex.flatMap(item(at:)), photo.capture == photos[0]
        else { return counted(photos.count, "item") }
        return photo.stem
    }

    /// The photo after the selected one.
    private func following() async -> Int64? {
        guard let index = selectedIndex, index + 1 < total else { return nil }
        if let photo = item(at: index + 1)?.capture { return photo }
        // The catalog can have moved on since the page was read, so it is asked about the photo.
        let (folium, view, photo) = (folium, view, selection)
        return await Task.detached {
            guard let photo, let place = try? folium.libraryPlace(filter: view.filter, order: view.order, capture: photo)
            else { return nil }
            return try? folium.libraryCaptures(filter: view.filter, order: view.order, skip: place.index + 1, limit: 1).first
        }.value
    }

    private func goTo(_ index: Int) async {
        guard index < total else { return }
        if item(at: index) == nil { await look(at: index..<index + 1) }
        show(selected: index)
        reveal(index)
    }

    /// The keywords in a text that has commas between them.
    public nonisolated static func keywords(in text: String) -> [String] {
        var words: [String] = []
        for part in text.split(separator: ",") {
            let word = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let isNew = !words.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
            if !word.isEmpty && isNew { words.append(word) }
        }
        return words
    }

    /// Adds keywords to the selected photos.
    public func addKeywords(_ names: [String]) async {
        await changeKeywords(names.map { ($0, true) }, "Undo Add Keywords",
                             "Tagged \(counted(selected.count, "item"))")
    }

    /// Takes a keyword off the selected photos.
    public func takeOffKeyword(_ name: String) async {
        await changeKeywords([(name, false)], "Undo Take Off Keyword", "Took off “\(name)”")
    }

    /// Gives the shown photo exactly these keywords.
    public func replaceKeywords(with names: [String]) async {
        guard let details, selected.count == 1 else { return }
        func isIn(_ word: String, _ words: [String]) -> Bool {
            words.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
        }
        let changes = details.keywords.filter { !isIn($0, names) }.map { ($0, false) }
            + names.filter { !isIn($0, details.keywords) }.map { ($0, true) }
        await changeKeywords(changes, "Undo Change of Keywords", "Keywords updated in the catalog")
    }

    private func changeKeywords(_ changes: [(name: String, on: Bool)], _ title: String, _ text: String) async {
        // They belong to the photos that the dialog was about.
        let photos = marked
        guard !photos.isEmpty, !changes.isEmpty else { return }
        await inTurn {
            await self.change(text) { folium in
                let done = try changes.map { change in
                    if change.on { return (change, try folium.setKeyword(captures: photos, name: change.name, on: true), [Int64]()) }
                    // Who takes a keyword off does not want it back as a suggestion.
                    let off = try folium.takeOffKeyword(captures: photos, name: change.name)
                    return (change, off.photos, off.answered)
                }
                return Change(title: title, photo: photos.count == 1 ? photos[0] : nil) { folium in
                    for (change, changed, answered) in done where !changed.isEmpty {
                        _ = try folium.setKeyword(captures: changed, name: change.name, on: !change.on)
                        if !answered.isEmpty { try folium.forgetTagAnswer(answered: answered, tag: change.name) }
                    }
                }
            }
        }
    }

    // MARK: Suggested tags

    /// Makes suggestions keywords of those of the selected photos that they were made for.
    public func keepSuggestedTags(_ tags: [String]) async {
        let photos = marked
        guard !photos.isEmpty, !tags.isEmpty else { return }
        await inTurn {
            var kept = Set<Int64>()
            await self.change("Tagged \(counted(kept.count, "item"))") { folium in
                let done = try tags.map { KeptTag(tag: $0, photos: try folium.keepSuggestedTag(captures: photos, tag: $0)) }
                kept = Set(done.flatMap(\.photos))
                return Self.keeping(done, photo: photos.count == 1 ? photos[0] : nil)
            }
        }
    }

    /// Says that the selected photos must not get a suggestion.
    public func refuseSuggestedTag(_ tag: String) async {
        let photos = marked
        guard !photos.isEmpty else { return }
        await inTurn {
            await self.change("“\(tag)” is not suggested for \(photos.count == 1 ? "this photo" : "these photos") any more") { folium in
                let answered = try folium.refuseSuggestedTag(captures: photos, tag: tag)
                return Change(title: "Undo Not This One", photo: photos.count == 1 ? photos[0] : nil) {
                    try $0.forgetTagAnswer(answered: answered, tag: tag)
                }
            }
        }
    }

    /// The photos that are shown and were found only by a suggestion, and the keywords they would need. A Smart Album would
    /// not have them.
    public func onlySuggested() async -> FoundBySuggestion? {
        guard !view.search.isEmpty else { return nil }
        let (folium, filter) = (folium, view.filter)
        return await Task.detached { try? folium.onlySuggested(filter: filter) }.value
    }

    /// Makes keywords of the suggestions by which the search found photos.
    public func keepFoundTags() async {
        let filter = view.filter
        await inTurn {
            var kept = Set<Int64>()
            await self.change("Tagged \(counted(kept.count, "item"))") { folium in
                let done = try folium.keepFoundTags(filter: filter)
                kept = Set(done.flatMap(\.photos))
                return Self.keeping(done, photo: nil)
            }
        }
    }

    private static func keeping(_ kept: [KeptTag], photo: Int64?) -> Change {
        Change(title: "Undo Keep Tags", photo: photo) { folium in
            for one in kept where !one.photos.isEmpty {
                _ = try folium.setKeyword(captures: one.photos, name: one.tag, on: false)
            }
        }
    }

    // MARK: Pinned views

    public func pinView(named name: String) async {
        // The name would stay in the sidebar after it was erased.
        guard view.filters.person == nil else {
            return say("The photos of a person cannot be pinned. They are under People & pets.")
        }
        guard let text = view.pinned else { return }
        await change("Pinned to the sidebar") { folium in
            let id = try folium.pinView(name: name, view: text)
            return Change(title: "Undo Pin") { try $0.putPinAway(id: id, away: true) }
        }
    }

    /// The pin of the present view.
    public var pin: PinnedView? { pins.first { LibraryView(pinned: $0.view) == view } }

    /// Pins the present view, or takes its pin away.
    public func togglePin(named name: String) async {
        if let pin { await unpin(pin) } else { await pinView(named: name) }
    }

    public func unpin(_ pin: PinnedView) async {
        await change("Unpinned from the sidebar") { folium in
            try folium.putPinAway(id: pin.id, away: true)
            return Change(title: "Undo Unpin") { try $0.putPinAway(id: pin.id, away: false) }
        }
    }

    /// Takes a change to photos back, and returns to the photo it was about.
    func takeBack(_ change: Change) async {
        do {
            try change.run(folium)
            await reload()
            if let photo = change.photo, selected.count < 2, selection != photo { await goTo(photo: photo) }
            say(change.words)
        } catch {
            changes.putBack(change)
            fail(error)
        }
    }

    /// Selects a photo if it is in the present view. Returns whether it is.
    @discardableResult
    private func goTo(photo: Int64) async -> Bool {
        if let index = selectedIndex, let near = [index + 1, index, index - 1].first(where: { $0 >= 0 && item(at: $0)?.capture == photo }) {
            await goTo(near)
            return true
        }
        let (folium, view) = (folium, view)
        // An import can move everything while the catalog is asked.
        for _ in 0..<5 {
            let mine = generation
            let place = await Task.detached {
                try? folium.libraryPlace(filter: view.filter, order: view.order, capture: photo)
            }.value
            guard view == self.view, let place, place.shown else { return false }
            if mine == generation {
                await goTo(Int(place.index))
                if selection == photo { return true }
            }
            await answer()
        }
        return false
    }

    /// Does something that can be taken back. Returns whether it was done.
    @discardableResult
    private func change(_ text: @autoclosure () -> String, _ command: (Folium) throws -> Change) async -> Bool {
        do {
            let change = try command(folium)
            changes.add(change)
            await reload()
            notice = Notice(text(), change: change.id)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// Changes what is known about people. Without a way back no older change can be taken back either.
    @discardableResult
    func changePeople(_ text: String, hasWayBack: Bool = true, _ command: @escaping (Folium) throws -> Change) async -> Bool {
        var isDone = false
        await inTurn {
            isDone = await self.change(text, command)
            if isDone, !hasWayBack { self.changes.cut("An erased name cannot be brought back.") }
        }
        return isDone
    }

    private func fail(_ error: any Error) {
        message = error.sentence
        // Quick Look hides what stands above the photos.
        notice = Notice(error.sentence, isTrouble: true)
    }

    private func attempt(_ command: () throws -> Void) {
        do {
            try command()
            message = nil
        } catch {
            message = error.sentence
        }
    }

    // MARK: Pairs

    public func answer(_ pair: PossiblePair, together: Bool) async {
        attempt {
            try folium.answerPair(pairing: pair.pairing, together: together)
            // This has no way back, and an older change must not take its place.
            changes.add(nil)
        }
        await reload()
    }

    /// Confirms the suggestions the photographer was told about, and no others.
    public func confirmPairs() async {
        do {
            try folium.confirmPairs(expected: UInt32(waitingPairs))
            changes.add(nil)
            await reload()
        } catch {
            await reload()
            message = error.sentence
        }
    }

    // MARK: Archive

    /// Looks at the archive drive again. What is new on it is read once `ImportModel.startWork`
    /// has nothing else to do.
    public func scanArchive() async {
        guard !isScanning else { return }
        isScanning = true
        let folium = folium
        let result = await Task.detached { Result { try folium.scanArchive() } }.value
        await reload()
        isScanning = false
        switch result {
        case .success(let outcome): message = outcome.explanation
        case .failure(let error): message = error.sentence
        }
    }

    /// How many verified files are known only from the drive.
    public func filesFoundOnArchive() async -> UInt64 {
        let folium = folium
        return await Task.detached { (try? folium.filesFoundOnArchive()) ?? 0 }.value
    }

    /// How many photos have a file that is known nowhere but on the drive.
    public func photosOnlyOnArchive() async -> Int {
        var view = LibraryView()
        view.filters.archive = .onlyOnDrive
        let (folium, filter) = (folium, view.filter)
        return await Task.detached {
            ((try? folium.libraryDays(filter: filter)) ?? []).reduce(0) { $0 + Int($1.captures) }
        }.value
    }

    // MARK: Thumbnails

    /// The photos near the screen.
    public var visibleCaptures: [Int64] { visible.compactMap { item(at: $0)?.capture } }

    private func showThumbnails() async {
        // Another version of a photo is another picture.
        let wanted = visible.compactMap { item(at: $0) }.filter {
            thumbnails[$0.capture] == nil || picturedEdits[$0.capture] != $0.shows
        }
        guard !wanted.isEmpty else { return noteShapes() }
        let folium = folium
        let found = await Task.detached {
            wanted.compactMap { photo in
                (try? folium.thumbnail(capture: photo.capture)).flatMap { $0 }.map { (photo, $0) }
            }
        }.value
        if thumbnails.count > Self.thumbnailsHeld {
            let near = Set(visibleCaptures)
            thumbnails = thumbnails.filter { near.contains($0.key) }
            picturedEdits = picturedEdits.filter { near.contains($0.key) }
        }
        for (photo, picture) in found {
            thumbnails[photo.capture] = picture
            picturedEdits[photo.capture] = photo.shows
            shapes[photo.capture] = shape(ofJPEG: picture)
        }
        noteShapes()
    }

    /// Makes the small pictures of finished edits. They need no drive and no card, and go before
    /// everything else, because somebody has just chosen them.
    public func makeSmallEdits() async {
        // Nothing can be new as long as the catalog is as it was, and asking takes a moment.
        let revision = folium.libraryRevision()
        guard smallEditsMade != revision else { return }
        let (folium, shrink, enlarge) = (folium, shrink, enlarge)
        while !Task.isCancelled {
            let made: Int64? = await Task.detached {
                guard let edit = (try? folium.nextLargeEdit()).flatMap({ $0 }),
                      (try? folium.storeEditCopies(edit: edit.edit, small: shrink(edit.jpeg), large: enlarge(edit.jpeg))) != nil else { return nil }
                return edit.edit
            }.value
            guard let made else { return smallEditsMade = revision }
            picturedEdits = picturedEdits.filter { $0.value != made }
            picturesMade += 1
            await showThumbnails()
        }
    }

    private func noteShapes() {
        for (page, items) in pages {
            let known = items.map { shapes[$0.capture] ?? Arrangement.usual }
            if pageShapes[page] != known { pageShapes[page] = known }
        }
    }

    /// Makes missing pictures while the archive or an approved card is connected, starting with the
    /// ones on screen. Returns when there is nothing left to make.
    public func makeThumbnails() async {
        guard !isMakingThumbnails else { return }
        isMakingThumbnails = true
        defer { isMakingThumbnails = false }
        while !Task.isCancelled {
            await makeSmallEdits()
            let (folium, shrink, poster, visible) = (folium, shrink, poster, visibleCaptures)
            let made: Result<Bool, any Error> = await Task.detached {
                do {
                    guard let request = try folium.nextThumbnail(visible: visible) else { return .success(false) }
                    guard let movie = request.movie else {
                        try folium.storeThumbnail(asset: request.asset, jpeg: shrink(request.image))
                        return .success(true)
                    }
                    let content = MovieContent(folium: folium, movie: movie)
                    let picture = await poster(movie, content)
                    if picture == nil && content.hasFailed {
                        // The drive was at fault, not the video.
                        try folium.passOverThumbnail(asset: request.asset, movie: movie)
                    } else {
                        try folium.storeThumbnail(asset: request.asset, jpeg: picture)
                    }
                    return .success(true)
                } catch {
                    return .failure(error)
                }
            }.value
            switch made {
            case .success(true):
                picturesMade += 1
                await showThumbnails()
            case .success(false): return
            case .failure(let error):
                message = error.sentence
                return
            }
        }
    }
}

// MARK: Previews

extension LibraryModel {
    /// A photo in the size of a screen, and whether it is only the small picture of the grid.
    public struct LargePicture: Equatable, Sendable {
        public let data: Data
        public let isSmall: Bool
    }

    /// The best picture there is. While the archive or its card is connected a missing preview is made now.
    public func largePicture(_ capture: Int64) async -> LargePicture? {
        let (folium, enlarge) = (folium, enlarge)
        return await Task.detached {
            if let kept = (try? folium.preview(capture: capture)).flatMap({ $0 }) {
                return LargePicture(data: kept, isSmall: false)
            }
            // The copy of a version that fits a screen is made a moment after the version.
            if let shown = (try? folium.shownEdit(capture: capture)).flatMap({ $0 }) {
                return LargePicture(data: enlarge(shown.jpeg) ?? shown.jpeg, isSmall: false)
            }
            if let request = (try? folium.requestPreview(capture: capture)).flatMap({ $0 }) {
                let made = enlarge(request.image)
                // It can be shown even if it cannot be kept.
                try? folium.storePreview(asset: request.asset, jpeg: made, free: Self.freeSpace())
                if let made { return LargePicture(data: made, isSmall: false) }
            }
            return (try? folium.thumbnail(capture: capture)).flatMap { $0 }.map { LargePicture(data: $0, isSmall: true) }
        }.value
    }

    /// Makes previews for as many photos as there is room for, the latest first. Pictures for
    /// the grid go before them. Returns when there is nothing left to make.
    public func makePreviews() async {
        let (folium, enlarge) = (folium, enlarge)
        while !Task.isCancelled {
            await makeSmallEdits()
            let made: Result<Bool, any Error> = await Task.detached(priority: .utility) {
                Result {
                    guard try folium.nextThumbnail(visible: []) == nil,
                          let request = try folium.nextPreview(free: Self.freeSpace()) else { return false }
                    try folium.storePreview(asset: request.asset, jpeg: enlarge(request.image), free: Self.freeSpace())
                    return true
                }
            }.value
            switch made {
            case .success(true): continue
            case .success(false): return
            case .failure(let error):
                message = error.sentence
                return
            }
        }
    }

    /// What the disk has left. The catalog is in the home folder. Unknown counts as full.
    public nonisolated static func freeSpace() -> UInt64 {
        let home = NSHomeDirectory()
        let facts = try? FileManager.default.attributesOfFileSystem(forPath: home)
        return (facts?[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
    }
}

extension LibraryView {
    /// The days as this order meets them. Photos without a date always come last.
    func arranged(_ days: [LibraryDay]) -> [LibraryDay] {
        order == .oldest ? days.filter { !$0.day.isEmpty }.reversed() + days.filter { $0.day.isEmpty } : days
    }
}

/// Makes a small JPEG from a video.
public typealias Poster = @Sendable (Movie, MovieContent) async -> Data?

/// The content of a video on the archive or a card. Nothing here can write.
public final class MovieContent: Sendable {
    private let folium: Folium
    private let movie: Movie
    private let failed = Mutex(false)

    public init(folium: Folium, movie: Movie) { (self.folium, self.movie) = (folium, movie) }

    /// Whether the drive refused to give a part.
    public var hasFailed: Bool { failed.withLock { $0 } }

    /// The bytes at a place, or `nil` if there are none. There may be fewer than asked for.
    public func read(at place: UInt64, count: Int) -> Data? {
        do {
            let part = try folium.readMovie(movie: movie, at: place, length: UInt32(clamping: count))
            return part.isEmpty ? nil : part
        } catch {
            failed.withLock { $0 = true }
            return nil
        }
    }
}

/// Width divided by height, from the header of a JPEG.
func shape(ofJPEG data: Data) -> Double? {
    let bytes = [UInt8](data.prefix(4096))
    func number(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
    var at = 2
    while at + 9 < bytes.count, bytes[at] == 0xFF {
        let marker = bytes[at + 1]
        // The markers that start a frame, without the tables that share their range.
        if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
            let (height, width) = (number(at + 5), number(at + 7))
            return height > 0 && width > 0 ? Double(width) / Double(height) : nil
        }
        at += 2 + number(at + 2)
    }
    return nil
}
