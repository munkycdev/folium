import FoliumBindings
import Foundation

/// One mark on the timeline. It covers an hour, a day, a month or a year,
/// depending on how much there is to show.
public struct DateMark: Identifiable, Equatable, Sendable {
    /// `2026-12-20T09`, `2026-12-20`, `2026-12`, `2026`, or empty for no known date.
    public let period: String
    /// Position in the grid of its first photo.
    public let index: Int
    public var captures: Int
    public var videos: Int
    public var flagged: Int
    public var id: String { period }

    public init(period: String, index: Int, captures: Int, videos: Int, flagged: Int = 0) {
        (self.period, self.index, self.captures) = (period, index, captures)
        (self.videos, self.flagged) = (videos, flagged)
    }
}

/// Where the marks are on the timeline, and which photo is meant by a height. Every
/// mark gets the same room, so that a quiet day can be hit as well as a busy one.
public struct Timeline: Equatable, Sendable {
    public let marks: [DateMark]
    public let total: Int
    public let height: Double

    /// The least room a mark needs for its date and a line.
    static let room = 32.0
    /// A line and the gap below it.
    static let line = 4.0

    public init(marks: [DateMark], total: Int, height: Double) {
        (self.marks, self.total, self.height) = (marks, total, height)
    }

    /// Hours for one day, days when they fit, otherwise months, otherwise years. With a period only what is in
    /// it, and always finer than the period itself.
    public static func marks(_ days: [LibraryDay], hours: [LibraryDay] = [], in period: String = "", fitting limit: Int) -> [DateMark] {
        let parts = hours.isEmpty ? days : hours
        guard let first = parts.firstIndex(where: { $0.day.hasPrefix(period) }) else { return [] }
        let start = parts[..<first].reduce(0) { $0 + Int($1.captures) }
        let inside = parts[first...].filter { $0.day.hasPrefix(period) }
        if !hours.isEmpty { return group(inside, by: 13, from: start) }
        let lengths = [10, 7, 4].filter { $0 > period.count }
        let fitting = lengths.lazy.map { group(inside, by: $0, from: start) }.first { $0.count <= limit }
        return fitting ?? group(inside, by: lengths.last ?? 10, from: start)
    }

    private static func group(_ days: [LibraryDay], by length: Int, from start: Int) -> [DateMark] {
        var (marks, start): ([DateMark], Int) = ([], start)
        for day in days {
            let period = String(day.day.prefix(length))
            if marks.last?.period == period {
                marks[marks.count - 1].captures += Int(day.captures)
                marks[marks.count - 1].videos += Int(day.videos)
                marks[marks.count - 1].flagged += Int(day.flagged)
            } else {
                marks.append(DateMark(period: period, index: start, captures: Int(day.captures),
                                      videos: Int(day.videos), flagged: Int(day.flagged)))
            }
            start += Int(day.captures)
        }
        return marks
    }

    public var share: Double { marks.isEmpty ? 0 : height / Double(marks.count) }

    /// The mark at a height, and how far into it.
    private func place(at y: Double) -> (Int, Double)? {
        guard !marks.isEmpty, height > 0 else { return nil }
        let at = min(max(y / share, 0), Double(marks.count) - 0.0001)
        return (Int(at), at - at.rounded(.down))
    }

    public func mark(at y: Double) -> DateMark? { place(at: y).map { marks[$0.0] } }

    /// The photo at a height.
    public func index(at y: Double) -> Int? {
        guard let (mark, within) = place(at: y) else { return nil }
        return min(marks[mark].index + Int(within * Double(marks[mark].captures)), max(total - 1, 0))
    }

    /// The year of a mark, where it is another than that of the mark before. The first mark
    /// follows the year that stands above the timeline.
    public func newYear(at index: Int, below head: String) -> String? {
        let period = marks[index].period
        // A mark of a whole year says it itself.
        guard period.count > 4 else { return nil }
        let before = index > 0 ? marks[index - 1].period : head
        return before.prefix(4) == period.prefix(4) ? nil : String(period.prefix(4))
    }

    /// The middle of the room that a mark has.
    public func middle(of mark: DateMark) -> Double {
        (Double(marks.firstIndex(of: mark) ?? 0) + 0.5) * share
    }

    /// One line for each photo, as far as they fit.
    public func lines(of mark: DateMark) -> Int {
        max(1, min(mark.captures, Int((share - 28) / Self.line)))
    }
}
