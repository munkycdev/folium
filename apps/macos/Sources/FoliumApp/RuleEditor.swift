import FoliumKit
import SwiftUI

/// Writes the rule of a Smart Album.
struct RuleEditor: View {
    let model: AlbumsModel
    /// Shown for as long as the sheet needs to close.
    let last: AlbumsModel.Editing
    /// Called with the album that was saved.
    let saved: (Int64) -> Void

    /// Counted again when any of it changes.
    private struct Written: Equatable {
        let name: String
        let rule: SmartRule
    }

    private var editing: Binding<AlbumsModel.Editing> {
        Binding { model.editing ?? last } set: { if model.editing != nil { model.editing = $0 } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(editing.wrappedValue.album == nil ? "New Smart Album" : "Edit Smart Album")
                .font(.display(22))
                .accessibilityAddTraits(.isHeader)
            TextField("Name", text: editing.name).textFieldStyle(.roundedBorder)
            ScrollView {
                GroupEditor(draft: editing.draft, choices: model.choices, level: 1, remove: nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 220, maxHeight: 420)
            HStack {
                account(editing.wrappedValue)
                Spacer()
                Button("Cancel") { model.editing = nil }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    Task { if let id = await model.saveDraft() { saved(id) } }
                }
                .buttonStyle(.foliumPrimary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 640)
        .part("rule-editor")
        .background(Palette.inspector)
        .foregroundStyle(Palette.ivory)
        .font(.ui(13))
        .buttonStyle(.folium)
        .tint(Palette.sage)
        .task(id: Written(name: editing.wrappedValue.name, rule: editing.wrappedValue.draft.rule)) {
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { await model.countDraft() }
        }
    }

    @ViewBuilder private func account(_ editing: AlbumsModel.Editing) -> some View {
        if let problem = editing.problem {
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.copper)
        } else if let count = editing.count {
            Text(count.account).foregroundStyle(Palette.quiet).monospacedDigit()
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Counting")
        }
    }
}

/// A group of conditions, which may hold further groups.
struct GroupEditor: View {
    @Binding var draft: RuleDraft
    let choices: RuleChoices
    let level: Int
    let remove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Match", selection: group) {
                    ForEach(RuleGroup.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Text(group.wrappedValue.explanation).font(.caption).foregroundStyle(Palette.quiet)
                Spacer()
                if let remove { RemoveButton(title: "Remove Group", action: remove) }
            }
            ForEach($draft.parts) { $part in
                let id = part.id
                if part.group == nil {
                    ConditionEditor(criterion: $part.criterion, choices: choices) { draft.remove(id) }
                } else {
                    // A view cannot contain its own type without help.
                    AnyView(GroupEditor(draft: $part, choices: choices, level: level + 1) { draft.remove(id) })
                }
            }
            HStack {
                Button("Add Condition") {
                    draft.parts.append(.condition(.starting(.kind, with: choices)))
                }
                // The engine allows six levels, and the conditions are one of them.
                if level < 5 {
                    Button("Add Group") {
                        draft.parts.append(.group(.anyOf, [.condition(.starting(.kind, with: choices))]))
                    }
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(.white.opacity(0.04), in: .rect(cornerRadius: 8))
    }

    private var group: Binding<RuleGroup> {
        Binding { draft.group ?? .allOf } set: { draft.group = $0 }
    }
}

struct RemoveButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: "minus.circle", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .help(title)
    }
}

struct ConditionEditor: View {
    @Binding var criterion: RuleCriterion
    let choices: RuleChoices
    let remove: () -> Void

    var body: some View {
        HStack {
            Picker("Condition", selection: kind) {
                ForEach(CriterionKind.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
            value
            Spacer(minLength: 8)
            RemoveButton(title: "Remove Condition", action: remove)
        }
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
        case .flagged(let wanted):
            choice("Flag", wanted, [(true, "Flagged"), (false, "Not flagged")]) { .flagged(wanted: $0) }
        case .keyword(let name):
            choice("Keyword", name, known(choices.keywords, name)) { .keyword(name: $0) }
        case .source(let id):
            choice("Source", id, choices.sources.map { ($0.id, $0.label) }) { .source(id: $0) }
        case .taken(let from, let before):
            field("From, such as 2025-07-01", from) { .taken(from: $0, before: before) }
            field("Before, such as 2026", before) { .taken(from: from, before: $0) }
        case .timeOfYear(let from, let to):
            YearDayPicker(title: "From", day: Binding { from } set: { criterion = .timeOfYear(from: $0, to: to) })
            Text("to")
            YearDayPicker(title: "To", day: Binding { to } set: { criterion = .timeOfYear(from: from, to: $0) })
        case .timeOfDay(let from, let to):
            hours("From", from) { .timeOfDay(from: $0, to: to) }
            Text("to")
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
        Picker(title, selection: Binding { current } set: { criterion = make($0) }) {
            ForEach(values, id: \.0) { Text($0.1).tag($0.0) }
        }
        .labelsHidden()
    }

    private func field(
        _ prompt: String, _ current: String, _ make: @escaping (String) -> RuleCriterion
    ) -> some View {
        TextField(prompt, text: Binding { current } set: { criterion = make($0) })
            .textFieldStyle(.roundedBorder)
    }

    private func hours(
        _ title: String, _ current: UInt8, _ make: @escaping (UInt8) -> RuleCriterion
    ) -> some View {
        choice(title, current, (0..<24).map { (UInt8($0), String(format: "%02d:00", $0)) }, make).fixedSize()
    }
}

/// The two ends of a range. An empty field is an open end.
struct NumberRange: View {
    @Binding var range: ValueRange
    let unit: String

    var body: some View {
        HStack {
            NumberField(title: "At least", value: $range.low)
            Text("to")
            NumberField(title: "At most", value: $range.high)
            Text(unit).foregroundStyle(Palette.quiet)
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: 240)
    }
}

/// Takes effect with each key, so that Save never keeps an older number.
struct NumberField: View {
    let title: String
    @Binding var value: Double?
    @State private var text = ""

    var body: some View {
        TextField("Any", text: $text)
            .foregroundStyle((value ?? 0) < 0 ? Palette.copper : Palette.ivory)
            .accessibilityLabel(title)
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
            Picker("\(title) day", selection: $day.day) {
                ForEach(1..<32) { Text("\($0)").tag(UInt8($0)) }
            }
            Picker("\(title) month", selection: $day.month) {
                ForEach(1..<13) { Text(Calendar.current.shortMonthSymbols[$0 - 1]).tag(UInt8($0)) }
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}
