import FoliumBindings
import Foundation

extension LibraryView {
    /// All photos, with filters that find exactly what a rule finds.
    public init(filtering rule: SmartRule, _ choices: RuleChoices) {
        self.init()
        filters = GridFilters(rule, choices)
    }
}

extension GridFilters {
    /// Each condition gets a filter of its own if there is one for all of them. Otherwise the
    /// rule stays whole, because conditions in one group must hold for the same file.
    init(_ rule: SmartRule, _ choices: RuleChoices) {
        self.init()
        let parts = if case .allOf(let rules) = rule { rules } else { [rule] }
        if parts.allSatisfy({ take($0, choices) }) { return }
        self = GridFilters()
        choose(Finding(page: .home, title: rule.summary(choices), rule: rule), on: .home)
    }

    private mutating func take(_ part: SmartRule, _ choices: RuleChoices) -> Bool {
        if format == nil, let known = PhotoFormat.allCases.first(where: { $0.rule == part }) {
            format = known
            return true
        }
        guard case .condition(let criterion) = part else { return false }
        switch criterion {
        case .camera(let name) where camera == nil: camera = name
        case .archived(wanted: true) where archive == nil: archive = .verified
        case .rating(let range) where stars == nil && range.high == nil:
            guard let low = range.low, let whole = Int(exactly: low), 1...5 ~= whole else { return false }
            stars = whole
        case .taken(let from, let before) where period == nil && !from.isEmpty && before == periodAfter(from):
            period = from
        case .keyword(let name) where finding(on: .subjects) == nil:
            choose(Finding(page: .subjects, title: name, rule: part), on: .subjects)
        case .colour(let colour) where finding(on: .colours) == nil: choose(Finding(page: .colours, title: colour.title, rule: part), on: .colours)
        case .place(let id) where finding(on: .places) == nil:
            // Without its name the rule stays whole.
            guard let place = choices.places.first(where: { $0.id == id }) else { return false }
            choose(.at(place), on: .places)
        case .position(wanted: false) where finding(on: .places) == nil: choose(.withoutPosition, on: .places)
        default: return false
        }
        return true
    }
}

extension SmartRule {
    /// The rule in one line, such as "RAW file · ISO 1600 or more".
    public func summary(_ choices: RuleChoices, locale: Locale = .current) -> String {
        func all(_ rules: [SmartRule], _ between: String) -> String {
            rules.map { rule in
                let text = rule.summary(choices, locale: locale)
                if case .condition = rule { return text }
                return rules.count > 1 ? "(\(text))" : text
            }.joined(separator: between)
        }
        return switch self {
        case .allOf(let rules): rules.isEmpty ? "All photos" : all(rules, " · ")
        case .anyOf(let rules): all(rules, " or ")
        case .noneOf(let rules): "none of: " + all(rules, ", ")
        case .condition(let criterion): criterion.phrase(choices, locale: locale)
        }
    }
}
