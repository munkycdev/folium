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
    /// `2025-10`, for a month of the timeline.
    public internal(set) var period: String?
    public var id: String { title + detail }

    init(_ title: String, _ detail: String, _ criterion: RuleCriterion) {
        (self.title, self.detail, rule) = (title, detail, .condition(criterion: criterion))
    }
}

extension ExplorePage {
    /// Why a page has nothing to show in this build, for the pages that need something
    /// Folium cannot read yet.
    public var missing: String? {
        switch self {
        case .places: "Folium does not read positions from photos yet, so it has no map to draw."
        case .people: "Recognising people and pets is not built yet."
        case .trips: "Folium does not group days into trips yet."
        case .colours: "Folium does not measure the colours of photos yet."
        case .recent: "Folium does not remember yet which photos you have not seen for a while."
        case .home, .anniversary, .timeline, .subjects, .gear, .seasons, .hours: nil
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

/// The months of one year with photos, for the timeline of Explore.
public struct YearOfFacets: Identifiable, Sendable {
    public let id: String
    public let months: [Facet]

    /// The latest year comes first, and in each year the first month.
    public static func years(of facets: [Facet]) -> [YearOfFacets] {
        Dictionary(grouping: facets.filter { $0.period != nil }) { String($0.period?.prefix(4) ?? "") }
            .map { YearOfFacets(id: $0.key, months: $0.value.sorted { ($0.period ?? "") < ($1.period ?? "") }) }
            .sorted { $0.id > $1.id }
    }

    /// "May – December".
    public func span(locale: Locale = .current) -> String {
        let names = [months.first, months.last].compactMap { $0?.month(locale: locale) }
        return names.first == names.last ? names.first ?? "" : names.joined(separator: " – ")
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
            let choices = try? folium.ruleChoices()
            var months: [String] = []
            for day in (try? folium.libraryDays(filter: LibraryFilter())) ?? [] where !day.day.isEmpty {
                let month = String(day.day.prefix(7))
                if months.last != month { months.append(month) }
            }
            let nothing = RuleChoices(cameras: [], lenses: [], keywords: [], sources: [])
            return page.facets(choices ?? nothing, months: months).compactMap { facet in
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
