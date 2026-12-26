import FoliumBindings
import Foundation

/// A day of the year with photos, for "On this day".
public struct Anniversary: Equatable, Sendable {
    public let day: DayOfYear
    /// The first year first.
    public let years: [String]

    public init(day: DayOfYear, years: [String]) { (self.day, self.years) = (day, years) }

    /// "Taken in 2024 and 2025".
    public func detail(locale: Locale = .current) -> String {
        years.count > 4
            ? "Taken in \(years.count) years, first in \(years[0])"
            : "Taken in " + years.formatted(.list(type: .and).locale(locale))
    }

    /// What it shows once it is chosen.
    public var finding: Finding { Finding(page: .anniversary, title: day.title(), rule: Self.rule(day)) }

    static func rule(_ day: DayOfYear) -> SmartRule { .condition(criterion: .timeOfYear(from: day, to: day)) }

    /// The day that was chosen, also when no photo is left on it.
    public static func day(of finding: Finding?) -> DayOfYear? {
        if case .condition(.timeOfYear(let from, let to)) = finding?.rule, from == to { from } else { nil }
    }

    /// The days with photos, from January on. `days` are written as `2025-10-08`.
    static func all(in days: [String]) -> [Anniversary] {
        var years: [DayOfYear: Set<String>] = [:]
        for day in days {
            let parts = day.split(separator: "-")
            guard parts.count == 3, let month = UInt8(parts[1]), let number = UInt8(parts[2]) else { continue }
            years[DayOfYear(month: month, day: number), default: []].insert(String(parts[0]))
        }
        return years.map { Anniversary(day: $0.key, years: $0.value.sorted()) }.sorted { $0.day.comes(before: $1.day) }
    }

    /// The next or the last day with photos, over New Year too.
    public static func neighbour(of day: DayOfYear, in all: [Anniversary], forward: Bool) -> Anniversary? {
        let others = all.filter { $0.day != day }
        return forward
            ? others.first { day.comes(before: $0.day) } ?? others.first
            : others.last { $0.day.comes(before: day) } ?? others.last
    }
}

extension DayOfYear {
    fileprivate func comes(before other: DayOfYear) -> Bool { (month, day) < (other.month, other.day) }
}

extension AlbumsModel {
    /// The days of the year with photos, within what the other filters leave.
    public func anniversaries(in view: LibraryView) async -> [Anniversary] {
        var view = view
        view.filters.choose(nil, on: .anniversary)
        let (folium, filter) = (folium, view.filter)
        return await Task.detached {
            Anniversary.all(in: ((try? folium.libraryDays(filter: filter)) ?? []).map(\.day))
        }.value
    }

    public var thisDay: DayOfYear { today() }
}
