import FoliumKit
import SwiftUI

/// Ways into the library that do not start from a folder. Nothing here changes it.
struct ExploreScreen: View {
    let models: Models
    @State private var facets: [Facet]?

    private var page: ExplorePage { models.navigator.page }
    private var albums: AlbumsModel { models.albums }

    /// Asked again when any of this changes.
    private struct Question: Equatable {
        let page: ExplorePage
        let revision: UInt64?
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let missing = page.missing {
                    ContentUnavailableView("\(page.title) is not ready", systemImage: page.symbol,
                                           description: Text(missing))
                        .frame(maxWidth: .infinity, minHeight: 480)
                } else if page == .home {
                    home
                } else {
                    tiles
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .part("explore-page")
        .task(id: Question(page: page, revision: albums.revision)) {
            if page == .home {
                await albums.explore()
            } else {
                facets = await albums.facets(of: page)
            }
        }
        .onChange(of: page) { facets = nil }
    }

    // MARK: Suggestions

    @ViewBuilder private var home: some View {
        if let discoveries = albums.discoveries {
            if let first = discoveries.first {
                Feature(discovery: first, models: models)
                Text("Suggested albums").font(.ui(17, .semibold)).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Self.columns, spacing: 20) {
                    ForEach(discoveries.dropFirst(), id: \.key) { DiscoveryCard(discovery: $0, models: models) }
                }
            } else {
                nothing("Nothing to suggest today", "More photos make more suggestions.")
            }
        } else {
            looking
        }
    }

    private static let columns = [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 13)]

    // MARK: Ways in

    @ViewBuilder private var tiles: some View {
        if let facets {
            if facets.isEmpty {
                nothing("Nothing here yet", page == .subjects
                    ? "Subjects are your keywords. Add one with Tag in the Catalog."
                    : "No photo in the library says enough for this page.")
            }
            LazyVGrid(columns: Self.columns, spacing: 20) {
                ForEach(facets) { facet in
                    Button { Task { await models.navigator.show(.rule(facet.rule, facet.title)) } } label: {
                        CoverTile(cover: facet.cover, title: facet.title, detail: facet.detail, count: facet.photos)
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            looking
        }
    }

    private var looking: some View {
        ProgressView().controlSize(.small).accessibilityLabel("Looking").frame(maxWidth: .infinity, minHeight: 300)
    }

    private func nothing(_ title: String, _ detail: String) -> some View {
        ContentUnavailableView(title, systemImage: page.symbol, description: Text(detail))
            .frame(maxWidth: .infinity, minHeight: 480)
    }
}

/// A wide picture with a name and a number below it.
struct CoverTile: View {
    let cover: Data?
    let title: String
    let detail: String
    let count: UInt32

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picture(data: cover).frame(height: 151).clipShape(.rect(cornerRadius: 8)).padding(.bottom, 6)
            HStack {
                Text(title).font(.ui(14, .medium)).lineLimit(1)
                Spacer()
                Text(count.formatted()).font(.ui(12.5)).foregroundStyle(Palette.quiet).monospacedDigit()
            }
            .padding(.horizontal, 4)
            if !detail.isEmpty {
                Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).padding(.horizontal, 4)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(counted(Int(count), "photo"))
        .accessibilityAddTraits(.isButton)
    }
}

/// The first suggestion, across the page.
private struct Feature: View {
    let discovery: DiscoveryInfo
    let models: Models

    var body: some View {
        Picture(data: models.albums.covers[discovery.key]?.first)
            .frame(height: 267)
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 9) {
                    Label("SUGGESTED", systemImage: "sparkles").font(.ui(11, .bold)).kerning(1.2)
                    Text(discovery.title).font(.display(44)).lineLimit(1).minimumScaleFactor(0.5)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 14) {
                        Text(discovery.reason).font(.ui(13))
                        Spacer()
                        SuggestionButtons(discovery: discovery, models: models)
                    }
                }
                .foregroundStyle(.white)
                .padding(28)
            }
            .clipShape(.rect(cornerRadius: 10))
    }
}

struct DiscoveryCard: View {
    let discovery: DiscoveryInfo
    let models: Models

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Task { await models.navigator.show(.rule(discovery.rule, discovery.title)) } } label: {
                CoverTile(cover: models.albums.covers[discovery.key]?.first, title: discovery.title,
                          detail: discovery.reason, count: discovery.photos)
            }
            .buttonStyle(.plain)
            .help(RuleText.text(discovery.rule, models.albums.choices))
            SuggestionButtons(discovery: discovery, models: models).padding(.horizontal, 4)
        }
    }
}

/// What can be done with a suggestion. Nothing is saved without a click.
private struct SuggestionButtons: View {
    let discovery: DiscoveryInfo
    let models: Models

    var body: some View {
        HStack(spacing: 14) {
            Button("Show photos") { Task { await models.navigator.show(.rule(discovery.rule, discovery.title)) } }
            Button("Save as Smart Album") {
                Task {
                    if let id = await models.albums.save(discovery) { await models.navigator.show(.album(id)) }
                }
            }
            Button("Change the rule…") { models.albums.startEditing(discovery) }
            Button("Dismiss") { Task { await models.albums.dismiss(discovery) } }
                .help("It stays away unless many more photos fit it.")
        }
        .buttonStyle(.plain)
        .font(.ui(12))
        .foregroundStyle(Palette.soft)
        .lineLimit(1)
    }
}

/// A rule in words, one line for each part.
enum RuleText {
    static func text(_ rule: SmartRule, _ choices: RuleChoices) -> String {
        lines(rule, 0, choices).joined(separator: "\n")
    }

    private static func lines(_ rule: SmartRule, _ level: Int, _ choices: RuleChoices) -> [String] {
        let margin = String(repeating: "    ", count: level)
        func group(_ group: RuleGroup, _ rules: [SmartRule]) -> [String] {
            ["\(margin)\(group.title):"] + rules.flatMap { lines($0, level + 1, choices) }
        }
        return switch rule {
        case .allOf(let rules): group(.allOf, rules)
        case .anyOf(let rules): group(.anyOf, rules)
        case .noneOf(let rules): group(.noneOf, rules)
        case .condition(let criterion): [margin + criterion.phrase(choices)]
        }
    }
}
