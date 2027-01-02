import FoliumBindings
import Foundation

private func number(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
}

/// What a person types for a value, and what a field shows. A decimal comma and a
/// fraction such as 1/250 are understood.
public enum TypedNumber {
    /// Nil for an empty field. Text that is no number becomes a value that no
    /// rule accepts, so it cannot be saved by mistake.
    public static func value(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map { Double($0) }
        switch parts.count {
        case 1: return parts[0] ?? -1
        case 2:
            guard let above = parts[0], let below = parts[1], below > 0 else { return -1 }
            return above / below
        default: return -1
        }
    }

    public static func text(_ value: Double?) -> String {
        guard let value, value >= 0 else { return "" }
        return value > 0 && value < 0.3 ? "1/\(Int((1 / value).rounded()))" : number(value)
    }
}

/// "1/250 s" or "8 s".
private func seconds(_ value: Double) -> String {
    "\(TypedNumber.text(value)) s"
}

private func hour(_ hour: UInt8) -> String {
    String(format: "%02d:00", Int(hour))
}

extension DayOfYear {
    /// "20 December" in the order of the language.
    public func title(locale: Locale = .current) -> String {
        // A leap year, so that every day exists.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(year: 2024, month: Int(month), day: Int(day)))
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).month(.wide).day()
        return date?.formatted(style) ?? "\(month)-\(day)"
    }
}

/// Whether the second date is the day after the first.
private func isNextDay(_ from: String, _ before: String) -> Bool {
    guard from.count == 10, before.count == 10 else { return false }
    let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
    guard let from = try? style.parse(from), let before = try? style.parse(before) else { return false }
    return before.timeIntervalSince(from) == 86_400
}

private func moment(_ text: String, _ locale: Locale) -> String {
    let day = DateMark(period: String(text.prefix(10)), index: 0, captures: 0, videos: 0).title(locale: locale)
    return text.count > 10 ? "\(day), \(text.dropFirst(11))" : day
}

extension ValueRange {
    fileprivate func phrase(_ unit: (Double) -> String) -> String {
        switch (low, high) {
        case (let low?, let high?): low == high ? unit(low) : "\(unit(low)) to \(unit(high))"
        case (let low?, nil): "\(unit(low)) or more"
        case (nil, let high?): "\(unit(high)) or less"
        case (nil, nil): "any value"
        }
    }
}

extension RuleCriterion {
    /// The condition in words, such as "ISO 1600 or more".
    public func phrase(_ choices: RuleChoices = .none,
                       locale: Locale = .current) -> String {
        switch self {
        case .kind(let kind):
            switch kind {
            case .raw: "RAW file"
            case .image: "Finished image, such as a JPEG"
            case .video: "Video"
            }
        case .name(let text): "Name or folder contains “\(text)”"
        case .camera(let name): "Camera is \(name)"
        case .lens(let name): "Lens is \(name)"
        case .iso(let range): "ISO \(range.phrase(number))"
        case .aperture(let range): "Aperture \(range.phrase { "ƒ/\(number($0))" })"
        case .focalLength(let range): "Focal length \(range.phrase { "\(number($0)) mm" })"
        case .exposure(let range): "Exposure \(range.phrase(seconds))"
        case .archived(let wanted): wanted ? "Verified on the archive" : "Not on the archive"
        case .colour(let colour): "Colour is \(colour.title)"
        case .source(let id): "Seen in \(choices.sources.first { $0.id == id }?.label ?? id)"
        case .taken(let from, let before):
            switch (from.isEmpty, before.isEmpty) {
            case (false, false) where isNextDay(from, before): "Taken on \(moment(from, locale))"
            case (false, false): "Taken from \(moment(from, locale)) until before \(moment(before, locale))"
            case (false, true): "Taken from \(moment(from, locale)) on"
            case (true, false): "Taken before \(moment(before, locale))"
            case (true, true): "Taken at any time"
            }
        case .timeOfYear(let from, let to): "Taken from \(from.title(locale: locale)) to \(to.title(locale: locale)), any year"
        case .timeOfDay(let from, let to): "Taken between \(hour(from)) and \(hour(to))"
        case .rating(let range):
            range.high == 0 ? "Unrated" : "Rated \(range.phrase { "\(number($0))★" })"
        case .flagged(let wanted): wanted ? "Flagged" : "Not flagged"
        case .rejected(let wanted): wanted ? "Rejected" : "Not rejected"
        case .keyword(let name): "Keyword is “\(name)”"
        case .place(let id): "Taken at \(choices.places.first { $0.id == id }?.title ?? "a place that Folium does not know")"
        case .placeNamed(let text):
            text.last == "*" && !text.contains(" ")
                ? "Place, region or country begins with “\(text.dropLast())”" : "Place, region or country is “\(text)”"
        case .position(let wanted): wanted ? "With GPS" : "Without GPS"
        }
    }
}

extension RuleChoices {
    /// What there is before the library was asked.
    public static let none = RuleChoices(cameras: [], lenses: [], keywords: [], sources: [], places: [])
}

extension RuleGroup {
    public var title: String {
        switch self {
        case .allOf: "All of these"
        case .anyOf: "Any of these"
        case .noneOf: "None of these"
        }
    }

    /// The same in one word, where all three stand side by side.
    public var short: String {
        switch self {
        case .allOf: "All"
        case .anyOf: "Any"
        case .noneOf: "None"
        }
    }

    /// What the photographer might not expect.
    public var explanation: String {
        switch self {
        case .allOf: "One file of the photo has to meet every condition about files."
        case .anyOf: "One is enough."
        case .noneOf: "No file of the photo may meet any of them."
        }
    }
}

extension CriterionKind {
    public var title: String {
        switch self {
        case .camera: "Camera"
        case .lens: "Lens"
        case .iso: "ISO"
        case .aperture: "Aperture"
        case .focalLength: "Focal length"
        case .exposure: "Exposure time"
        case .taken: "Date"
        case .timeOfYear: "Time of year"
        case .timeOfDay: "Time of day"
        case .kind: "Kind of file"
        case .name: "Name or folder"
        case .source: "Card or source"
        case .archived: "Archive"
        case .colour: "Colour"
        case .rating: "Rating"
        case .flagged: "Flag"
        case .rejected: "Rejection"
        case .keyword: "Keyword"
        case .place: "Place"
        case .placeNamed: "Region or country"
        case .position: "GPS"
        }
    }
}

extension DiscoveryInfo {
    /// Also the name it is saved under. The photographer can change that.
    public var title: String { title(locale: .current) }

    public func title(locale: Locale) -> String {
        switch theme {
        case .timeOfYear(let day, _): "Around \(day.title(locale: locale))"
        case .fullDay(let day): moment(day, locale)
        case .lens(let name, _): "With the \(name)"
        case .longExposures: "Long exposures"
        }
    }

    /// Why it is suggested.
    public var reason: String {
        let photos = counted(Int(photos), "photo")
        return switch theme {
        case .timeOfYear(_, let years): "\(photos) from this week in \(counted(Int(years), "year"))."
        case .fullDay: "\(photos), far more than on most days."
        case .lens(_, let years): "\(photos) over \(counted(Int(years), "year"))."
        case .longExposures: "\(photos) of one second or longer."
        }
    }
}

extension PhotoCount {
    /// "12 photos", and what could not be decided.
    public var account: String {
        let found = counted(Int(photos), "photo")
        return undecided == 0 ? found : "\(found). \(counted(Int(undecided), "more", "more")) cannot be decided."
    }
}

extension RuleReason {
    /// "Camera is X-T5: yes (DSCF1.RAF)".
    public func account(_ choices: RuleChoices) -> String {
        let said = switch answer {
        case .yes: "yes"
        case .no: "no"
        case .unknown: "not known"
        }
        return "\(criterion.phrase(choices)): \(said)" + (file.map { " (\($0))" } ?? "")
    }

    /// Whether this condition speaks for the photo.
    public var helps: Bool { answer == (wanted ? .yes : .no) }
}

extension Belonging {
    public var headline: String {
        switch (choice, byRule) {
        case (.include, _): "You always include this photo."
        case (.exclude, _): "You keep this photo out."
        case (.unsaid, .yes): "It matches the rule."
        case (.unsaid, .no): "It does not match the rule."
        case (.unsaid, .unknown): "The rule cannot decide, because the files do not say enough."
        }
    }
}
