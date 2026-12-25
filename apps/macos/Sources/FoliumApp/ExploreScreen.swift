import FoliumKit
import SwiftUI

/// Ways into the library that do not start from a folder. A choice narrows the
/// photos below, and choices from several pages add up. Nothing is saved without a click.
struct ExploreScreen: View {
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        PhotoDesk(models: models, asking: $asking) { ExploreHead(models: models) }
    }
}

/// The page of Explore above the photos.
private struct ExploreHead: View {
    let models: Models
    @State private var facets: [Facet]?
    @State private var featured = 0

    private var page: ExplorePage { models.navigator.page }
    private var albums: AlbumsModel { models.albums }
    private var library: LibraryModel { models.library }
    private var chosen: Finding? { library.view.filters.finding(on: page) }

    /// Asked again when any of this changes.
    private struct Question: Equatable {
        let page: ExplorePage
        let view: LibraryView
        let revision: UInt64?
    }

    var body: some View {
        Group {
            if let missing = page.missing {
                note("\(page.title) is not ready", missing)
            } else if page == .home {
                home
            } else {
                tiles
            }
        }
        .task(id: Question(page: page, view: library.view, revision: albums.revision)) {
            if page == .home {
                await albums.explore()
            } else if page.missing == nil {
                facets = await albums.facets(of: page, in: library.view)
            }
        }
        .onChange(of: page) { facets = nil }
    }

    private func choose(_ title: String, _ rule: SmartRule) {
        let finding = chosen?.title == title ? nil : Finding(page: page, title: title, rule: rule)
        Task { await library.narrow { $0.filters.choose(finding, on: page) } }
    }

    // MARK: Suggestions

    @ViewBuilder private var home: some View {
        if let discoveries = albums.discoveries {
            if discoveries.isEmpty {
                note("Nothing to suggest today", "More photos make more suggestions.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    feature(discoveries[featured % discoveries.count], of: discoveries.count)
                    HStack {
                        Text("Suggested albums").font(.ui(17, .medium)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { models.navigator.open(ExplorePage.subjects) } label: {
                            HStack(spacing: 9) {
                                Text("All subjects").font(.ui(12.5, .medium))
                                Image(systemName: "chevron.right").font(.ui(10))
                            }
                            .foregroundStyle(Palette.calm)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(height: 33)
                    .padding(.top, 17)
                    .padding(.bottom, 10)
                    grid {
                        ForEach(Array(discoveries.prefix(3).enumerated()), id: \.element.key) { index, discovery in
                            card(discovery, index)
                        }
                    }
                }
            }
        } else {
            looking(height: 500)
        }
    }

    private func card(_ discovery: DiscoveryInfo, _ index: Int) -> some View {
        FacetCard(title: discovery.title, detail: "", count: discovery.photos,
                  cover: albums.covers[discovery.key]?.first, isChosen: chosen?.title == discovery.title) {
            choose(discovery.title, discovery.rule)
        }
        .part("facet-\(index)")
        .overlay(alignment: .topTrailing) { more(discovery).padding(8) }
        .help(discovery.reason + "\n" + RuleText.text(discovery.rule, albums.choices))
        .accessibilityHint(discovery.reason)
    }

    /// What else can be done with a suggestion.
    private func more(_ discovery: DiscoveryInfo) -> some View {
        Menu {
            Button("Save as Smart Album") {
                Task { if let id = await albums.save(discovery) { await models.navigator.show(.album(id)) } }
            }
            Button("Change the Rule…") { albums.startEditing(discovery) }
            Divider()
            Button("Dismiss") { Task { await albums.dismiss(discovery) } }
        } label: {
            Image(systemName: "ellipsis")
                .font(.ui(13, .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 24)
                .background(Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(discovery.title)")
    }

    private func feature(_ discovery: DiscoveryInfo, of count: Int) -> some View {
        Button { choose(discovery.title, discovery.rule) } label: {
            Picture(data: albums.covers[discovery.key]?.first)
                .frame(height: 267)
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.65)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles").font(.ui(13))
                            Text("SUGGESTED").font(.ui(10.5, .bold)).kerning(1.35)
                        }
                        Text(discovery.title).font(.display(46)).kerning(-1.1).lineLimit(1).minimumScaleFactor(0.5)
                        HStack(spacing: 14) {
                            Text(discovery.reason).font(.ui(13))
                            Image(systemName: "chevron.right").font(.ui(11))
                        }
                    }
                    .foregroundStyle(Color(0xFFF4E4))
                    .padding(28)
                    .padding(.trailing, 90)
                }
                .clipShape(.rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(discovery.title). \(discovery.reason)")
        .part("feature")
        .overlay(alignment: .bottomTrailing) {
            if count > 1 {
                HStack(spacing: 6) {
                    turn("Previous suggestion", "chevron.left", count - 1)
                    turn("Next suggestion", "chevron.right", 1)
                }
                .padding(22)
            }
        }
    }

    private func turn(_ name: String, _ symbol: String, _ step: Int) -> some View {
        Button { featured += step } label: {
            Image(systemName: symbol)
                .font(.ui(13))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.black.opacity(0.3), in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.35)) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    // MARK: Ways in

    @ViewBuilder private var tiles: some View {
        if let facets {
            if facets.isEmpty {
                note("Nothing here yet", page == .subjects
                    ? "Subjects are your keywords. Add one with Tag."
                    : "No photo says enough for this page.")
            } else {
                grid {
                    ForEach(Array(facets.enumerated()), id: \.element.id) { index, facet in
                        FacetCard(title: facet.title, detail: facet.detail, count: facet.photos, cover: facet.cover,
                                  isChosen: chosen?.title == facet.title) { choose(facet.title, facet.rule) }
                            .part("facet-\(index)")
                    }
                }
            }
        } else {
            looking(height: 200)
        }
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 13), count: 3), alignment: .leading,
                  spacing: 16, content: content)
    }

    private func looking(height: CGFloat) -> some View {
        ProgressView().controlSize(.small).accessibilityLabel("Looking").frame(maxWidth: .infinity, minHeight: height)
    }

    private func note(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.display(26)).foregroundStyle(Palette.soft).accessibilityAddTraits(.isHeader)
            Text(detail).font(.ui(12.5)).foregroundStyle(Palette.quiet)
        }
        .frame(maxWidth: .infinity, minHeight: 83)
        .background(Color(0x262C28), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.055)) }
        .part("explore-note")
    }
}

/// A wide picture with a name and a number below it.
struct FacetCard: View {
    let title: String
    let detail: String
    let count: UInt32
    let cover: Data?
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Picture(data: cover)
                    .frame(height: 151)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay {
                        if isChosen { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.copper, lineWidth: 2) }
                    }
                HStack {
                    Text(title).font(.ui(14, .medium)).lineLimit(1)
                        .foregroundStyle(isChosen ? Color(0xEFA66B) : Palette.ivory)
                    Spacer()
                    Text(count.formatted()).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                }
                .frame(height: 20)
                .padding(.top, 9)
                if !detail.isEmpty {
                    Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1).frame(height: 20)
                }
            }
            .padding(.horizontal, 0)
            .opacity(count == 0 ? 0.42 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(counted(Int(count), "photo"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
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
