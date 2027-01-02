import FoliumKit
import SwiftUI

/// The Catalog: the photos of a place, or a desk for importing.
struct CatalogScreen: View {
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        switch models.navigator.desk {
        case .importing: ImportScreen(models: models)
        case nil: PhotoDesk(models: models, asking: $asking) { EmptyView() }
        }
    }
}

/// Photos with everything around them: filters, timeline, actions and inspector.
/// Explore puts its own page above the photos.
struct PhotoDesk<Head: View>: View {
    let models: Models
    @Binding var asking: Asking?
    @ViewBuilder let head: Head

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 0) {
            main
            if navigator.showsInspector && !navigator.isBare { InspectorPanel(models: models, asking: $asking) }
        }
    }

    /// Explore names the place it is in, because its sidebar does not.
    private var hasChips: Bool {
        library.view.isNarrowed || navigator.module == .explore && library.scope != .section(.all)
    }

    private var main: some View {
        VStack(spacing: 0) {
            if !navigator.isBare {
                if navigator.showsFilters { FilterBar(models: models) }
                notices
                if hasChips { FilterChips(models: models, asking: $asking) }
            }
            HStack(alignment: .top, spacing: 0) {
                PhotoGrid(models: models, asking: $asking) { head }
                if navigator.hasTimeline { TimelineStrip(models: models, asking: $asking) }
            }
            .padding(.top, navigator.isBare ? 0 : navigator.showsFilters || hasChips ? 10 : 12)
            .frame(maxHeight: .infinity)
            if !navigator.isBare { ActionBar(models: models, asking: $asking) }
        }
        .background(navigator.isFocused ? Palette.focus : Palette.canvas)
        .part("main")
    }

    @ViewBuilder private var notices: some View {
        if let message = library.message {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.copper)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 10)
        }
        if let message = models.albums.message {
            HStack(spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.copper)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(name: "Close", sign: .close, width: 27, height: 20, size: 14) { models.albums.dismissMessage() }
                    .part("trouble-close")
            }
            .part("trouble")
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }
    }
}

// MARK: Filters

private struct Swatch: View {
    let colour: PhotoColour
    let isChosen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle().fill(Color(colour.paint))
                .overlay { Circle().strokeBorder(.white.opacity(0.125)) }
                .frame(width: 17, height: 17)
                .overlay { if isChosen || isHovered { Circle().strokeBorder(.white).padding(-3) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(colour.title)
        .accessibilityLabel("Filter by \(colour.title)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .part("filter-\(colour.title.lowercased())")
    }
}

struct FilterBar: View {
    let models: Models

    private var library: LibraryModel { models.library }
    private var filters: GridFilters { library.view.filters }

    var body: some View {
        HStack(spacing: 6) {
            pill("Format", filters.format?.rawValue, "filter-format", "All formats", PhotoFormat.allCases.map { ($0.rawValue, $0) }) {
                $0.format = $1
            }
            pill("Camera", filters.camera, "filter-camera", "All cameras", models.albums.choices.cameras.map { ($0, $0) }) {
                $0.camera = $1
            }
            pill("Rating", judged, "filter-rating", "Any rating", (1...5).map { (Self.stars($0), $0) }) {
                $0.stars = $1
            } also: {
                Divider()
                Toggle("Leave out rejected", isOn: Binding { filters.leavesRejectedOut } set: { isOn in
                    Task { await library.narrow { $0.filters.leavesRejectedOut = isOn } }
                })
            }
            if !models.home.isFolder {
                pill("Archive", filters.archive?.rawValue, "filter-archive", "All states", ArchiveFilter.allCases.map { ($0.rawValue, $0) }) {
                    $0.archive = $1
                }
            }
            swatches
            Spacer(minLength: 0)
            IconButton(name: "Hide filters", sign: .close, width: 27, height: 27, size: 14) {
                models.navigator.showsFilters = false
            }
            .part("filters-close")
        }
        .frame(height: 29)
        .padding(.horizontal, 18)
        .padding(.top, 12)
    }

    /// Each leaves the photos that have a lot of its colour, as the page Colours of Explore does.
    private var swatches: some View {
        HStack(spacing: 6) {
            ForEach(PhotoColour.all, id: \.self) { colour in
                let isChosen = filters.finding(on: .colours)?.rule == colour.rule
                Swatch(colour: colour, isChosen: isChosen) {
                    let finding = isChosen ? nil : Finding(page: .colours, title: colour.title, rule: colour.rule)
                    Task { await library.narrow { $0.filters.choose(finding, on: .colours) } }
                }
            }
        }
        .padding(.horizontal, 6)
    }

    /// What the filter Rating leaves, or nil if everything.
    private var judged: String? {
        let parts = [filters.stars.map(Self.stars), filters.leavesRejectedOut ? "Rejected left out" : nil]
        let said = parts.compactMap { $0 }.joined(separator: ", ")
        return said.isEmpty ? nil : said
    }

    private static func stars(_ count: Int) -> String { count == 5 ? "5★" : "\(count)★ & up" }

    private func pill<Value>(_ name: String, _ chosen: String?, _ part: String, _ all: String,
                             _ options: [(String, Value)],
                             _ set: @escaping (inout GridFilters, Value?) -> Void,
                             @ViewBuilder also: () -> some View = { EmptyView() }) -> some View {
        let more = also()
        return Menu {
            Button(all) { Task { await library.narrow { set(&$0.filters, nil) } } }
            Divider()
            ForEach(options.indices, id: \.self) { index in
                Button(options[index].0) { Task { await library.narrow { set(&$0.filters, options[index].1) } } }
            }
            more
        } label: {
            HStack(spacing: 6) {
                Text(name).font(.ui(12, .medium))
                Icon(.open, 12)
            }
            .foregroundStyle(chosen == nil ? Color(0xCDD3CD) : Palette.soft)
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(chosen == nil ? .clear : Palette.chip, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.137)) }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(chosen ?? all)
        .part(part)
    }
}

/// The filters in effect. Each can be taken off by itself.
struct FilterChips: View {
    let models: Models
    @Binding var asking: Asking?

    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 4) {
            if models.navigator.module == .explore && library.scope != .section(.all) {
                chip(models.placeName, "place") { Task { await library.narrow { $0.scope = .section(.all) } } }
            }
            if !library.search.isEmpty {
                chip("“\(library.search)”", "search") { Task { await library.find("") } }
                NearWordsChip(models: models, chip: chip)
            }
            PeopleSoughtChip(models: models)
            ForEach(Array(library.view.filters.chips.enumerated()), id: \.offset) { index, chip in
                self.chip(chip.name, "\(index)") { Task { await library.narrow { chip.off(&$0.filters) } } }
            }
            if let id = library.view.filters.person {
                chip(models.people.person(id)?.title ?? "Somebody", "person") { Task { await library.narrow { $0.filters.person = nil } } }
            }
            if !library.search.isEmpty, let unseen = models.tagging.unseen {
                Text("\(counted(unseen, "photo")) not looked at for tags yet")
                    .font(.ui(12)).lineLimit(1).layoutPriority(-1).padding(.leading, 6)
                    .help("The search finds more as Folium goes on. See Suggested tags in the view options.")
                    .part("search-unseen")
            }
            Spacer()
            if library.view.isNarrowed {
                Button { Task { await library.narrow { ($0.filters, $0.search) = (GridFilters(), "") } } } label: {
                    Text("Clear filters").padding(.horizontal, 5).frame(height: 27).contentShape(.rect)
                }
                .part("clear-filters")
            }
            // No rule can ask for a person, so the album would not have these photos.
            if library.view.canBeRule && library.total > 0 && (library.search.isEmpty || models.people.sought.people.isEmpty) {
                Button { asking = .album(.smart) } label: {
                    HStack(spacing: 6) {
                        Icon(.sparkle, 14)
                        Text("Smart album")
                    }
                    .foregroundStyle(Palette.lit)
                    .padding(.horizontal, 5)
                    .frame(height: 27)
                    .contentShape(.rect)
                }
                .padding(.leading, 2)
                .help("Save these filters as a Smart Album")
                .part("save-smart-album")
            }
            PinButton(models: models, size: 16).padding(.leading, 3)
        }
        .buttonStyle(.plain)
        .font(.ui(12, .medium))
        .foregroundStyle(Palette.quiet)
        .frame(height: 27)
        .padding(.leading, 18)
        .padding(.trailing, 18)
        .padding(.top, models.navigator.showsFilters ? 10 : 12)
        // A start can begin with somebody's photos, and then nobody has read the names yet.
        .task(id: library.view.filters.person) {
            if let id = library.view.filters.person, models.people.person(id) == nil { await models.people.load(id) }
        }
    }

    private func chip(_ name: String, _ part: String, _ off: @escaping () -> Void) -> some View {
        Button(action: off) {
            HStack(spacing: 7) {
                Icon(.close)
                Text(name).font(.ui(12)).lineLimit(1)
            }
            .foregroundStyle(Color(0xC5DFCA))
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 24.8)
            .background(Palette.chip, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .accessibilityLabel("Take off the filter \(name)")
        .part("chip-" + part)
    }
}

/// Keeps the view in the sidebar, or takes it off.
struct PinButton: View {
    let models: Models
    let size: CGFloat

    var body: some View {
        let isPinned = models.library.pin != nil
        Button { Task { await models.library.togglePin(named: models.pinName) } } label: {
            Icon(.bookmark, size)
                .foregroundStyle(isPinned ? Palette.lit : Palette.quiet)
                .frame(width: 26, height: 26)
                .background(isPinned ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isPinned ? "Unpin this view" : "Pin this view")
        .accessibilityLabel(isPinned ? "Unpin this view" : "Pin this view")
        .accessibilityAddTraits(isPinned ? .isSelected : [])
        .part("bookmark")
    }
}

/// How many photos, from when to when, and in which order.
struct SortRow: View {
    let models: Models
    @Binding var asking: Asking?

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    var body: some View {
        HStack(spacing: 6) {
            Text(counted(library.total, "item") + (library.span.map { "  ·  \($0)" } ?? ""))
                .font(.ui(12.5))
                .foregroundStyle(Palette.quiet)
                .monospacedDigit()
                .lineLimit(1)
            aside
            Spacer(minLength: 4)
            // With filters it stands beside them.
            if library.view.filters.isEmpty && library.search.isEmpty { PinButton(models: models, size: 15) }
            if library.total > 0 { timeline }
            OrderMenu(library: library)
        }
        .frame(height: 26)
        .part("sort-row")
    }

    private var timeline: some View {
        Button { Task { await navigator.toggleTimeline() } } label: {
            HStack(spacing: 7) {
                Icon(.calendar, 14)
                Text("Timeline").font(.ui(12))
            }
            .foregroundStyle(navigator.hasTimeline ? Palette.lit : Palette.quiet)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(navigator.hasTimeline ? Color(0x97B89C).opacity(0.094) : .clear, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(navigator.hasTimeline ? "Hide capture timeline" : "Show capture timeline")
        .accessibilityAddTraits(navigator.hasTimeline ? .isSelected : [])
        .part("timeline-toggle")
    }

    /// The way to related photos, or back.
    @ViewBuilder private var aside: some View {
        // RAW and JPEG files whose match is not clear stay apart until the photographer
        // says otherwise (ADR 013).
        if library.waitingPairs > 0 && library.view == LibraryView() {
            Menu {
                Button("Show as One Photo") { Task { await library.confirmPairs() } }
            } label: {
                Text("·  \(counted(library.waitingPairs, "possible pair"))")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .font(.ui(12.5))
            .foregroundStyle(Palette.soft)
            .lineLimit(1)
            .help("RAW and JPEG files that may belong together. You can separate them later. No file is changed.")
            .part("pairs")
        }
        if case .album(let id, let undecided) = library.scope {
            if undecided {
                Text("cannot be decided").foregroundStyle(Palette.quiet)
                Button("Show Album") { Task { await navigator.show(.album(id)) } }.buttonStyle(.link)
            } else if let undecided = models.albums.counts[id]?.undecided, undecided > 0 {
                Button("\(undecided.formatted()) cannot be decided") {
                    Task { await navigator.show(.album(id, undecided: true)) }
                }
                .buttonStyle(.link)
                .help("The files of these photos do not say enough for the rule.")
            }
        }
    }
}

/// The order of the photos.
struct OrderMenu: View {
    let library: LibraryModel
    @Environment(\.home) private var home

    var body: some View {
        Menu {
            ForEach(LibraryOrder.all.filter { !home.isFolder || $0 != .safety }, id: \.self) { order in
                Button(order.title) { Task { await library.sort(order) } }
            }
        } label: {
            HStack(spacing: 6) {
                Icon(.order, 14)
                Text(library.view.order.title).font(.ui(12, .medium))
                Icon(.open, 12)
            }
            .foregroundStyle(Palette.quiet)
            .padding(.leading, 9)
            .frame(height: 26)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Sort by")
        .accessibilityValue(library.view.order.title)
        .part("sort")
    }
}

/// What stands above the photos in Explore.
struct ResultsTitle: View {
    let models: Models

    var body: some View {
        let library = models.library
        HStack(spacing: 6) {
            Text(library.view.isNarrowed ? "Matches" : models.placeName)
                .font(.ui(16, .medium))
                .accessibilityAddTraits(.isHeader)
            Text(library.total.formatted()).font(.ui(12.5)).foregroundStyle(Palette.quiet).monospacedDigit()
            Spacer()
            Button { models.navigator.showInCatalog() } label: {
                Signed("View in Catalog", .uniform)
                    .font(.ui(12, .medium))
                    .foregroundStyle(Palette.quiet)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("to-catalog")
            OrderMenu(library: library)
        }
        .frame(height: 29)
        .part("results-title")
    }
}

// MARK: Photos

/// The photos in a uniform grid, in rows that follow their shapes, or in a list.
struct PhotoGrid<Head: View>: View {
    let models: Models
    @Binding var asking: Asking?
    @ViewBuilder let head: Head
    /// The width of the whole place, with its margins.
    @State private var space: CGFloat = 805

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    private var isExploring: Bool { navigator.module == .explore }
    private var isFocused: Bool { navigator.isFocused }
    /// The page above the photos has the whole place then, and no photo is shown.
    private var isMapLarge: Bool { navigator.isMapLarge }
    private var gap: CGFloat { navigator.layout == .adaptive ? CGFloat(Arrangement.gap) : 10 }
    private var margins: (leading: CGFloat, trailing: CGFloat) {
        isMapLarge ? (0, 0) : (isFocused ? 5 : 18, navigator.hasTimeline ? 8 : isFocused ? 5 : 18)
    }
    private var width: CGFloat { max(1, space - margins.leading - margins.trailing) }

    private var columns: Int {
        navigator.layout == .list ? 1 : max(1, Int((space / (navigator.tileWidth + 43)).rounded()))
    }

    private var arrangement: Arrangement? {
        guard navigator.layout == .adaptive else { return nil }
        return Arrangement(total: library.total, page: LibraryModel.pageSize, width: width,
                           target: navigator.rowHeight, shapes: library.pageShapes)
    }

    var body: some View {
        let arrangement = arrangement
        // A scroll position would hold on to the first photo, and push what stands above
        // it off the screen whenever that changes.
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if !isFocused { top }
                    if isMapLarge { EmptyView() } else if library.total == 0 { empty } else { photos(arrangement) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, margins.leading)
                .padding(.trailing, margins.trailing)
                .padding(.top, isFocused ? 5 : 0)
                .padding(.bottom, isMapLarge ? 0 : 14)
                .id("page")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { space = $0 }
            }
            .scrollIndicators(navigator.hasTimeline || isMapLarge ? .hidden : .automatic)
            .scrollDisabled(isMapLarge)
            .onChange(of: isMapLarge) { scroller.scrollTo("page", anchor: .top) }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { shown in
                guard let first = shown.min(), let last = shown.max() else { return }
                let more = arrangement.map { $0.rows.isEmpty ? 1 : $0.rows[$0.row(of: last)].count } ?? 1
                let row = arrangement.map { $0.rows.isEmpty ? 1 : $0.rows[$0.row(of: first)].count } ?? columns
                if library.firstRow != row { library.firstRow = row }
                Task { await library.look(at: first..<last + more) }
            }
            .onChange(of: columns, initial: true) { navigator.columns = columns }
            .onChange(of: arrangement, initial: true) { navigator.arrangement = arrangement }
            .onChange(of: library.destination) { follow(scroller, arrangement) }
            // A grid that comes back finds its place again. Explore starts with its page.
            .onAppear { if !isExploring { follow(scroller, arrangement) } }
            .accessibilityLabel("Photos")
        }
    }

    private func follow(_ scroller: ScrollViewProxy, _ arrangement: Arrangement?) {
        guard let destination = library.destination else { return }
        if destination.index == 0 {
            scroller.scrollTo("page", anchor: .top)
            // The end of a long way there can swallow the first request.
            Task { if library.destination == destination { scroller.scrollTo("page", anchor: .top) } }
        } else {
            let row = arrangement.flatMap { $0.rows.isEmpty ? nil : $0.rows[$0.row(of: destination.index)].first }
            scroller.scrollTo(row ?? destination.index, anchor: destination.onTop ? .top : nil)
        }
    }

    @ViewBuilder private var top: some View {
        if isExploring {
            head.padding(.bottom, isMapLarge ? 0 : 10)
            if !isMapLarge { ResultsTitle(models: models) }
        } else {
            if library.scope == .section(.lightbox) { LightboxBar(models: models, asking: $asking).padding(.bottom, 2.4) }
            if library.scope == .section(.departed), library.total > 0 {
                Text(models.home.departed)
                    .font(.ui(12)).foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(.bottom, 8)
                    .part("departed-note")
            }
            SortRow(models: models, asking: $asking)
        }
    }

    @ViewBuilder private func photos(_ arrangement: Arrangement?) -> some View {
        switch navigator.layout {
        case .uniform:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                      spacing: 13) {
                ForEach(0..<library.total, id: \.self) { index in
                    PhotoTile(models: models, asking: $asking, index: index)
                }
            }
            .scrollTargetLayout()
        case .adaptive:
            LazyVStack(spacing: gap) {
                ForEach(arrangement?.rows ?? []) { justified($0) }
            }
            .scrollTargetLayout()
        case .list:
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(0..<library.total, id: \.self) { index in ListRow(models: models, asking: $asking, index: index) }
                } header: { ListHeader(library: library) }
            }
            .scrollTargetLayout()
        }
    }

    /// A row of photos in their own shapes.
    private func justified(_ row: Arrangement.Row) -> some View {
        let shapes = library.pageShapes[row.first / LibraryModel.pageSize]
        return HStack(spacing: gap) {
            ForEach(row.first..<row.first + row.count, id: \.self) { index in
                let place = index % LibraryModel.pageSize
                let shape = shapes.flatMap { place < $0.count ? $0[place] : nil } ?? Arrangement.usual
                PhotoTile(models: models, asking: $asking, index: index,
                          size: CGSize(width: row.height * min(max(shape, 0.3), 4), height: row.height))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What to do when nothing is here. It says so and leads on.
    @ViewBuilder private var empty: some View {
        // It stays while the same is read again. A button that goes for a moment loses the click on it.
        if !library.isCurrent {
            Color.clear.frame(height: 200)
        } else {
            VStack(spacing: 0) {
                Icon(library.scope == .section(.lightbox) && !isNarrowed ? .lightbox : .search, 31)
                Text(title).font(.display(26)).kerning(-0.65).frame(height: 31.7)
                    .accessibilityAddTraits(.isHeader)
                    .part("empty-title")
                Text(explanation).font(.ui(14)).foregroundStyle(Palette.quiet)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 19.6)
                    .frame(maxWidth: 350)
                    .padding(.top, 9)
                HStack(spacing: 6) {
                    if let shorter = library.wider.shorter {
                        Button("Search for “\(shorter.search)” only (\(shorter.photos.formatted()))") {
                            Task { await library.find(shorter.search) }
                        }
                        .help("Leaves out what nothing here has")
                        .part("empty-shorter")
                    }
                    if isNarrowed {
                        Button("Clear filters") {
                            Task { await library.narrow { ($0.filters, $0.search) = (GridFilters(), "") } }
                        }
                        .part("empty-clear")
                    }
                    if library.scope != .section(.all) || isNarrowed {
                        Button("All photos") { Task { await navigator.show(LibraryView()) } }.part("empty-all")
                    } else if !home.isFolder {
                        Button("Import") { navigator.open(.importing) }
                        Button("Archive status") { asking = .archive(coverage: false) }.part("empty-archive")
                    }
                }
                .buttonStyle(.folium)
                .padding(.top, 16)
                if library.matchesGone > 0 {
                    Button { Task { await navigator.show(library.view.amongGone) } } label: {
                        Signed("\(counted(library.matchesGone, "match", "matches")) in Deleted at source", .forward)
                            .font(.ui(13, .medium))
                            .foregroundStyle(Palette.quiet)
                            .frame(height: 30)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                    .part("empty-departed")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 55)
        }
    }

    @Environment(\.home) private var home
    private var isNarrowed: Bool { library.view.isNarrowed }

    private var title: String {
        if isNarrowed { return "No matches here" }
        return switch library.scope {
        case .section(.all): "No photos yet"
        case .section(.notArchived): library.archive?.nothingListed.title ?? ""
        case .section(.lightbox): "Your Lightbox is empty"
        case .section(.departed): "No photo is gone"
        case .album(_, undecided: true): "Everything could be decided"
        default: "No photos here"
        }
    }

    private var explanation: String {
        if isNarrowed { return Home(library.folium).isFolder ? "Try removing a filter or what you typed." : "Try removing a filter or search across all sources." }
        return switch library.scope {
        case .section(.all): Home(library.folium).empty(library.archive)
        case .section(.notArchived): library.archive?.nothingListed.detail ?? ""
        case .section(.departed): Home(library.folium).nothingDeparted
        case .section(.lightbox): "Press B on a photo or video to collect it here."
        case .section(.flagged): "Press P to flag the selected photos."
        case .section(.rejected): "Press X to reject the selected photos. They stay in every view, and nothing happens to their files."
        case .album(_, undecided: true): "The files say enough for this rule."
        case .album: "A Smart Album fills itself. For any other album, select photos and choose Add to album."
        default: "Photos appear here as soon as some belong."
        }
    }
}

/// What the Lightbox holds, and what can be done with all of it.
struct LightboxBar: View {
    let models: Models
    @Binding var asking: Asking?

    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 6) {
            Icon(.lightbox, 20)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(counted(Int(library.tally?.lightbox ?? 0), "item")) collected").font(.ui(14, .medium))
                Text("Private to this catalog · B toggles membership").font(.ui(12)).foregroundStyle(Palette.quiet)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if library.total > 0 {
                Button { withAll { asking = .album(.new) } } label: { Signed("Save as album", .album) }
                    .part("lightbox-save")
                Button { withAll { models.share { asking = $0 } } } label: { Signed("Share…", .share) }
            }
        }
        .buttonStyle(FoliumButtonStyle(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 57)
        .background(Color(0x2C3931), in: .rect(cornerRadius: 9))
        .part("lightbox-bar")
        .accessibilityElement(children: .contain)
    }

    private func withAll(_ run: @escaping () -> Void) {
        Task {
            await library.selectAll()
            run()
        }
    }
}

struct PhotoTile: View {
    let models: Models
    @Binding var asking: Asking?
    let index: Int
    /// A tile without a footer, for the adaptive grid.
    var size: CGSize?
    @State private var isHovered = false

    private var library: LibraryModel { models.library }
    private var item: GridPhoto? { library.item(at: index) }
    private var isSelected: Bool { item.map { library.selected.contains($0.capture) } ?? false }
    private var radius: CGFloat { size == nil ? 7 : 3 }
    /// The adaptive grid shows photos alone until one is pointed at or selected.
    private var showsMarks: Bool { size == nil || isHovered || isSelected }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: click) { picture }
                .buttonStyle(.plain)
                .accessibilityLabel(spokenName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .overlay(alignment: .bottomLeading) { check }
            if size == nil { footer }
        }
        .background(isSelected ? Color(0x3E322A) : Palette.card)
        .clipShape(.rect(cornerRadius: radius))
        .overlay {
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(isSelected || isLanded ? Palette.copper : .white.opacity(0.055),
                              lineWidth: isSelected || isLanded ? 2 : 1)
                .allowsHitTesting(false)
        }
        .onHover { isHovered = $0 }
        .onDrag { models.drag(index) } preview: { DragPicture(models: models, index: index) }
        .part("cell-\(index)")
        .contextMenu { PhotoMenu(models: models, asking: $asking, index: index) }
    }

    private func click() { models.click(index) }

    /// Whether a jump along the timeline is showing this photo.
    private var isLanded: Bool {
        library.landed.map { $0.index..<$0.index + $0.captures ~= index } ?? false
    }

    @ViewBuilder private var picture: some View {
        let picture = Picture(data: item.flatMap { library.thumbnails[$0.capture] }, isVideo: item?.hasVideo == true)
        Group {
            if let size {
                picture.frame(width: size.width, height: size.height)
            } else {
                picture.aspectRatio(1 / 0.67, contentMode: .fit)
            }
        }
        .opacity(item?.rejected == true ? 0.35 : 1)
        .overlay(alignment: .topLeading) {
            // A tile of the adaptive grid can be too narrow for both beside each other.
            let layout = size == nil ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            layout {
                if showsMarks || item?.hasVideo == true { badge }
                if showsMarks { series }
            }
            .padding(8)
        }
        .overlay(alignment: .topTrailing) {
            if item?.rejected == true {
                RejectionMark(index: index).padding(8)
            } else if item?.flagged == true {
                Icon(.flag, isFilled: true)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .padding(8)
                    .opacity(showsMarks ? 1 : 0)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if item?.inLightbox == true {
                Icon(.lightbox, 14)
                    .foregroundStyle(Color(0xBCDFC4))
                    .frame(width: 23, height: 22)
                    .background(Color(0x16231D).opacity(0.93), in: .rect(cornerRadius: 6))
                    .padding(8)
                    .part("in-lightbox-\(index)")
            }
        }
        .foregroundStyle(.white)
        .contentShape(.rect)
    }

    @ViewBuilder private var badge: some View {
        if let badge = item?.badge {
            HStack(spacing: 3) {
                if item?.hasVideo == true && item?.hasImage == false { Icon(.video, 12) }
                if item?.edited == true { Icon(.adjust, 12).part("edited-\(index)") }
                Text(badge).font(.ui(10, .medium)).kerning(0.35)
            }
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background(Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
        }
    }

    /// Where the photo is among those in a row that look alike.
    @ViewBuilder private var series: some View {
        if let place = item?.seriesPlace {
            Text(place).font(.ui(10, .medium)).kerning(0.35).monospacedDigit().lineLimit(1).fixedSize()
                .padding(.horizontal, 5)
                .frame(height: 18)
                .background(Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
                .part("series-\(index)")
        }
    }

    /// Adds the photo to the selection without a key. It shows when it can be useful.
    @ViewBuilder private var check: some View {
        if isHovered || library.selected.count > 1 {
            Button { library.toggle(index) } label: {
                Icon(.check, 14)
                    .opacity(isSelected ? 1 : 0)
                    .foregroundStyle(Color(0x1A1E18))
                    .frame(width: 19, height: 19)
                    .background(isSelected ? Palette.copper : Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(isSelected ? Palette.copper : .white.opacity(0.6))
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("check-\(index)")
            .padding(.leading, 8)
            .padding(.bottom, size == nil ? 6 : 8)
            .accessibilityLabel(isSelected ? "Take out of the selection" : "Add to the selection")
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text(item?.stem ?? " ").font(.ui(12)).foregroundStyle(isSelected ? Color(0xFFE5CE) : Palette.calm).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Stars(rating: Int(item?.rating ?? 0), part: "tile-\(index)") { stars in
                Task { await library.rate(stars, only: index) }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 30)
    }

    private var spokenName: String {
        guard let item else { return "Loading" }
        var words = [item.name, item.badge]
        if let place = item.seriesPlace { words.append("\(place) in a series") }
        if item.rating > 0 { words.append(counted(Int(item.rating), "star")) }
        if item.flagged { words.append("flagged") }
        if item.rejected { words.append("rejected") }
        if item.edited { words.append("edited") }
        if item.inLightbox { words.append("in the Lightbox") }
        return words.joined(separator: ", ")
    }
}

/// The cross on a photo that was rejected.
struct RejectionMark: View {
    let index: Int

    var body: some View {
        Icon(.close, 12)
            .foregroundStyle(Palette.ivory)
            .frame(width: 22, height: 22)
            .background(Color(0x121815).opacity(0.86), in: .circle)
            .part("rejected-\(index)")
    }
}

extension Models {
    /// What a click on a photo does. A second one soon after shows it large.
    @MainActor func click(_ index: Int) {
        navigator.steersTimeline = false
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if flags.contains(.command) {
            library.toggle(index)
        } else if flags.contains(.shift) {
            Task { await library.extend(to: index) }
        } else {
            library.select(index)
            if event?.clickCount == 2 { navigator.toggleQuickLook() }
        }
    }
}

/// What can be done with a photo, or with all selected photos if it is one of them.
struct PhotoMenu: View {
    let models: Models
    @Binding var asking: Asking?
    let index: Int

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    var body: some View {
        let item = library.item(at: index)
        let isOneOfSeveral = library.selected.count > 1 && item.map { library.selected.contains($0.capture) } == true
        entry("Quick Look", "Space") { library.select(index); navigator.toggleQuickLook() }
        entry("Compare", "C") { Task { await navigator.toggleCompare() } }
        entry("Select series", "S") { library.select(index); Task { await library.selectSeries() } }.disabled(item?.series == nil)
        entry("RAW and JPEG side by side", "⇧C") { library.select(index); models.toggleBeside() }
            .disabled(isOneOfSeveral || item?.hasRaw != true || item?.hasImage != true)
        entry("Edit photo", "E") { models.startEdit() }.disabled(isOneOfSeveral || item?.isVideo == true)
        Divider()
        entry((isOneOfSeveral ? library.isInLightbox : item?.inLightbox == true) ? "Remove from Lightbox" : "Add to Lightbox", "B") {
            Task { await library.toggleLightbox() }
        }
        entry("Add to album…") { asking = .album(.existing) }
        if case .album(let id, _) = library.scope, let album = models.albums.album(id) {
            // The rule would bring the photo back, so a Smart Album is told to keep it out.
            entry(album.smart ? "Keep out of this album" : "Take out of this album") {
                let photos = library.selected.sorted()
                Task { await models.albums.choose(album.smart ? .exclude : .unsaid, for: photos, in: album) }
            }
        }
        entry((isOneOfSeveral ? library.sum?.flagged == true : item?.flagged == true) ? "Unflag" : "Flag", "P") {
            Task { await library.toggleFlag() }
        }
        entry((isOneOfSeveral ? library.sum?.rejected == true : item?.rejected == true) ? "Take rejection back" : "Reject", "X") {
            Task { await library.toggleRejection() }
        }
        entry("Add keywords…") { asking = .keywords }
        Divider()
        entry("Show capture day") { models.showDay() }
        entry("Show on map") { navigator.open(ExplorePage.places) }
        entry("Inspect files") {
            navigator.showsInspector = true
            navigator.tab = .files
        }
        entry("Share selection…") { models.share(onlySelection: true) { asking = $0 } }
    }

    /// The keys work without the menu, so it only names them.
    private func entry(_ name: String, _ key: String? = nil, _ run: @escaping () -> Void) -> some View {
        Button(key.map { "\(name)  ·  \($0)" } ?? name) {
            library.include(index)
            run()
        }
    }
}

/// The widths of the list's columns after the name, for the width of the mockup. Their
/// text starts 8 points in.
private let listColumns: [(title: String, width: CGFloat)] =
    [("Format", 101.7), ("Captured", 119.6), ("Rating", 101.9), ("Source", 124.7), ("Archive", 135.8)]

/// The headings of the list. The catalog can sort by some of them, and only those are buttons.
struct ListHeader: View {
    let library: LibraryModel
    @Environment(\.home) private var home

    var body: some View {
        HStack(spacing: 0) {
            heading("Name").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(listColumns, id: \.title) {
                heading(home.isFolder && $0.title == "Archive" ? "" : $0.title).padding(.leading, 8).frame(width: $0.width, alignment: .leading)
            }
        }
        .font(.ui(11, .semibold))
        .foregroundStyle(Palette.quiet)
        .padding(.leading, 8)
        .frame(height: 36)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .background(Palette.canvas)
        .part("list-header")
    }

    @ViewBuilder private func heading(_ title: String) -> some View {
        if let order = order(of: title) {
            Button { Task { await library.sort(order) } } label: {
                Text(title).frame(height: 36).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Sort: \(order.title)")
            .accessibilityHint("Sorts by \(title.lowercased())")
            .part("list-\(title.lowercased())")
        } else {
            Text(title).accessibilityHidden(true)
        }
    }

    /// What a click on a heading sorts by.
    private func order(of title: String) -> LibraryOrder? {
        switch title {
        case "Name": .name
        case "Captured": library.view.order == .newest ? .oldest : .newest
        case "Rating": .rating
        case "Archive": .safety
        default: nil
        }
    }
}

struct ListRow: View {
    let models: Models
    @Binding var asking: Asking?
    let index: Int
    @State private var isHovered = false

    var body: some View {
        let library = models.library
        let item = library.item(at: index)
        let isSelected = item.map { library.selected.contains($0.capture) } ?? false
        Button { models.click(index) } label: { columns(item) }
            .buttonStyle(.plain)
            .accessibilityLabel(item.map { "\($0.name), \($0.isVideo ? "Video" : $0.badge)\(models.home.isFolder ? "" : ", " + copies($0))\($0.rejected ? ", rejected" : "")" } ?? "Loading")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            // The stars can be clicked by themselves.
            .overlay(alignment: .trailing) {
                Stars(rating: Int(item?.rating ?? 0)) { stars in
                    Task { await library.rate(stars, only: index) }
                }
                .padding(.leading, 8)
                .frame(width: listColumns[2].width, alignment: .leading)
                .padding(.trailing, listColumns[3].width + listColumns[4].width)
            }
            .background(isSelected ? Color(0x3B3229) : .white.opacity(isHovered ? 0.027 : 0))
            .overlay(alignment: .leading) { if isSelected { Palette.copper.frame(width: 3) } }
            .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
            .onHover { isHovered = $0 }
            .onDrag { models.drag(index) } preview: { DragPicture(models: models, index: index) }
            .contextMenu { PhotoMenu(models: models, asking: $asking, index: index) }
            .part("row-\(index)")
            .accessibilityElement(children: .contain)
    }

    /// Whether the list is there to say what became of these photos.
    private var asksWhy: Bool { models.library.scope == .section(.departed) }

    /// Says nothing in a first look, which has no archive.
    private func copies(_ item: GridPhoto) -> String { asksWhy ? item.fate : models.home.isFolder ? "" : item.copies }

    private func columns(_ item: GridPhoto?) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Picture(data: item.flatMap { models.library.thumbnails[$0.capture] }, isVideo: item?.hasVideo == true)
                    .frame(width: 52, height: 39)
                    .clipShape(.rect(cornerRadius: 4))
                    .opacity(item?.rejected == true ? 0.35 : 1)
                Text(item?.stem ?? " ").lineLimit(1).truncationMode(.middle)
                if item?.flagged == true { Icon(.flag, 12, isFilled: true) }
                if item?.rejected == true { RejectionMark(index: index) }
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            column(0, item.map { $0.isVideo ? "Video" : $0.badge } ?? "")
                .part("format-\(index)")
            column(1, item?.captured.map { DateMark(period: String($0.prefix(10)), index: 0, captures: 0, videos: 0).title() } ?? "No date")
            Color.clear.frame(width: listColumns[2].width, height: 1)
            column(3, item?.source ?? "")
            column(4, item.map(copies) ?? "", item?.isSafe == true && !(asksWhy && item?.loss != nil) ? Palette.sage : Palette.copper)
        }
        .font(.ui(12))
        .foregroundStyle(Palette.ivory)
        .padding(.leading, 8)
        .frame(height: 52)
        .contentShape(.rect)
    }

    private func column(_ index: Int, _ text: String, _ colour: Color = Palette.ivory) -> some View {
        Text(text).foregroundStyle(colour).lineLimit(1).padding(.leading, 8)
            .frame(width: listColumns[index].width, alignment: .leading)
    }
}

// MARK: Actions

/// What can be done with the selected photos.
struct ActionBar: View {
    let models: Models
    @Binding var asking: Asking?

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    var body: some View {
        @Bindable var navigator = navigator
        let count = library.selected.count
        HStack(spacing: 6) {
            Button { selectAll() } label: {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Palette.faint)
                    .overlay {
                        if count > 0 && count == library.total {
                            Icon(.check, 11)
                        } else if count > 1 {
                            Capsule().fill(Palette.quiet).frame(width: 7, height: 1.5)
                        }
                    }
                    .frame(width: 14, height: 14)
                    .frame(width: 23, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(library.total == 0)
            .help(isEverything ? "Keep first selected" : "Select all results")
            .accessibilityLabel(isEverything ? "Keep first selected" : "Select all results")
            .part("select-all")
            Text("\(count.formatted()) selected").font(.ui(12, .medium)).monospacedDigit().frame(minWidth: 60, alignment: .leading)
            if count > 0 {
                Palette.line.frame(width: 1, height: 16)
                action("Flag", .flag, "action-flag", 63) {
                    Task { await library.toggleFlag() }
                }
                action("Tag", .tag, "action-tag", 60) { asking = .keywords }
                action("Add to album", .plus, "action-album", 119) { asking = .album(.existing) }
                action(library.isInLightbox ? "In Lightbox" : "Lightbox", .lightbox, "action-lightbox",
                       library.isInLightbox ? nil : 91, isOn: library.isInLightbox) {
                    Task { await library.toggleLightbox() }
                }
            }
            Spacer(minLength: 8)
            if navigator.layout == .list {
                FileCount(library: library)
            } else {
                Icon(.uniform, 13).foregroundStyle(Palette.quiet)
                SizeSlider(value: $navigator.tileWidth)
                Icon(.uniform, 18).foregroundStyle(Palette.quiet)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 15)
        .frame(height: 51)
        .background(Palette.header)
        .overlay(alignment: .top) { Palette.line.frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
        .part("actions")
    }

    private var isEverything: Bool { library.total > 0 && library.selected.count == library.total }

    private func selectAll() {
        if isEverything {
            library.keepFirst()
        } else {
            Task { await library.selectAll() }
        }
    }

    private func action(_ name: String, _ sign: Glyph, _ part: String, _ width: CGFloat?, isOn: Bool = false,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Signed(name, sign)
                .font(.ui(13))
                .foregroundStyle(isOn ? Color(0xC0DDC6) : Palette.quiet)
                .padding(.horizontal, width == nil ? 10 : 0)
                .frame(width: width, height: 30)
                .background(isOn ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .part(part)
    }
}

/// How many files belong to everything in the list.
struct FileCount: View {
    let library: LibraryModel
    @State private var files: Int?

    private struct Question: Equatable {
        let view: LibraryView
        /// Nil until the search has its near words.
        let near: [NearWords]?
        let revision: UInt64?
    }

    var body: some View {
        Text(files.map { counted($0, "file") } ?? " ")
            .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
            .part("file-count")
            .task(id: Question(view: library.view, near: library.view.near, revision: library.revision)) {
                guard library.view.near != nil else { return }
                let count = await library.countFiles()
                if !Task.isCancelled { files = count }
            }
    }
}

/// The size of the tiles.
struct SizeSlider: View {
    @Binding var value: Double

    private static let width: CGFloat = 68

    var body: some View {
        let range = Navigator.tileWidths
        let share = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        ZStack(alignment: .leading) {
            Capsule(style: .circular).fill(Color(0x465149)).frame(height: 3)
            Circle().fill(Palette.ivory).frame(width: 11, height: 11).offset(x: share * (Self.width - 11))
        }
        .frame(width: Self.width, height: 30)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            let share = min(max(drag.location.x / Self.width, 0), 1)
            value = range.lowerBound + share * (range.upperBound - range.lowerBound)
        })
        .part("size")
        .accessibilityElement()
        .accessibilityLabel("Size of the photos")
        .accessibilityValue(share.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 20.0 : -20.0
            value = min(max(value + step, range.lowerBound), range.upperBound)
        }
    }
}
