import FoliumBindings
import Foundation
import Observation

/// What the sidebar offers.
public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case all, raw, videos, notArchived

    public var id: Self { self }

    var filter: LibraryFilter {
        switch self {
        case .all: LibraryFilter()
        case .raw: LibraryFilter(kind: .raw)
        case .videos: LibraryFilter(kind: .video)
        case .notArchived: LibraryFilter(notArchived: true)
        }
    }
}

/// What the grid is about: a part of the library, an album, or what a rule finds.
public enum LibraryScope: Hashable, Sendable {
    case section(LibrarySection)
    /// An album. `undecided` shows the photos its rule cannot judge.
    case album(Int64, undecided: Bool = false)
    /// A suggestion, or a rule that is being written.
    case rule(SmartRule)

    var filter: LibraryFilter {
        switch self {
        case .section(let section): section.filter
        case .album(let id, let undecided): LibraryFilter(album: id, undecided: undecided)
        case .rule(let rule): LibraryFilter(rule: rule)
        }
    }
}

/// One mark on the date strip. It covers a day, a month or a year, depending on
/// how much there is to show.
public struct DateMark: Identifiable, Equatable, Sendable {
    /// `2026-12-20`, `2026-12`, `2026`, or empty for no known date.
    public let period: String
    /// Position in the grid of its first photo.
    public let index: Int
    public var captures: Int
    public var videos: Int
    public var id: String { period }

    public init(period: String, index: Int, captures: Int, videos: Int) {
        (self.period, self.index, self.captures, self.videos) = (period, index, captures, videos)
    }
}

/// The library screen. It holds counts for everything and rows only for what is
/// near the screen, so its cost does not grow with the library.
@MainActor
@Observable
public final class LibraryModel {
    public private(set) var scope = LibraryScope.section(.all)
    public private(set) var search = ""
    /// What the photographer is typing. It takes effect after a pause.
    public var searchText = ""
    public private(set) var marks: [DateMark] = []
    public private(set) var total = 0
    public private(set) var isLoading = false
    public private(set) var waitingPairs = 0
    public private(set) var archive: ArchiveReport?
    public private(set) var isMakingThumbnails = false
    public private(set) var isScanning = false
    public private(set) var message: String?
    /// The selected photo, and its place in the grid if that is known.
    public private(set) var selection: Int64?
    public private(set) var selectedIndex: Int?
    public private(set) var details: LibraryDetails?
    /// Small pictures by photo. A photo that has none is absent.
    public private(set) var thumbnails: [Int64: Data] = [:]

    public nonisolated static let pageSize = 100
    nonisolated static let marksShown = 40
    static let pagesHeld = 30
    static let thumbnailsHeld = 1500

    public let folium: Folium
    private let shrink: @Sendable (Data) -> Data?
    private var days: [LibraryDay] = []
    private var starts: [Int] = []
    private var pages: [Int: [GridPhoto]] = [:]
    private var visible: Range<Int> = 0..<0
    private var revision: UInt64?
    private var generation = 0
    private var filter: LibraryFilter {
        var filter = scope.filter
        filter.name = search
        return filter
    }

    /// `shrink` turns an encoded image into a small JPEG, away from the main thread.
    public init(folium: Folium, shrink: @escaping @Sendable (Data) -> Data?) {
        self.folium = folium
        self.shrink = shrink
    }

    // MARK: What to show

    public func show(_ section: LibrarySection) async {
        await show(.section(section))
    }

    public func show(_ scope: LibraryScope) async {
        guard scope != self.scope else { return }
        self.scope = scope
        await startOver()
    }

    public func find(_ text: String) async {
        guard text != search else { return }
        search = text
        await startOver()
    }

    private func startOver() async {
        // The grid goes back to its top.
        visible = 0..<Self.pageSize
        select(nil)
        await reload()
    }

    /// Reads the library again if anything in it has changed.
    public func refresh() async {
        if revision != folium.libraryRevision() { await reload() }
    }

    private struct Snapshot: Sendable {
        var revision: UInt64
        var days: [LibraryDay]
        var starts: [Int]
        var pages: [Int: [GridPhoto]]
        var waitingPairs: Int
        var archive: ArchiveReport
    }

    /// Replaces the counts and the visible rows in one step, so that the grid
    /// never mixes two answers.
    public func reload() async {
        generation += 1
        let (mine, folium, filter, visible) = (generation, folium, filter, visible)
        isLoading = true
        let result = await Task.detached {
            Result {
                let revision = folium.libraryRevision()
                let days = try folium.libraryDays(filter: filter)
                var starts: [Int] = []
                var total = 0
                for day in days {
                    starts.append(total)
                    total += Int(day.captures)
                }
                var pages: [Int: [GridPhoto]] = [:]
                let shown = visible.isEmpty ? 0..<1 : visible
                for page in Self.pages(covering: shown) where page * Self.pageSize < total {
                    pages[page] = try Self.fetch(page, folium, filter, days, starts)
                }
                return Snapshot(revision: revision, days: days, starts: starts, pages: pages,
                                waitingPairs: Int(try folium.waitingPairs()),
                                archive: try folium.archiveReport())
            }
        }.value
        guard mine == generation else { return }
        // Rows still on their way belong to the answer that this one replaces.
        generation += 1
        isLoading = false
        switch result {
        case .success(let new):
            (revision, days, starts, pages) = (new.revision, new.days, new.starts, new.pages)
            total = days.reduce(0) { $0 + Int($1.captures) }
            marks = Self.marks(days, starts)
            waitingPairs = new.waitingPairs
            archive = new.archive
            message = nil
            findSelectionAgain()
        case .failure(let error):
            // What was here belongs to another question.
            (days, starts, pages, marks, total) = ([], [], [:], [], 0)
            message = error.localizedDescription
        }
        // The screen may have moved while this was read.
        await look(at: self.visible)
    }

    // MARK: Following the catalog

    /// Shows changes and makes pictures until the task is cancelled. Making
    /// pictures can take hours, and new photos should not have to wait for it.
    public func follow(every pause: Duration = .seconds(1)) async {
        async let pictures: Void = repeating(pause) { await $0.makeThumbnails() }
        await repeating(pause) { await $0.refresh() }
        await pictures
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
        let mine = generation
        for page in Self.pages(covering: visible) where pages[page] == nil {
            let (folium, filter, days, starts) = (folium, filter, days, starts)
            let result = await Task.detached {
                Result { try Self.fetch(page, folium, filter, days, starts) }
            }.value
            guard mine == generation else { return }
            switch result {
            case .success(let items): pages[page] = items
            case .failure(let error): message = error.localizedDescription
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
        _ page: Int, _ folium: Folium, _ filter: LibraryFilter, _ days: [LibraryDay], _ starts: [Int]
    ) throws -> [GridPhoto] {
        let first = page * pageSize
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

    // MARK: Date strip

    /// Days when they fit, otherwise months, otherwise years.
    nonisolated static func marks(_ days: [LibraryDay], _ starts: [Int]) -> [DateMark] {
        var marks: [DateMark] = []
        for length in [10, 7, 4] {
            marks = []
            for (day, start) in zip(days, starts) {
                let period = String(day.day.prefix(length))
                if marks.last?.period == period {
                    marks[marks.count - 1].captures += Int(day.captures)
                    marks[marks.count - 1].videos += Int(day.videos)
                } else {
                    marks.append(DateMark(period: period, index: start, captures: Int(day.captures),
                                          videos: Int(day.videos)))
                }
            }
            if marks.count <= marksShown { break }
        }
        return marks
    }

    /// The mark for the top of the screen.
    public var currentMark: DateMark? {
        marks.last { $0.index <= visible.lowerBound }
    }

    // MARK: Selection and inspector

    public func select(_ index: Int?) {
        selectedIndex = index
        selection = index.flatMap { item(at: $0)?.capture }
        readDetails()
    }

    /// Moves by a number of photos, as the arrow keys do, and returns the new position.
    @discardableResult
    public func moveSelection(by offset: Int) async -> Int? {
        guard total > 0 else { return nil }
        let next = min(max((selectedIndex ?? (offset > 0 ? -1 : total)) + offset, 0), total - 1)
        if item(at: next) == nil { await look(at: next..<next + 1) }
        select(next)
        return next
    }

    private func findSelectionAgain() {
        guard let selection else { return }
        selectedIndex = pages.lazy.compactMap { page, items in
            items.firstIndex { $0.capture == selection }.map { page * Self.pageSize + $0 }
        }.first
        readDetails()
    }

    private func readDetails() {
        attempt { details = try selection.map { try folium.libraryDetails(capture: $0) } }
    }

    private func attempt(_ command: () throws -> Void) {
        do {
            try command()
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Pairs

    public func answer(_ pair: PossiblePair, together: Bool) async {
        attempt { try folium.answerPair(pairing: pair.pairing, together: together) }
        await reload()
    }

    /// Confirms the suggestions the photographer was told about, and no others.
    public func confirmPairs() async {
        do {
            try folium.confirmPairs(expected: UInt32(waitingPairs))
            await reload()
        } catch {
            await reload()
            message = error.localizedDescription
        }
    }

    // MARK: Archive

    /// Reads what the archive drive holds. Nothing on it changes.
    public func scanArchive() async {
        guard !isScanning else { return }
        isScanning = true
        let folium = folium
        let result = await Task.detached { Result { try folium.scanArchive() } }.value
        isScanning = false
        await reload()
        switch result {
        case .success(let outcome): message = outcome.explanation
        case .failure(let error): message = error.localizedDescription
        }
        await makeThumbnails()
    }

    // MARK: Thumbnails

    private var visibleCaptures: [Int64] { visible.compactMap { item(at: $0)?.capture } }

    private func showThumbnails() async {
        let wanted = visibleCaptures.filter { thumbnails[$0] == nil }
        guard !wanted.isEmpty else { return }
        let folium = folium
        let found = await Task.detached {
            wanted.compactMap { capture in
                (try? folium.thumbnail(capture: capture)).flatMap { $0 }.map { (capture, $0) }
            }
        }.value
        if thumbnails.count > Self.thumbnailsHeld {
            let near = Set(visibleCaptures)
            thumbnails = thumbnails.filter { near.contains($0.key) }
        }
        for (capture, picture) in found { thumbnails[capture] = picture }
    }

    /// Makes missing pictures while the archive is connected, starting with the
    /// ones on screen. Returns when there is nothing left to make.
    public func makeThumbnails() async {
        guard !isMakingThumbnails else { return }
        isMakingThumbnails = true
        defer { isMakingThumbnails = false }
        while !Task.isCancelled {
            let (folium, shrink, visible) = (folium, shrink, visibleCaptures)
            let made = await Task.detached {
                Result {
                    guard let request = try folium.nextThumbnail(visible: visible) else { return false }
                    try folium.storeThumbnail(asset: request.asset, jpeg: shrink(request.image))
                    return true
                }
            }.value
            switch made {
            case .success(true): await showThumbnails()
            case .success(false): return
            case .failure(let error):
                message = error.localizedDescription
                return
            }
        }
    }
}
