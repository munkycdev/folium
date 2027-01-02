import FoliumBindings
import Foundation

/// How the parts of a group count.
public enum RuleGroup: String, CaseIterable, Identifiable, Sendable {
    case allOf, anyOf, noneOf

    public var id: Self { self }
}

/// The kinds of condition that the editor offers, in this order.
public enum CriterionKind: String, CaseIterable, Identifiable, Sendable {
    case camera, lens, iso, aperture, focalLength, exposure
    case taken, timeOfYear, timeOfDay
    case place, placeNamed, position
    case rating, flagged, rejected, keyword
    case colour, kind, name, source, archived

    public var id: Self { self }
}

/// A rule while it is being written. Unlike a rule, it may be incomplete.
public struct RuleDraft: Identifiable, Equatable, Sendable {
    public private(set) var id = UUID()
    /// How its parts count, or nil if this is a condition.
    public var group: RuleGroup?
    public var parts: [RuleDraft] = []
    public var criterion: RuleCriterion

    public static func group(_ group: RuleGroup, _ parts: [RuleDraft]) -> RuleDraft {
        RuleDraft(group: group, parts: parts, criterion: .archived(wanted: true))
    }

    public static func condition(_ criterion: RuleCriterion) -> RuleDraft {
        RuleDraft(group: nil, criterion: criterion)
    }

    private init(group: RuleGroup?, parts: [RuleDraft] = [], criterion: RuleCriterion) {
        (self.group, self.parts, self.criterion) = (group, parts, criterion)
    }

    /// The editor always shows a group at the top.
    public init(editing rule: SmartRule) {
        let draft = Self.reading(rule)
        self = draft.group == nil ? .group(.allOf, [draft]) : draft
    }

    private static func reading(_ rule: SmartRule) -> RuleDraft {
        switch rule {
        case .allOf(let rules): .group(.allOf, rules.map(reading))
        case .anyOf(let rules): .group(.anyOf, rules.map(reading))
        case .noneOf(let rules): .group(.noneOf, rules.map(reading))
        case .condition(let criterion): .condition(criterion)
        }
    }

    public var rule: SmartRule {
        switch group {
        case .allOf: .allOf(rules: parts.map(\.rule))
        case .anyOf: .anyOf(rules: parts.map(\.rule))
        case .noneOf: .noneOf(rules: parts.map(\.rule))
        case nil: .condition(criterion: criterion)
        }
    }

    /// Takes a part out, wherever it is.
    public mutating func remove(_ id: UUID) {
        parts.removeAll { $0.id == id }
        for index in parts.indices { parts[index].remove(id) }
    }

    public static func == (a: RuleDraft, b: RuleDraft) -> Bool { a.rule == b.rule }
}

extension RuleCriterion {
    public var kind: CriterionKind {
        switch self {
        case .kind: .kind
        case .name: .name
        case .camera: .camera
        case .lens: .lens
        case .iso: .iso
        case .aperture: .aperture
        case .focalLength: .focalLength
        case .exposure: .exposure
        case .archived: .archived
        case .colour: .colour
        case .source: .source
        case .taken: .taken
        case .timeOfYear: .timeOfYear
        case .timeOfDay: .timeOfDay
        case .rating: .rating
        case .flagged: .flagged
        case .rejected: .rejected
        case .keyword: .keyword
        case .place: .place
        case .placeNamed: .placeNamed
        case .position: .position
        }
    }

    /// Where the editor starts when a kind of condition is picked.
    public static func starting(_ kind: CriterionKind, with choices: RuleChoices) -> RuleCriterion {
        switch kind {
        case .kind: .kind(kind: .raw)
        case .name: .name(text: "")
        case .camera: .camera(name: choices.cameras.first ?? "")
        case .lens: .lens(name: choices.lenses.first ?? "")
        case .iso: .iso(range: ValueRange(low: 1600, high: nil))
        case .aperture: .aperture(range: ValueRange(low: nil, high: 2.8))
        case .focalLength: .focalLength(range: ValueRange(low: 85, high: nil))
        case .exposure: .exposure(range: ValueRange(low: 1, high: nil))
        case .archived: .archived(wanted: false)
        case .colour: .colour(colour: .amber)
        case .source: .source(id: choices.sources.first?.id ?? "")
        case .taken: .taken(from: "", before: "")
        case .timeOfYear: .timeOfYear(from: DayOfYear(month: 6, day: 1), to: DayOfYear(month: 8, day: 31))
        case .timeOfDay: .timeOfDay(from: 21, to: 5)
        case .rating: .rating(range: ValueRange(low: 4, high: nil))
        case .flagged: .flagged(wanted: true)
        case .rejected: .rejected(wanted: false)
        case .keyword: .keyword(name: choices.keywords.first ?? "")
        case .place: .place(id: choices.places.first?.id ?? 0)
        case .placeNamed: .placeNamed(text: "")
        case .position: .position(wanted: false)
        }
    }

    /// The range of a condition about a number.
    public var range: ValueRange? {
        get {
            switch self {
            case .iso(let range), .aperture(let range), .focalLength(let range), .exposure(let range),
                 .rating(let range): range
            default: nil
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case .iso: self = .iso(range: newValue)
            case .aperture: self = .aperture(range: newValue)
            case .focalLength: self = .focalLength(range: newValue)
            case .exposure: self = .exposure(range: newValue)
            case .rating: self = .rating(range: newValue)
            default: break
            }
        }
    }
}
