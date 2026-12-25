import FoliumKit
import SwiftUI

/// Suggestions. They stay here until the photographer saves or dismisses them.
struct ExploreScreen: View {
    let model: AlbumsModel
    let open: (Place) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Headline("Explore", "Suggestions from dates, lenses and exposures. Nothing is saved unless you say so.")
                if let discoveries = model.discoveries {
                    if discoveries.isEmpty {
                        Text("Nothing to suggest today. More photos make more suggestions.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(discoveries, id: \.key) { discovery in
                        DiscoveryCard(discovery: discovery, model: model, open: open)
                    }
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Looking")
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.explore() }
    }
}

struct DiscoveryCard: View {
    let discovery: DiscoveryInfo
    let model: AlbumsModel
    let open: (Place) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            covers
            VStack(alignment: .leading, spacing: 4) {
                Text(discovery.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(discovery.reason)
                RuleText(rule: discovery.rule, choices: model.choices).foregroundStyle(.secondary)
            }
            HStack {
                Button("Save as Smart Album") {
                    Task {
                        if let id = await model.save(discovery) { open(.album(id)) }
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("Show Photos") { open(.found(discovery.rule, discovery.title)) }
                Button("Change the Rule…") { model.startEditing(discovery) }
                Spacer()
                Button("Dismiss") { Task { await model.dismiss(discovery) } }
                    .help("It stays away unless many more photos fit it.")
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.sidebar, in: .rect(cornerRadius: 8))
    }

    private var covers: some View {
        HStack(spacing: 6) {
            ForEach(Array((model.covers[discovery.key] ?? []).enumerated()), id: \.offset) { _, picture in
                Rectangle()
                    .fill(.white.opacity(0.05))
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay {
                        if let image = NSImage(data: picture) {
                            Image(nsImage: image).resizable().scaledToFill()
                        }
                    }
                    .clipShape(.rect(cornerRadius: 4))
            }
        }
        .frame(maxHeight: 120, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// A rule in words, one line for each part.
struct RuleText: View {
    let rule: SmartRule
    let choices: RuleChoices

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(Self.lines(rule, 0, choices).enumerated()), id: \.offset) { _, line in
                Text(line.text).padding(.leading, CGFloat(line.level) * 14)
            }
        }
    }

    private struct Line {
        let level: Int
        let text: String
    }

    private static func lines(_ rule: SmartRule, _ level: Int, _ choices: RuleChoices) -> [Line] {
        func group(_ group: RuleGroup, _ rules: [SmartRule]) -> [Line] {
            [Line(level: level, text: "\(group.title):")] + rules.flatMap { lines($0, level + 1, choices) }
        }
        return switch rule {
        case .allOf(let rules): group(.allOf, rules)
        case .anyOf(let rules): group(.anyOf, rules)
        case .noneOf(let rules): group(.noneOf, rules)
        case .condition(let criterion): [Line(level: level, text: criterion.phrase(choices))]
        }
    }
}

