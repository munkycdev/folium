import FoliumBindings
import Foundation

/// The places under Library in the sidebar.
public enum LibrarySection: String, CaseIterable, Identifiable, Codable, Sendable {
    case all, flagged, rejected, unrated, videos, raw, lightbox, notArchived, departed

    public var id: Self { self }

    /// Those with a row of their own. The archive status leads to the last two. Rejected
    /// photos have a row while there are some, or while it is open.
    public static func listed(in tally: LibraryTally?, at scope: LibraryScope) -> [LibrarySection] {
        allCases.filter {
            switch $0 {
            case .notArchived, .departed: false
            case .rejected: (tally?.rejected ?? 0) > 0 || scope == .section(.rejected)
            default: true
            }
        }
    }

    fileprivate func narrow(_ filter: inout LibraryFilter) -> RuleCriterion? {
        switch self {
        case .all: return nil
        case .flagged: return .flagged(wanted: true)
        case .rejected: return .rejected(wanted: true)
        case .unrated: return .rating(range: ValueRange(low: 0, high: 0))
        case .videos: filter.kind = .video
        case .raw: filter.kind = .raw
        case .lightbox: filter.lightbox = true
        case .notArchived: filter.notArchived = true
        case .departed: filter.departed = true
        }
        return nil
    }

    /// How many photos the sidebar promises.
    public func count(in tally: LibraryTally) -> UInt32? {
        switch self {
        case .all: tally.photos
        case .flagged: tally.flagged
        case .rejected: tally.rejected
        case .unrated: tally.unrated
        case .videos: tally.videos
        case .raw: tally.raw
        case .lightbox: tally.lightbox
        case .notArchived, .departed: nil
        }
    }
}

/// What the grid is about: a part of the library, a source, an album, or what a rule finds.
public enum LibraryScope: Hashable, Codable, Sendable {
    case section(LibrarySection)
    /// A card or source, by its identity and its label.
    case source(String, String)
    /// The archive drive, by its name.
    case archive(String)
    /// A folder of the archive that holds one year or day.
    case folder(String)
    /// An album. `undecided` shows the photos its rule cannot judge.
    case album(Int64, undecided: Bool = false)
    /// What one import brought, and the card it came from.
    case shoot(Int64, String)
    /// A suggestion, or a page of Explore, and its name.
    case rule(SmartRule, String)
}

/// The formats that the filter offers.
public enum PhotoFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case raw = "RAW", jpeg = "JPEG", heic = "HEIC", image = "Other images", video = "Video"
    /// Settings of other programs, voice notes and the like. Only this shows them.
    case companion = "Companion files"
    public var id: Self { self }

    /// The endings that programs give to these. A name is looked for anywhere in the name.
    private static let jpegs = [".jpg", ".jpeg", ".jpe", ".jfif", ".jif"]
    private static let heics = [".heic", ".heif", ".hif"]

    var rule: SmartRule {
        func named(_ ending: String) -> SmartRule { .condition(criterion: .name(text: ending)) }
        return switch self {
        case .raw: .condition(criterion: .kind(kind: .raw))
        case .video: .condition(criterion: .kind(kind: .video))
        case .heic: .anyOf(rules: Self.heics.map(named))
        case .jpeg: .anyOf(rules: Self.jpegs.map(named))
        case .image: .allOf(rules: [
            .condition(criterion: .kind(kind: .image)),
            .noneOf(rules: (Self.jpegs + Self.heics).map(named)),
        ])
        case .companion: .noneOf(rules: [.raw, .image, .video].map { .condition(criterion: .kind(kind: $0)) })
        }
    }
}

/// What the archive filter offers.
public enum ArchiveFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case verified = "Verified"
    case unverified = "Not archived yet"
    case onlyOnDrive = "Only on the drive"
    public var id: Self { self }
}

/// What was chosen on a page of Explore. Each page adds at most one.
public struct Finding: Hashable, Codable, Sendable {
    public let page: ExplorePage
    public let title: String
    public let rule: SmartRule

    public init(page: ExplorePage, title: String, rule: SmartRule) {
        (self.page, self.title, self.rule) = (page, title, rule)
    }
}

/// The filters above the grid. They narrow whatever place is shown.
public struct GridFilters: Hashable, Codable, Sendable {
    public var format: PhotoFormat?
    public var camera: String?
    /// 1 to 5, meaning that many or more.
    public var stars: Int?
    /// Nil in a view that was pinned before there were rejections.
    private var withoutRejected: Bool?
    public var archive: ArchiveFilter?
    /// `2025-10-08`, `2025-10` or `2025`.
    public var period: String?
    public private(set) var findings: [Finding] = []
    /// Somebody who is in the photos. Only the number, because a name can be erased.
    public var person: Int64?
    /// Whether photos without a position join the chosen place if they were taken near one of its
    /// photos in time. Nil in a view that was pinned before there were places.
    private var withNearInTime: Bool?

    public init() {}

    /// The place that was chosen on the map.
    public var place: Int64? {
        if case .condition(.place(let id)) = finding(on: .places)?.rule { id } else { nil }
    }

    public var includesNearInTime: Bool {
        get { withNearInTime == true && place != nil }
        set { withNearInTime = newValue ? true : nil }
    }

    public var leavesRejectedOut: Bool {
        get { withoutRejected == true }
        set { withoutRejected = newValue ? true : nil }
    }

    public func finding(on page: ExplorePage) -> Finding? { findings.first { $0.page == page } }

    /// Takes the place of what was chosen on the same page.
    public mutating func choose(_ finding: Finding?, on page: ExplorePage) {
        findings.removeAll { $0.page == page }
        if page == .places { includesNearInTime = false }
        if let finding { findings.append(finding) }
    }

    public var isEmpty: Bool { self == GridFilters() }

    fileprivate func narrow(_ filter: inout LibraryFilter) -> [SmartRule] {
        var rules: [SmartRule] = []
        if let format { rules.append(format.rule) }
        if format == .companion && filter.kind == nil { filter.kind = .other }
        if let camera { rules.append(.condition(criterion: .camera(name: camera))) }
        if let stars { rules.append(.condition(criterion: .rating(range: ValueRange(low: Double(stars), high: nil)))) }
        if leavesRejectedOut { rules.append(.condition(criterion: .rejected(wanted: false))) }
        switch archive {
        case .verified: rules.append(.condition(criterion: .archived(wanted: true)))
        case .unverified: filter.notArchived = true
        case .onlyOnDrive: filter.onlyOnArchive = true
        case nil: break
        }
        if let period { rules.append(SmartRule.taken(in: period)) }
        filter.person = person
        if includesNearInTime {
            filter.placeOrTime = place
            rules += findings.filter { $0.page != .places }.map(\.rule)
        } else {
            rules += findings.map(\.rule)
        }
        return rules
    }
}

extension SmartRule {
    /// Everything taken in a year, a month or a day.
    static func taken(in period: String) -> SmartRule {
        .condition(criterion: .taken(from: period, before: periodAfter(period)))
    }
}

/// The year, month or day that follows, in the same form.
func periodAfter(_ period: String) -> String {
    let parts = period.split(separator: "-").compactMap { Int($0) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let unit: Calendar.Component = [.year, .month, .day][min(max(parts.count, 1), 3) - 1]
    let start = DateComponents(year: parts.first, month: parts.count > 1 ? parts[1] : 1,
                               day: parts.count > 2 ? parts[2] : 1)
    guard !parts.isEmpty, let date = calendar.date(from: start),
          let next = calendar.date(byAdding: unit, value: 1, to: date) else { return "" }
    let text = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().format(next)
    return String(text.prefix(period.count))
}

/// A view of the library: where, what of it, and in which order. It can be pinned.
public struct LibraryView: Hashable, Codable, Sendable {
    /// Whether words near those of the search count as well (ADR 043).
    public enum Widening: String, Codable, Sendable { case added, off }

    public var scope: LibraryScope
    public var search = "" {
        didSet { if search != oldValue { widening = nil } }
    }
    public var filters = GridFilters()
    public var order = LibraryOrder.newest
    /// Nil leaves it to Folium, which takes near words if nothing has the search as it stands.
    public var widening: Widening?
    /// The near words that count now. Nil before they were looked for. They follow from the rest and from the library, so a
    /// pin does not have them, and two views are the same without them.
    public internal(set) var near: [NearWords]?

    private enum CodingKeys: CodingKey { case scope, search, filters, order, widening }

    public init(_ scope: LibraryScope = .section(.all)) { self.scope = scope }

    private var all: [AnyHashable] { [scope, search, filters, order, widening] }
    public static func == (a: Self, b: Self) -> Bool { a.all == b.all }
    public func hash(into hasher: inout Hasher) { hasher.combine(all) }

    /// Whether the same near words would be found for another view.
    func asksTheSame(as other: LibraryView) -> Bool {
        var other = other
        other.order = order
        return self == other
    }

    var filter: LibraryFilter {
        var filter = LibraryFilter(name: search, near: near ?? [])
        var rules: [SmartRule] = []
        switch scope {
        case .section(let section):
            if let criterion = section.narrow(&filter) { rules.append(.condition(criterion: criterion)) }
        case .source(let id, _): rules.append(.condition(criterion: .source(id: id)))
        case .archive: rules.append(.condition(criterion: .archived(wanted: true)))
        case .folder(let period): rules.append(.taken(in: period))
        case .album(let id, let undecided): (filter.album, filter.undecided) = (id, undecided)
        case .rule(let rule, _): filter.rule = rule
        case .shoot(let id, _): filter.import = id
        }
        rules += filters.narrow(&filter)
        if !rules.isEmpty { filter.also = rules.count == 1 ? rules[0] : .allOf(rules: rules) }
        return filter
    }

    /// Whether a search or a filter leaves some photos of the place out.
    public var isNarrowed: Bool { !search.isEmpty || !filters.isEmpty }

    /// Whether every photo of the library is there, in whatever order.
    public var isWhole: Bool { scope == .section(.all) && !isNarrowed }

    /// The same order with nothing left out.
    public var widened: LibraryView {
        var view = LibraryView()
        view.order = order
        return view
    }

    /// The same search among the photos that were deleted at their source.
    public var amongGone: LibraryView {
        var view = LibraryView(.section(.departed))
        (view.order, view.search) = (order, search)
        return view
    }

    /// Whether the timeline can run beside the grid.
    public var followsTime: Bool { order == .newest || order == .oldest }

    /// Whether a rule can find the same photos, so that they can become a Smart Album.
    public var canBeRule: Bool { rule(searching: .allOf(rules: [])) != nil }

    /// The rule that finds the same photos, if there is one. `search` is the rule for the
    /// words, which the engine knows.
    func rule(searching search: SmartRule?) -> SmartRule? {
        // An album is for photos.
        if filters.format == .companion { return nil }
        var rules: [SmartRule] = []
        let filter = filter
        if let rule = filter.rule { rules.append(rule) }
        if let also = filter.also { rules.append(also) }
        if let search, !self.search.isEmpty { rules.append(search) }
        switch filter.kind {
        case .raw: rules.append(.condition(criterion: .kind(kind: .raw)))
        case .video: rules.append(.condition(criterion: .kind(kind: .video)))
        default: break
        }
        if filter.notArchived { rules.append(.condition(criterion: .archived(wanted: false))) }
        // An album, an import and the Lightbox are no rules, and neither is "only on the drive",
        // what is gone, what is near in time, or a person.
        if filter.placeOrTime != nil || filter.person != nil || filter.departed || filter.import != nil || filter.album != nil || filter.lightbox || filter.onlyOnArchive || rules.isEmpty { return nil }
        return rules.count == 1 ? rules[0] : .allOf(rules: rules)
    }

    public var pinned: String? { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } }

    public init?(pinned: String) {
        guard let view = try? JSONDecoder().decode(Self.self, from: Data(pinned.utf8)) else { return nil }
        self = view
    }
}
