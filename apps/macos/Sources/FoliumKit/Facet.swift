import FoliumBindings
import Foundation

/// One way into the library on a page of Explore: a camera, a season, a keyword.
public struct Facet: Identifiable, Sendable {
    public let title: String
    public let detail: String
    public let rule: SmartRule
    /// How many photos it would leave.
    public internal(set) var photos: UInt32 = 0
    public internal(set) var cover: Data?
    /// `2025-10` for a month of the timeline, and the first day of a trip.
    public internal(set) var period: String?
    var isTrip = false
    public internal(set) var colour: PhotoColour?
    /// The home that a trip was away from.
    public internal(set) var home: String?
    public var id: String { title + detail }
    /// What it is called where nothing stands below. Two trips can have one name, so it has their days.
    public var name: String { isTrip ? "\(title), \(detail)" : title }

    init(_ title: String, _ detail: String, _ criterion: RuleCriterion) {
        (self.title, self.detail, rule) = (title, detail, .condition(criterion: criterion))
    }

    /// Its days are its rule, so photos that do not say where they were taken belong to it too.
    init(_ trip: TripInfo) {
        self.init(trip.name, trip.days(), .taken(from: trip.first, before: periodAfter(trip.last)))
        (photos, period, isTrip, home) = (trip.photos, trip.first, true, trip.home)
    }

    init(_ found: ColourInfo) {
        self.init(found.colour.title, "", .colour(colour: found.colour))
        (photos, colour) = (found.photos, found.colour)
    }
}

extension ExplorePage {
    /// Why a page has nothing to show in this build, for the pages that need something
    /// Folium cannot read yet.
    public var missing: String? {
        switch self {
        case .people: "Recognising people and pets is not built yet."
        case .recent: "Folium does not remember yet which photos you have not seen for a while."
        case .home, .anniversary, .places, .timeline, .subjects, .trips, .gear, .seasons, .hours, .colours: nil
        }
    }

    /// What the page offers, before anything is counted.
    func facets(_ choices: RuleChoices, months: [String]) -> [Facet] {
        func season(_ title: String, _ detail: String, _ from: UInt8, _ to: UInt8, _ last: UInt8) -> Facet {
            Facet(title, detail, .timeOfYear(from: DayOfYear(month: from, day: 1), to: DayOfYear(month: to, day: last)))
        }
        switch self {
        case .gear:
            return choices.cameras.map { Facet($0, "Camera", .camera(name: $0)) }
                + choices.lenses.map { Facet($0, "Lens", .lens(name: $0)) }
        case .seasons:
            // As they are in the north. The months say so.
            return [season("Spring", "March – May", 3, 5, 31),
                    season("Summer", "June – August", 6, 8, 31),
                    season("Autumn", "September – November", 9, 11, 30),
                    season("Winter", "December – February", 12, 2, 29)]
        case .hours:
            // A night lasts until five, so that no photo from two o'clock counts as morning.
            return [Facet("Morning", "Before noon", .timeOfDay(from: 5, to: 12)),
                    Facet("Afternoon", "Noon – 5 pm", .timeOfDay(from: 12, to: 17)),
                    Facet("Evening", "5 – 8 pm", .timeOfDay(from: 17, to: 20)),
                    Facet("Night", "After 8 pm", .timeOfDay(from: 20, to: 5))]
        case .timeline:
            return months.map {
                var facet = Facet(DateMark(period: $0, index: 0, captures: 0, videos: 0).title(), "",
                                  .taken(from: $0, before: periodAfter($0)))
                facet.period = $0
                return facet
            }
        case .subjects: return choices.keywords.map { Facet($0, "", .keyword(name: $0)) }
        case .home, .anniversary, .recent, .places, .people, .trips, .colours: return []
        }
    }
}

/// What one year has on a page of Explore: months with photos, or trips.
public struct YearOfFacets: Identifiable, Sendable {
    public let id: String
    public let facets: [Facet]

    /// The latest year comes first, and in each year the first month or the latest trip.
    public static func years(of facets: [Facet], latestFirst: Bool = false) -> [YearOfFacets] {
        Dictionary(grouping: facets.filter { $0.period != nil }) { String($0.period?.prefix(4) ?? "") }
            .map { year in
                let facets = year.value.sorted { ($0.period ?? "") < ($1.period ?? "") }
                return YearOfFacets(id: year.key, facets: latestFirst ? facets.reversed() : facets)
            }
            .sorted { $0.id > $1.id }
    }

    /// "May – December".
    public func span(locale: Locale = .current) -> String {
        let names = [facets.first, facets.last].compactMap { $0?.month(locale: locale) }
        return names.first == names.last ? names.first ?? "" : names.joined(separator: " – ")
    }

    /// "Away from Seattle", so that a wrong home can be seen.
    public var away: String {
        var homes: [String] = []
        for home in facets.compactMap(\.home) where !homes.contains(home) { homes.append(home) }
        return homes.isEmpty ? "" : "Away from " + homes.joined(separator: " and ")
    }
}

extension TripInfo {
    /// "Oct 8 – 11, 2025", or "Oct 8, 2025" if that is all.
    public func days(locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        guard first < last, let start = try? style.parse(first), let end = try? style.parse(last) else {
            return DateMark(period: first, index: 0, captures: 0, videos: 0).title(locale: locale)
        }
        return Date.IntervalFormatStyle(locale: locale, calendar: calendar, timeZone: .gmt)
            .year().month(.abbreviated).day().format(start..<end)
    }
}

extension Facet {
    /// "October", without its year.
    public func month(locale: Locale = .current) -> String {
        let parts = (period ?? "").split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard parts.count == 2, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1])) else {
            return title
        }
        return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).month(.wide))
    }
}

extension AlbumsModel {
    /// The ways in that a page offers, counted within what the other filters leave.
    /// Those without a photo anywhere in the library are left out.
    public func facets(of page: ExplorePage, in view: LibraryView) async -> [Facet] {
        let folium = folium
        return await Task.detached {
            func photos(_ view: LibraryView) -> UInt32 {
                ((try? folium.libraryDays(filter: view.filter)) ?? []).reduce(0) { $0 + $1.captures }
            }
            func cover(_ view: LibraryView) -> Data? {
                let first = try? folium.libraryPageInOrder(filter: view.filter, order: .rating, skip: 0, limit: 1).first
                return first.flatMap { try? folium.thumbnail(capture: $0.capture) }.flatMap { $0 }
            }
            var others = view
            others.filters.choose(nil, on: page)
            func covered(_ facet: Facet, by photo: Int64) -> Facet {
                var facet = facet
                facet.cover = (try? folium.thumbnail(capture: photo)).flatMap { $0 }
                return facet
            }
            // One question for all of them.
            if page == .trips {
                return ((try? folium.libraryTrips(filter: others.filter)) ?? []).map { covered(Facet($0), by: $0.capture) }
            }
            if page == .colours {
                return ((try? folium.libraryColours(filter: others.filter)) ?? []).map { covered(Facet($0), by: $0.capture) }
            }
            let choices = try? folium.ruleChoices()
            var months: [String] = []
            for day in (try? folium.libraryDays(filter: LibraryFilter())) ?? [] where !day.day.isEmpty {
                let month = String(day.day.prefix(7))
                if months.last != month { months.append(month) }
            }
            return page.facets(choices ?? .none, months: months).compactMap { facet in
                let finding = Finding(page: page, title: facet.title, rule: facet.rule)
                var (facet, alone, narrowed) = (facet, LibraryView(), view)
                alone.filters.choose(finding, on: page)
                guard photos(alone) > 0 else { return nil }
                narrowed.filters.choose(finding, on: page)
                facet.photos = photos(narrowed)
                facet.cover = cover(facet.photos > 0 ? narrowed : alone)
                return facet
            }
        }.value
    }
}
