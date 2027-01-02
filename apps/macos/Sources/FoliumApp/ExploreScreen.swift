import FoliumKit
import SwiftUI

/// Ways into the library that do not start from a folder. A choice narrows the
/// photos below, and choices from several pages add up. Nothing is saved without a click.
struct ExploreScreen: View {
    let models: Models
    @Binding var asking: Asking?
    /// The window ends where the page does. Part of the page Places follows its height.
    @State private var height: CGFloat = 860

    var body: some View {
        PhotoDesk(models: models, asking: $asking) {
            if models.navigator.page == .places {
                PlacesPage(models: models, asking: $asking, height: height)
            } else if models.navigator.page == .people {
                PeoplePage(models: models, asking: $asking)
            } else {
                ExploreHead(models: models)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { height = $0 }
    }
}

/// The page of Explore above the photos.
private struct ExploreHead: View {
    let models: Models
    @State private var facets: [Facet]?
    @State private var anniversaries: [Anniversary]?
    @State private var featured = 0
    @State private var unmeasured = 0

    private var page: ExplorePage { models.navigator.page }
    private var albums: AlbumsModel { models.albums }
    private var library: LibraryModel { models.library }
    private var chosen: Finding? { library.view.filters.finding(on: page) }

    /// Asked again when any of this changes.
    private struct Question: Equatable {
        let page: ExplorePage
        let view: LibraryView
        /// Nil until the search has its near words.
        let near: [NearWords]?
        let revision: UInt64?
    }

    var body: some View {
        Group {
            if let missing = page.missing {
                note("\(page.title) is not ready", missing)
            } else if page == .home {
                home
            } else if page == .anniversary {
                onThisDay
            } else if let chosen, page != .timeline {
                back(from: chosen)
            } else {
                tiles
            }
        }
        .task(id: Question(page: page, view: library.view, near: library.view.near, revision: albums.revision)) {
            guard library.view.near != nil else { return }
            if page == .home {
                await albums.explore()
            } else if page == .anniversary {
                let found = await albums.anniversaries(in: library.view)
                guard !Task.isCancelled else { return }
                anniversaries = found
            } else if page.missing == nil {
                let found = await albums.facets(of: page, in: library.view)
                guard !Task.isCancelled else { return }
                facets = found
                if page == .colours { unmeasured = await albums.photosWithoutColours() }
            }
        }
        .task(id: page) {
            // The page starts with today if there is anything to see.
            guard page == .anniversary, chosen == nil else { return }
            let today = await albums.anniversaries(in: library.view).first { $0.day == albums.thisDay }
            if let today, page == .anniversary { show(today) }
        }
        .onChange(of: page) { facets = nil }
        .onChange(of: chosen) { before, now in
            // Without a date the page has nothing to say, and the timeline has them all.
            if page == .anniversary && before?.page == .anniversary && now == nil { models.navigator.open(ExplorePage.timeline) }
        }
    }

    private func choose(_ title: String, _ rule: SmartRule) {
        let finding = chosen?.rule == rule ? nil : Finding(page: page, title: title, rule: rule)
        Task { await library.narrow { $0.filters.choose(finding, on: page) } }
    }

    private func show(_ anniversary: Anniversary) {
        Task { await library.narrow { $0.filters.choose(anniversary.finding, on: .anniversary) } }
    }

    // MARK: On this day

    @ViewBuilder private var onThisDay: some View {
        if let anniversaries {
            let day = Anniversary.day(of: chosen) ?? albums.thisDay
            HStack(spacing: 10) {
                turn("Previous date with photos", .back, from: day, forward: false).part("day-previous")
                VStack(spacing: 3) {
                    Text(day.title()).font(.display(27)).kerning(-0.65).foregroundStyle(Palette.lit)
                        .frame(height: 32.9)
                        .accessibilityAddTraits(.isHeader)
                        .part("day-title")
                    Text(anniversaries.first { $0.day == day }?.detail()
                        ?? (anniversaries.isEmpty ? "No photo here has a date." : "No photos from this day. The arrows lead to days that have some."))
                        .font(.ui(12)).foregroundStyle(Palette.quiet)
                        .frame(height: 16.8)
                        .part("day-detail")
                }
                .frame(maxWidth: .infinity)
                turn("Next date with photos", .forward, from: day, forward: true).part("day-next")
            }
            .padding(.horizontal, 15)
            .frame(height: 82.7)
            .background(Palette.note, in: .rect(cornerRadius: 8))
            .part("explore-day")
            .padding(.bottom, -5)
        } else {
            looking(height: 82.7)
        }
    }

    private func turn(_ name: String, _ sign: Glyph, from day: DayOfYear, forward: Bool) -> some View {
        let next = Anniversary.neighbour(of: day, in: anniversaries ?? [], forward: forward)
        return IconButton(name: name, sign: sign) { if let next { show(next) } }
            .disabled(next == nil)
            .opacity(next == nil ? 0.4 : 1)
    }

    // MARK: Suggestions

    @ViewBuilder private var home: some View {
        if !library.view.isWhole {
            narrowed
        } else if let discoveries = albums.discoveries {
            if discoveries.isEmpty {
                note("Nothing to suggest today", "More photos make more suggestions.")
            } else {
                let large = discoveries[featured % discoveries.count]
                VStack(alignment: .leading, spacing: 0) {
                    feature(large, of: discoveries.count)
                    HStack {
                        Text("Suggested albums").font(.ui(17, .medium)).accessibilityAddTraits(.isHeader)
                            .frame(height: 22.1)
                            .part("suggested-albums")
                        Spacer()
                        Button { models.navigator.open(ExplorePage.subjects) } label: {
                            HStack(spacing: 5) {
                                Text("All subjects").font(.ui(12, .medium))
                                Icon(.forward)
                            }
                            .foregroundStyle(Palette.lit)
                            .padding(.leading, 10)
                            .frame(height: 33)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .part("all-subjects")
                    }
                    .frame(height: 33)
                    .padding(.top, 17)
                    .padding(.bottom, 10)
                    grid {
                        // Without the one above, so that nothing is suggested twice.
                        ForEach(Array(discoveries.filter { $0.key != large.key }.prefix(3).enumerated()),
                                id: \.element.key) { index, discovery in
                            SuggestionCard(albums: albums, navigator: models.navigator, discovery: discovery,
                                           index: index) { choose(discovery.title, discovery.rule) }
                        }
                    }
                }
            }
        } else {
            looking(height: 500)
        }
    }

    /// What stands in the place of the suggestions while only some photos are shown.
    private var narrowed: some View {
        HStack(spacing: 4) {
            Text("Showing your filtered selection.").font(.ui(14)).foregroundStyle(Palette.lit)
            Button { Task { await library.show(library.view.widened) } } label: {
                Signed("See all suggestions", .sparkle)
                    .font(.ui(13, .medium))
                    .foregroundStyle(Palette.quiet)
                    .padding(.horizontal, 10)
                    .frame(height: 33)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("see-all")
        }
        .frame(maxWidth: .infinity, minHeight: 63)
        .background(Palette.note, in: .rect(cornerRadius: 8))
        .part("explore-note")
        .padding(.bottom, -5)
    }

    private func feature(_ discovery: DiscoveryInfo, of count: Int) -> some View {
        FeatureCard(library: library, discovery: discovery, cover: albums.covers[discovery.key]?.first,
                    photo: albums.firstCovers[discovery.key]) {
            choose(discovery.title, discovery.rule)
        }
        .overlay(alignment: .bottomTrailing) {
            if count > 1 {
                HStack(spacing: 6) {
                    turn("Previous suggestion", .back, count - 1).part("feature-previous")
                    turn("Next suggestion", .forward, 1).part("feature-next")
                }
                .padding(.trailing, 21)
                .padding(.bottom, 22)
            }
        }
    }

    private func turn(_ name: String, _ sign: Glyph, _ step: Int) -> some View {
        Button { featured += step } label: {
            Icon(sign)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color(0x151915).opacity(0.52), in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.267)) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    // MARK: Ways in

    /// Stands in the place of the cards once one is chosen, so that its photos follow at once.
    private func back(from chosen: Finding) -> some View {
        HStack {
            Button { choose(chosen.title, chosen.rule) } label: {
                Signed(page.everything, .back)
                    .font(.ui(13, .medium))
                    .foregroundStyle(Palette.lit)
                    .padding(.trailing, 10)
                    .frame(height: 33)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("show-all")
            Spacer()
            if let detail = facets?.first(where: { $0.rule == chosen.rule })?.detail, !detail.isEmpty {
                Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).part("shown-detail")
            }
        }
        .padding(.bottom, -7)
    }

    @ViewBuilder private var tiles: some View {
        if let facets {
            if facets.isEmpty {
                switch page {
                case .subjects: note("Nothing here yet", "Subjects are your keywords. Add one with Tag.")
                case .trips: note("No trips yet", "A trip is at least ten photos far from home. Folium finds it by where they were taken.")
                case .colours: note("Nothing here yet", unmeasured > 0 ? left : "No photo has a lot of one colour.")
                default: note("Nothing here yet", "No photo says enough for this page.")
                }
            } else if page == .timeline {
                timeline(facets)
            } else if page == .trips {
                trips(facets)
            } else {
                cards(facets)
                if page == .colours && unmeasured > 0 {
                    Text(left).font(.ui(12)).foregroundStyle(Palette.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 16.8)
                        .padding(.horizontal, 4)
                        .padding(.top, 14)
                        .part("colours-left")
                }
            }
        } else {
            looking(height: 200)
        }
    }

    private var left: String { "Folium has not measured \(counted(unmeasured, "photo")) yet." }

    private func cards(_ facets: [Facet], from first: Int = 0) -> some View {
        grid {
            ForEach(Array(facets.enumerated()), id: \.element.id) { index, facet in
                FacetCard(title: facet.title, detail: facet.detail, count: facet.photos, cover: facet.cover, colour: facet.colour,
                          part: "facet-\(first + index)") {
                    choose(facet.name, facet.rule)
                }
            }
        }
    }

    private func trips(_ facets: [Facet]) -> some View {
        let years = YearOfFacets.years(of: facets, latestFirst: true)
        let order = years.flatMap(\.facets).map(\.id)
        return byYear(years, \.away) { year in
            cards(year.facets, from: year.facets.first.flatMap { order.firstIndex(of: $0.id) } ?? 0)
        }
    }

    /// The months of each year in small tiles. Once one is chosen its year stays, so that the
    /// next month is near and the photos are too.
    private func timeline(_ facets: [Facet]) -> some View {
        let years = YearOfFacets.years(of: facets)
        let order = years.flatMap(\.facets).map(\.id)
        let shown = years.filter { $0.facets.contains { $0.rule == chosen?.rule } }
        return byYear(shown.isEmpty ? years : shown, { $0.span() }) { year in
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(year.facets) { month in
                    MonthTile(month: month, isChosen: chosen?.rule == month.rule,
                              part: "facet-\(order.firstIndex(of: month.id) ?? 0)") {
                        choose(month.title, month.rule)
                    }
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private func byYear(_ years: [YearOfFacets], _ detail: @escaping (YearOfFacets) -> String,
                        @ViewBuilder _ content: @escaping (YearOfFacets) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(years) { year in
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(year.id).font(.ui(17, .medium)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text(detail(year)).font(.ui(12)).foregroundStyle(Palette.quiet)
                    }
                    .frame(height: 22.1)
                    .part("year-\(year.id)")
                    content(year)
                }
            }
        }
        .padding(.top, 17)
        .padding(.bottom, 5)
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 13), count: 3), alignment: .leading,
                  spacing: 16, content: content)
    }

    private func looking(height: CGFloat) -> some View {
        ProgressView().controlSize(.small).accessibilityLabel("Looking").frame(maxWidth: .infinity, minHeight: height)
    }

    private func note(_ title: String, _ detail: String) -> some View { PageNote(title: title, detail: detail) }
}

/// Stands in the place of the cards if there are none.
struct PageNote: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 7) {
            Text(title).font(.display(26)).foregroundStyle(Palette.lit).accessibilityAddTraits(.isHeader)
            Text(detail).font(.ui(12.5)).foregroundStyle(Palette.quiet)
        }
        .frame(maxWidth: .infinity, minHeight: 83)
        .background(Palette.note, in: .rect(cornerRadius: 8))
        .part("explore-note")
        .padding(.bottom, -5)
    }
}

/// The large suggestion at the top.
private struct FeatureCard: View {
    let library: LibraryModel
    let discovery: DiscoveryInfo
    let cover: Data?
    let photo: Int64?
    let action: () -> Void
    @State private var isHovered = false
    /// The small cover is too soft for this size.
    @State private var large: (photo: Int64, data: Data)?

    var body: some View {
        Button(action: action) {
            Picture(data: large?.photo == photo ? large?.data ?? cover : cover)
                .frame(height: 266.6)
                .grows(isHovered, for: 0.5)
                .overlay {
                    LinearGradient(stops: [.init(color: Color(0x101B1C).opacity(0.4), location: 0),
                                           .init(color: .clear, location: 0.7)],
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: Color(0x0B100F).opacity(0.91), location: 0),
                                           .init(color: .clear, location: 0.73)],
                                   startPoint: .bottom, endPoint: .top)
                }
                .overlay(alignment: .bottomLeading) { words }
                .clipShape(.rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .task(id: photo) {
            guard let photo, let picture = await library.largePicture(photo), !Task.isCancelled else { return }
            large = (photo, picture.data)
        }
        .accessibilityLabel("\(discovery.title). \(discovery.reason)")
        .part("feature")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 7.4) {
            HStack(spacing: 12) {
                Icon(.sparkle, 15)
                Text("SUGGESTED").font(.ui(10.5, .bold)).kerning(1.35).part("feature-mark")
            }
            .frame(height: 12)
            Text(discovery.title).font(.display(46)).kerning(-1.1).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Color(0xFFFAF1))
                .frame(height: 56.4)
                .part("feature-title")
            HStack(spacing: 14) {
                Text(discovery.reason).font(.ui(13)).part("feature-details")
                Icon(.forward, 15)
            }
            .frame(height: 18.2)
        }
        .foregroundStyle(Color(0xFFF4E4))
        .shadow(color: Color(0x101613).opacity(0.53), radius: 3, y: 1)
        .padding(28)
        .padding(.trailing, 90)
    }
}

/// A suggestion as a card. What else can be done with it is in its menu, which comes with
/// the pointer and with a right click.
private struct SuggestionCard: View {
    let albums: AlbumsModel
    let navigator: Navigator
    let discovery: DiscoveryInfo
    let index: Int
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        FacetCard(title: discovery.title, detail: "", count: discovery.photos,
                  cover: albums.covers[discovery.key]?.first, part: "facet-\(index)", action: choose)
            .overlay(alignment: .topTrailing) {
                Menu { choices } label: {
                    Icon(.more)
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
                .opacity(isHovered ? 1 : 0)
                .part(isHovered ? "facet-\(index)-more" : "facet-\(index)-more, hidden")
                .padding(8)
            }
            .onHover { isHovered = $0 }
            .contextMenu { choices }
            .help(discovery.reason + "\n" + RuleText.text(discovery.rule, albums.choices))
            .accessibilityHint(discovery.reason)
    }

    @ViewBuilder private var choices: some View {
        Button("Save as Smart Album") {
            Task { if let id = await albums.save(discovery) { await navigator.show(.album(id)) } }
        }
        Button("Change the Rule…") { albums.startEditing(discovery) }
        Divider()
        Button("Dismiss") { Task { await albums.dismiss(discovery) } }
    }
}

extension View {
    /// A picture comes a little closer under the pointer.
    fileprivate func grows(_ isHovered: Bool, for seconds: Double) -> some View {
        modifier(Growth(isHovered: isHovered, seconds: seconds))
    }
}

private struct Growth: ViewModifier {
    let isHovered: Bool
    let seconds: Double
    @Environment(\.accessibilityReduceMotion) private var isCalm

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered && !isCalm ? 1.035 : 1)
            .animation(.easeInOut(duration: seconds), value: isHovered)
    }
}

/// A wide picture with a name and a number below it.
struct FacetCard: View {
    let title: String
    let detail: String
    let count: UInt32
    let cover: Data?
    var colour: PhotoColour?
    let part: String
    /// Whether it leads somewhere without a photo too.
    var canBeEmpty = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Picture(data: cover)
                    .frame(height: 151.2)
                    .grows(isHovered && count > 0, for: 0.3)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(alignment: .bottomLeading) {
                        if let colour {
                            Circle().fill(Color(colour.paint))
                                .overlay { Circle().strokeBorder(.white.opacity(0.867), lineWidth: 2) }
                                .frame(width: 23, height: 23)
                                .part(part + "-colour")
                                .padding(.leading, 10)
                                .padding(.bottom, 9)
                        }
                    }
                HStack {
                    Text(title).font(.ui(14, .medium)).lineLimit(1)
                        .frame(height: 19.6)
                        .part(part + "-name")
                    Spacer()
                    Text(count.formatted()).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                        .part(part + "-count")
                }
                .frame(height: 19.6)
                .padding(.top, 9)
                .padding(.horizontal, 4)
                if !detail.isEmpty {
                    Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                        .frame(height: 16.8)
                        .part(part + "-detail")
                        .padding(.top, 3)
                        .padding(.horizontal, 4)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .compositingGroup()
        .opacity(count == 0 && !canBeEmpty ? 0.4 : 1)
        .disabled(count == 0 && !canBeEmpty)
        .onHover { isHovered = $0 }
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
        .accessibilityValue(counted(Int(count), "photo"))
        .part(part)
    }
}

/// A month of the timeline.
private struct MonthTile: View {
    let month: Facet
    let isChosen: Bool
    let part: String
    let action: () -> Void

    var body: some View {
        // One that is chosen can always be taken off.
        let isOff = month.photos == 0 && !isChosen
        Button(action: action) {
            VStack(spacing: 0) {
                Picture(data: month.cover)
                    .frame(height: 98)
                    .clipShape(.rect(cornerRadius: 6))
                    .overlay {
                        if isChosen {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.copper, lineWidth: 2).padding(-4)
                        }
                    }
                Text(month.month()).font(.ui(14, .medium)).lineLimit(1)
                    .foregroundStyle(isChosen ? Color(0xF2B887) : Palette.ivory)
                    .frame(height: 19.6)
                    .part(part + "-name")
                    .padding(.top, 8)
                Text(counted(Int(month.photos), "item")).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                    .frame(height: 16.8)
                    .part(part + "-count")
                    .padding(.top, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .compositingGroup()
        .opacity(isOff ? 0.4 : 1)
        .disabled(isOff)
        .accessibilityLabel(month.title)
        .accessibilityValue(counted(Int(month.photos), "item"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .part(part)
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
