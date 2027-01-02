import FoliumKit
import SwiftUI

/// Writes the rule of a Smart Album.
struct RuleEditor: View {
    let model: AlbumsModel
    /// Shown for as long as the dialog needs to close.
    let last: AlbumsModel.Editing
    /// How high it may be.
    let limit: CGFloat
    /// Called with the album that was saved.
    let saved: (Int64) -> Void
    @State private var height: CGFloat?

    /// What is above and below the rule, which scrolls between them.
    private static let around: CGFloat = 255.8

    /// Counted again when any of it changes.
    private struct Written: Equatable {
        let name: String
        let rule: SmartRule
    }

    private var editing: Binding<AlbumsModel.Editing> {
        Binding { model.editing ?? last } set: { if model.editing != nil { model.editing = $0 } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: "Private library",
                       title: editing.wrappedValue.album == nil ? "New smart album" : "Edit smart album", close: close)
            Field(name: "Name", prompt: "Album name", text: editing.name, part: "rule-name", done: save)
                .padding(.top, 16)
            ScrollView {
                GroupEditor(draft: editing.draft, choices: model.choices, level: 1, part: "rule", remove: nil)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height ?? 484, limit - Self.around))
            .padding(.top, 16)
            HStack(spacing: 9) {
                account(editing.wrappedValue).font(.ui(12))
                Spacer()
                Button("Cancel", action: close).buttonStyle(.folium).part("rule-cancel")
                Button(action: save) { Signed("Save smart album", .star) }.buttonStyle(.foliumPrimary).part("rule-save")
            }
            .frame(height: 34)
            .padding(.top, 20)
        }
        .padding(25)
        .task(id: Written(name: editing.wrappedValue.name, rule: editing.wrappedValue.draft.rule)) {
            // Waits for a pause in typing.
            await Parts.whileUnderway {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled { await model.countDraft() }
            }
        }
    }

    private func close() { model.editing = nil }

    private func save() {
        Task { if let id = await model.saveDraft() { saved(id) } }
    }

    @ViewBuilder private func account(_ editing: AlbumsModel.Editing) -> some View {
        if let problem = editing.problem {
            Text(problem).foregroundStyle(Palette.copper).lineLimit(2).part("rule-problem")
        } else if let count = editing.count {
            Text(count.account).foregroundStyle(Palette.quiet).monospacedDigit().part("rule-count")
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Counting").part("rule-count")
        }
    }
}

/// A group of conditions, which may hold further groups.
struct GroupEditor: View {
    @Binding var draft: RuleDraft
    let choices: RuleChoices
    let level: Int
    /// What it is called for the checks. Each part of it adds its number.
    let part: String
    let remove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 0) { ForEach(RuleGroup.allCases) { choice($0) } }
                    .padding(3)
                    .background(Color(0x111512), in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.063)) }
                Text(group.explanation).font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(2)
                Spacer(minLength: 0)
                if let remove { IconButton(name: "Remove group", sign: .close, size: 13, action: remove).part(part + "-remove") }
            }
            .frame(height: 34)
            ForEach(Array($draft.parts.enumerated()), id: \.element.id) { index, $item in
                let (id, name) = (item.id, "\(part)-\(index)")
                if item.group == nil {
                    ConditionEditor(criterion: $item.criterion, choices: choices, part: name) { draft.remove(id) }
                } else {
                    // A view cannot contain its own type without help.
                    AnyView(GroupEditor(draft: $item, choices: choices, level: level + 1, part: name) { draft.remove(id) })
                }
            }
            HStack(spacing: 4) {
                QuietButton("Add condition", .plus) {
                    draft.parts.append(.condition(.starting(.kind, with: choices)))
                }
                .part(part + "-add")
                // The engine allows six levels, and the conditions are one of them.
                if level < 5 {
                    QuietButton("Add group", .plus) {
                        draft.parts.append(.group(.anyOf, [.condition(.starting(.kind, with: choices))]))
                    }
                    .part(part + "-add-group")
                }
            }
        }
        .padding(12)
        // A group inside a group is a little lighter, so that its end can be seen.
        .background(level == 1 ? Palette.well : .white.opacity(0.035), in: .rect(cornerRadius: 7))
        .overlay { if level > 1 { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.063)) } }
        .part(part)
    }

    private var group: RuleGroup { draft.group ?? .allOf }

    private func choice(_ other: RuleGroup) -> some View {
        let isOn = other == group
        return Button { draft.group = other } label: {
            Text(other.short)
                .font(.ui(12, .medium))
                .foregroundStyle(isOn ? Palette.ivory : Palette.quiet)
                .frame(width: 52, height: 28)
                .background(isOn ? Color(0x393F3A) : .clear, in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(other.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .part("\(part)-\(other.short.lowercased())")
    }
}

struct ConditionEditor: View {
    @Binding var criterion: RuleCriterion
    let choices: RuleChoices
    let part: String
    let remove: () -> Void
    @Environment(\.home) private var home

    var body: some View {
        HStack(spacing: 8) {
            Choice(title: "Condition", selection: kind, values: CriterionKind.allCases.filter { !home.isFolder || $0 != .archived && $0 != .source }.map { ($0, $0.title) })
                .frame(width: 150)
                .part(part + "-kind")
            value
            Spacer(minLength: 0)
            IconButton(name: "Remove condition", sign: .close, size: 13, action: remove).part(part + "-remove")
        }
        .frame(height: 34)
        .part(part)
    }

    private var kind: Binding<CriterionKind> {
        Binding { criterion.kind } set: { new in
            if new != criterion.kind { criterion = .starting(new, with: choices) }
        }
    }

    @ViewBuilder private var value: some View {
        switch criterion {
        case .kind(let kind):
            choice("Kind", kind, [(.raw, "RAW"), (.image, "Finished image"), (.video, "Video")]) { .kind(kind: $0) }
        case .name(let text):
            field("Text", text) { .name(text: $0) }
        case .camera(let name):
            choice("Camera", name, known(choices.cameras, name)) { .camera(name: $0) }
        case .lens(let name):
            choice("Lens", name, known(choices.lenses, name)) { .lens(name: $0) }
        case .iso, .aperture, .focalLength, .exposure, .rating:
            NumberRange(range: Binding { criterion.range ?? ValueRange(low: nil, high: nil) } set: {
                criterion.range = $0
            }, unit: unit)
        case .archived(let wanted):
            choice("Archive", wanted, [(true, "Verified on the archive"), (false, "Not on the archive")]) {
                .archived(wanted: $0)
            }
        case .colour(let colour):
            choice("Colour", colour, PhotoColour.all.map { ($0, $0.title) }) { .colour(colour: $0) }.part(part + "-value")
        case .flagged(let wanted):
            choice("Flag", wanted, [(true, "Flagged"), (false, "Not flagged")]) { .flagged(wanted: $0) }
        case .rejected(let wanted):
            choice("Rejection", wanted, [(true, "Rejected"), (false, "Not rejected")]) { .rejected(wanted: $0) }
        case .keyword(let name):
            choice("Keyword", name, known(choices.keywords, name)) { .keyword(name: $0) }
        case .place(let id):
            choice("Place", id, choices.places.map { ($0.id, $0.fullTitle) }) { .place(id: $0) }
        case .placeNamed(let text):
            field("Such as Washington", text) { .placeNamed(text: $0) }
        case .position(let wanted):
            choice("GPS", wanted, [(true, "With GPS"), (false, "Without GPS")]) { .position(wanted: $0) }
        case .source(let id):
            choice("Source", id, choices.sources.map { ($0.id, $0.label) }) { .source(id: $0) }
        case .taken(let from, let before):
            field("From, such as 2025-07-01", from) { .taken(from: $0, before: before) }
            field("Before, such as 2026", before) { .taken(from: from, before: $0) }
        case .timeOfYear(let from, let to):
            YearDayPicker(title: "From", day: Binding { from } set: { criterion = .timeOfYear(from: $0, to: to) })
            Text("to").foregroundStyle(Palette.quiet)
            YearDayPicker(title: "To", day: Binding { to } set: { criterion = .timeOfYear(from: from, to: $0) })
        case .timeOfDay(let from, let to):
            hours("From", from) { .timeOfDay(from: $0, to: to) }
            Text("to").foregroundStyle(Palette.quiet)
            hours("To", to) { .timeOfDay(from: from, to: $0) }
        }
    }

    private var unit: String {
        switch criterion {
        case .aperture: "ƒ"
        case .focalLength: "mm"
        case .exposure: "s"
        case .rating: "★"
        default: ""
        }
    }

    /// Keeps a name that no file has any more.
    private func known(_ names: [String], _ current: String) -> [(String, String)] {
        (names.contains(current) ? names : [current] + names).map { ($0, $0) }
    }

    private func choice<Value: Hashable>(
        _ title: String, _ current: Value, _ values: [(Value, String)],
        _ make: @escaping (Value) -> RuleCriterion
    ) -> some View {
        Choice(title: title, selection: Binding { current } set: { criterion = make($0) }, values: values)
    }

    private func field(
        _ prompt: String, _ current: String, _ make: @escaping (String) -> RuleCriterion
    ) -> some View {
        Entry(title: prompt, prompt: prompt, text: Binding { current } set: { criterion = make($0) })
    }

    private func hours(
        _ title: String, _ current: UInt8, _ make: @escaping (UInt8) -> RuleCriterion
    ) -> some View {
        choice(title, current, (0..<24).map { (UInt8($0), String(format: "%02d:00", $0)) }, make).frame(width: 84)
    }
}

/// One of several values, in a menu.
private struct Choice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [(Value, String)]

    private var chosen: String { values.first { $0.0 == selection }?.1 ?? "" }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { ForEach(values, id: \.0) { Text($0.1).tag($0.0) } }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(chosen).font(.ui(13)).lineLimit(1)
                Spacer(minLength: 0)
                Icon(.open, 12).foregroundStyle(Palette.quiet)
            }
            .modifier(Box())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(chosen)
    }
}

/// A short text beside other things.
private struct Entry: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var isWrong = false
    @FocusState private var isTyping: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(verbatim: ""))
            .textFieldStyle(.plain)
            .font(.ui(13))
            .foregroundStyle(isWrong ? Palette.copper : Palette.ivory)
            .hint(prompt, isShown: text.isEmpty, Color(0x8A968D), 13)
            .focused($isTyping)
            .modifier(Box())
            .overlay {
                if isTyping { RoundedRectangle(cornerRadius: 8).stroke(Palette.copper, lineWidth: 2).padding(-2) }
            }
            .accessibilityLabel(title)
    }
}

/// What a value of a condition stands in. It looks like the field for the name.
private struct Box: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(Color(0x151A17), in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.133)) }
            .contentShape(.rect)
    }
}

/// The two ends of a range. An empty field is an open end.
struct NumberRange: View {
    @Binding var range: ValueRange
    let unit: String

    var body: some View {
        HStack(spacing: 8) {
            NumberField(title: "At least", value: $range.low)
            Text("to").foregroundStyle(Palette.quiet)
            NumberField(title: "At most", value: $range.high)
            Text(unit).foregroundStyle(Palette.quiet)
        }
        .frame(maxWidth: 240)
    }
}

/// Takes effect with each key, so that Save never keeps an older number.
struct NumberField: View {
    let title: String
    @Binding var value: Double?
    @State private var text = ""

    var body: some View {
        Entry(title: title, prompt: "Any", text: $text, isWrong: (value ?? 0) < 0)
            .onAppear { text = TypedNumber.text(value) }
            .onChange(of: text) { _, new in
                // What a field shows is rounded. Only typing changes the rule.
                if new != TypedNumber.text(value) { value = TypedNumber.value(new) }
            }
    }
}

struct YearDayPicker: View {
    let title: String
    @Binding var day: DayOfYear

    var body: some View {
        HStack(spacing: 4) {
            Choice(title: "\(title) day", selection: $day.day, values: (1..<32).map { (UInt8($0), "\($0)") })
                .frame(width: 56)
            Choice(title: "\(title) month", selection: $day.month,
                   values: (1..<13).map { (UInt8($0), Calendar.current.shortMonthSymbols[$0 - 1]) })
                .frame(width: 70)
        }
    }
}
