import FoliumBindings
import Foundation

/// One way into the library on a page of Explore: a camera, a season, a keyword.
public struct Facet: Identifiable, Sendable {
    public let title: String
    public let detail: String
    public let rule: SmartRule
    public internal(set) var photos: UInt32 = 0
    public internal(set) var cover: Data?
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
    func facets(_ choices: RuleChoices, months: [String], today: DayOfYear) -> [Facet] {
        func season(_ title: String, _ detail: String, _ from: UInt8, _ to: UInt8, _ last: UInt8) -> Facet {
            Facet(title, detail, .timeOfYear(from: DayOfYear(month: from, day: 1), to: DayOfYear(month: to, day: last)))
        }
        switch self {
        case .gear:
            return choices.cameras.map { Facet($0, "Camera", .camera(name: $0)) }
                + choices.lenses.map { Facet($0, "Lens", .lens(name: $0)) }
        case .seasons:
            return [season("March to May", "Spring in the north", 3, 5, 31),
                    season("June to August", "Summer in the north", 6, 8, 31),
                    season("September to November", "Autumn in the north", 9, 11, 30),
                    season("December to February", "Winter in the north", 12, 2, 29)]
        case .hours:
            return [("Morning", 5, 11), ("Midday", 11, 15), ("Afternoon and evening", 15, 21), ("Night", 21, 5)].map {
                Facet($0.0, String(format: "%02d:00 to %02d:00", $0.1, $0.2), .timeOfDay(from: UInt8($0.1), to: UInt8($0.2)))
            }
        case .timeline:
            return months.map {
                Facet(DateMark(period: $0, index: 0, captures: 0, videos: 0).title(), "",
                      .taken(from: $0, before: periodAfter($0)))
            }
        case .subjects: return choices.keywords.map { Facet($0, "Keyword", .keyword(name: $0)) }
        case .anniversary: return [Facet("On this day", "In every year", .timeOfYear(from: today, to: today))]
        case .home, .recent, .places, .people, .trips, .colours: return []
        }
    }
}

extension AlbumsModel {
    /// The ways in that a page offers. Those without a photo are left out.
    public func facets(of page: ExplorePage) async -> [Facet] {
        let (folium, today) = (folium, today())
        return await Task.detached {
            let choices = try? folium.ruleChoices()
            var months: [String] = []
            for day in (try? folium.libraryDays(filter: LibraryFilter())) ?? [] where !day.day.isEmpty {
                let month = String(day.day.prefix(7))
                if months.last != month { months.append(month) }
            }
            let nothing = RuleChoices(cameras: [], lenses: [], keywords: [], sources: [])
            return page.facets(choices ?? nothing, months: months, today: today).compactMap { facet in
                var facet = facet
                guard let count = try? folium.ruleCount(rule: facet.rule), count.photos > 0 else { return nil }
                facet.photos = count.photos
                let filter = LibraryFilter(rule: facet.rule)
                let first = try? folium.libraryPageInOrder(filter: filter, order: .rating, skip: 0, limit: 1).first
                facet.cover = first.flatMap { try? folium.thumbnail(capture: $0.capture) }.flatMap { $0 }
                return facet
            }
        }.value
    }
}
