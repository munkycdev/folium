import FoliumKit
import SwiftUI

/// The Catalog: the photos of a place, or a desk for importing or the archive.
struct CatalogScreen: View {
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        switch models.navigator.desk {
        case .importing: ImportScreen(model: models.importer)
        case .archive: SourcesScreen(models: models)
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
            if navigator.showsInspector && !navigator.isFocused { InspectorPanel(models: models, asking: $asking) }
        }
    }

    private var main: some View {
        VStack(spacing: 0) {
            if !navigator.isFocused {
                if navigator.showsFilters { FilterBar(models: models) }
                notices
                if !library.view.filters.isEmpty || !library.search.isEmpty { FilterChips(models: models) }
            }
            HStack(alignment: .top, spacing: 0) {
                PhotoGrid(models: models, asking: $asking) { head }
                if navigator.hasTimeline { TimelineStrip(library: library) }
            }
            .padding(.top, navigator.showsFilters ? 10 : 12)
            .frame(maxHeight: .infinity)
            ActionBar(models: models, asking: $asking)
        }
        .background(Palette.canvas)
        .overlay {
            switch navigator.overlay {
            case .quickLook: QuickLook(models: models)
            case .compare: CompareView(models: models)
            case nil: EmptyView()
            }
        }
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
    }
}

// MARK: Filters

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
            pill("Rating", filters.stars.map(Self.stars), "filter-rating", "Any rating", (1...5).map { (Self.stars($0), $0) }) {
                $0.stars = $1
            }
            pill("Archive", filters.archive?.rawValue, "filter-archive", "All states", ArchiveFilter.allCases.map { ($0.rawValue, $0) }) {
                $0.archive = $1
            }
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

    private static func stars(_ count: Int) -> String { count == 5 ? "5★" : "\(count)★ & up" }

    private func pill<Value>(_ name: String, _ chosen: String?, _ part: String, _ all: String,
                             _ options: [(String, Value)],
                             _ set: @escaping (inout GridFilters, Value?) -> Void) -> some View {
        Menu {
            Button(all) { Task { await library.narrow { set(&$0.filters, nil) } } }
            Divider()
            ForEach(options.indices, id: \.self) { index in
                Button(options[index].0) { Task { await library.narrow { set(&$0.filters, options[index].1) } } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name).font(.ui(12, .medium))
                Icon(.open, 12).foregroundStyle(Palette.quiet)
            }
            .foregroundStyle(chosen == nil ? Palette.calm : Palette.soft)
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

    private var library: LibraryModel { models.library }

    var body: some View {
        HStack(spacing: 4) {
            if !library.search.isEmpty {
                chip("“\(library.search)”") { Task { await library.find("") } }
            }
            ForEach(Array(library.view.filters.chips.enumerated()), id: \.offset) { _, chip in
                self.chip(chip.name) { Task { await library.narrow { chip.off(&$0.filters) } } }
            }
            Spacer()
            Button("Clear filters") {
                Task { await library.narrow { ($0.filters, $0.search) = (GridFilters(), "") } }
            }
            .part("clear-filters")
            if let rule = library.view.rule {
                Button { models.albums.startEditing(rule: rule, name: "") } label: {
                    HStack(spacing: 6) {
                        Icon(.sparkle, 14)
                        Text("Smart album")
                    }
                    .foregroundStyle(Palette.soft)
                }
                .padding(.leading, 14)
                .help("Save these filters as a Smart Album")
                .part("save-smart-album")
            }
        }
        .buttonStyle(.plain)
        .font(.ui(12.5))
        .foregroundStyle(Palette.quiet)
        .frame(height: 26)
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private func chip(_ name: String, _ off: @escaping () -> Void) -> some View {
        Button(action: off) {
            HStack(spacing: 9) {
                Icon(.close, 12)
                Text(name).font(.ui(12.5))
            }
            .foregroundStyle(Palette.soft)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Palette.chip, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .accessibilityLabel("Take off the filter \(name)")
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
            IconButton(name: library.pin == nil ? "Pin this view" : "Unpin this view", sign: .bookmark,
                       isOn: library.pin != nil, width: 26, height: 26, size: 15) {
                Task { await library.togglePin(named: models.pinName) }
            }
            .background(library.pin == nil ? .clear : Palette.tint, in: .rect(cornerRadius: 6))
            .part("bookmark")
            Button { Task { await navigator.toggleTimeline() } } label: {
                HStack(spacing: 7) {
                    Icon(.calendar, 14)
                    Text("Timeline").font(.ui(12, .medium))
                }
                .foregroundStyle(navigator.hasTimeline ? Palette.soft : Palette.quiet)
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
            OrderMenu(library: library)
        }
        .frame(height: 26)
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

    var body: some View {
        Menu {
            ForEach(LibraryOrder.all, id: \.self) { order in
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
            Text(library.view == LibraryView() ? "All photos" : "Matches")
                .font(.ui(16, .medium))
                .accessibilityAddTraits(.isHeader)
            Text(library.total.formatted()).font(.ui(12.5)).foregroundStyle(Palette.quiet).monospacedDigit()
            Spacer()
            Button { models.navigator.showInCatalog() } label: {
                HStack(spacing: 8) {
                    Icon(.uniform)
                    Text("View in Catalog").font(.ui(12.5, .medium))
                }
                .foregroundStyle(Palette.calm)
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
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var width: CGFloat = 779

    private var isExploring: Bool { navigator.module == .explore }
    private var gap: CGFloat { isExploring && navigator.layout == .adaptive ? 4 : 10 }
    private var rowGap: CGFloat { gap == 4 ? 4 : 13 }

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    private var columns: Int {
        navigator.layout == .list ? 1 : max(1, Int((width + gap) / (navigator.tileWidth + gap)))
    }

    var body: some View {
        if isExploring {
            // A scroll position holds on to the first photo, and would push the choices
            // above it off the screen whenever they change.
            ScrollViewReader { scroller in
                scroll.onChange(of: library.destination) {
                    guard let destination = library.destination else { return }
                    if destination.index == 0 {
                        scroller.scrollTo("page", anchor: .top)
                    } else {
                        scroller.scrollTo(row(of: destination), anchor: destination.onTop ? .top : nil)
                    }
                }
            }
        } else {
            scroll
                .scrollPosition($position)
                .onChange(of: library.destination) { follow() }
                // The first photo keeps its place on the screen otherwise, and hides what stands above it.
                .onChange(of: navigator.layout) { if library.position == 0 { position.scrollTo(point: .zero) } }
                // A grid that comes back finds its place again. Explore starts with its page.
                .onAppear { follow() }
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if isExploring {
                    head.padding(.bottom, 10)
                    ResultsTitle(models: models)
                } else {
                    SortRow(models: models, asking: $asking)
                }
                if library.total == 0 { empty } else { photos }
            }
            .padding(.leading, 18)
            .padding(.trailing, navigator.hasTimeline ? 8 : 18)
            .padding(.bottom, 14)
            .id("page")
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - (navigator.hasTimeline ? 26 : 36) }
        }
        .scrollIndicators(navigator.hasTimeline ? .hidden : .automatic)
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { shown in
            guard let first = shown.min(), let last = shown.max() else { return }
            let more = navigator.layout == .adaptive ? columns : 1
            Task { await library.look(at: first..<last + more) }
        }
        .onChange(of: columns, initial: true) { navigator.columns = columns }
        .accessibilityLabel("Photos")
    }

    private func follow() {
        guard let destination = library.destination else { return }
        if destination.index == 0 {
            position.scrollTo(point: .zero)
        } else {
            position.scrollTo(id: row(of: destination), anchor: destination.onTop ? .top : nil)
        }
    }

    private func row(of destination: LibraryModel.Destination) -> Int {
        navigator.layout == .adaptive ? destination.index / columns * columns : destination.index
    }

    @ViewBuilder private var photos: some View {
        switch navigator.layout {
        case .uniform:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                      spacing: rowGap) {
                ForEach(0..<library.total, id: \.self) { index in
                    PhotoTile(models: models, index: index)
                }
            }
            .scrollTargetLayout()
        case .adaptive:
            LazyVStack(spacing: gap) {
                ForEach(Array(stride(from: 0, to: library.total, by: columns)), id: \.self) { row in
                    justified(row)
                }
            }
            .scrollTargetLayout()
        case .list:
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(0..<library.total, id: \.self) { index in ListRow(models: models, index: index) }
                } header: { ListHeader() }
            }
            .scrollTargetLayout()
        }
    }

    /// A row of photos in their own shapes. A picture that has not arrived counts as 3:2.
    private func justified(_ row: Int) -> some View {
        let indices = Array(row..<min(row + columns, library.total))
        let shapes = indices.map { index in library.item(at: index).flatMap { library.shapes[$0.capture] } ?? 1.5 }
        let sum = shapes.reduce(0, +) + 1.5 * Double(columns - indices.count)
        let height = max(1, (width - gap * CGFloat(columns - 1)) / sum)
        return HStack(spacing: gap) {
            ForEach(Array(zip(indices, shapes)), id: \.0) { index, shape in
                PhotoTile(models: models, index: index, size: CGSize(width: height * shape, height: height))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(library.isLoading ? "Loading" : title, systemImage: "photo.on.rectangle")
        } description: {
            Text(explanation)
        }
        .frame(maxWidth: .infinity, minHeight: 420)
    }

    private var title: String {
        if !library.search.isEmpty { return "No name or keyword contains “\(library.search)”" }
        if !library.view.filters.isEmpty { return "No photo passes these filters" }
        return switch library.scope {
        case .section(.all): "No photos yet"
        case .section(.notArchived): "Nothing is missing"
        case .section(.lightbox): "The Lightbox is empty"
        case .album(_, undecided: true): "Everything could be decided"
        default: "No photos here"
        }
    }

    private var explanation: String {
        if !library.search.isEmpty || !library.view.filters.isEmpty { return "The photos are still there. Clear the filters to see them." }
        return switch library.scope {
        case .section(.all): "Import a card, or scan an archive drive that already holds photos."
        case .section(.notArchived): "Every file Folium knows about has a verified copy on the archive."
        case .section(.lightbox): "Press B to collect photos here from anywhere in the library."
        case .section(.flagged): "Press P to flag the selected photos."
        case .album(_, undecided: true): "The files say enough for this rule."
        case .album: "A Smart Album fills itself. For any other album, select photos and choose Add to album."
        default: "Photos appear here as soon as some belong."
        }
    }
}

struct PhotoTile: View {
    let models: Models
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
                .strokeBorder(isSelected ? Palette.copper : .white.opacity(0.055), lineWidth: isSelected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .onHover { isHovered = $0 }
        .part("cell-\(index)")
        .contextMenu {
            Button("Quick Look") { library.select(index); models.navigator.toggleQuickLook() }
            Button("Add to Lightbox") { library.select(index); Task { await library.toggleLightbox() } }
        }
    }

    private func click() {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.command) {
            library.toggle(index)
        } else if flags.contains(.shift) {
            Task { await library.extend(to: index) }
        } else {
            library.select(index)
        }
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
        .overlay(alignment: .topLeading) { if showsMarks || item?.hasVideo == true { badge } }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                if item?.inLightbox == true { Icon(.lightbox, 14) }
                if item?.flagged == true { Icon(.flag, isFilled: true) }
            }
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .padding(8)
            .opacity(showsMarks ? 1 : 0)
        }
        .foregroundStyle(.white)
        .contentShape(.rect)
    }

    @ViewBuilder private var badge: some View {
        if let badge = item?.badge {
            HStack(spacing: 3) {
                if item?.hasVideo == true && item?.hasImage == false { Icon(.video, 12) }
                Text(badge).font(.ui(10, .medium)).kerning(0.35)
            }
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background(Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
            .padding(8)
        }
    }

    /// Adds the photo to the selection without a key. It shows when it can be useful.
    @ViewBuilder private var check: some View {
        if isHovered || library.selected.count > 1 && isSelected {
            Button { library.toggle(index) } label: {
                Icon(.check, 14)
                    .opacity(isSelected ? 1 : 0)
                    .foregroundStyle(isSelected ? Palette.ink : .white)
                    .frame(width: 19, height: 19)
                    .background(isSelected ? Palette.sage : Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.6)) }
            }
            .buttonStyle(.plain)
            .padding(6)
            .accessibilityLabel(isSelected ? "Take out of the selection" : "Add to the selection")
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text(item?.stem ?? " ").font(.ui(12)).foregroundStyle(Palette.calm).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Stars(rating: Int(item?.rating ?? 0)) { stars in
                library.select(index)
                Task { await library.rate(stars) }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 30)
    }

    private var spokenName: String {
        guard let item else { return "Loading" }
        var words = [item.name, item.badge]
        if item.rating > 0 { words.append(counted(Int(item.rating), "star")) }
        if item.flagged { words.append("flagged") }
        if item.inLightbox { words.append("in the Lightbox") }
        return words.joined(separator: ", ")
    }
}

/// The widths of the list's columns after the name.
private let listColumns: [(title: String, width: CGFloat)] =
    [("Format", 90), ("Captured", 143), ("Rating", 137), ("Source", 117), ("Archive", 94)]

struct ListHeader: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("Name").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(listColumns, id: \.title) { Text($0.title).frame(width: $0.width, alignment: .leading) }
        }
        .font(.ui(11.5, .semibold))
        .foregroundStyle(Palette.quiet)
        .padding(.leading, 8)
        .frame(height: 40)
        .background(Palette.canvas)
        .accessibilityHidden(true)
    }
}

struct ListRow: View {
    let models: Models
    let index: Int

    var body: some View {
        let library = models.library
        let item = library.item(at: index)
        let isSelected = item.map { library.selected.contains($0.capture) } ?? false
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Picture(data: item.flatMap { library.thumbnails[$0.capture] }, isVideo: item?.hasVideo == true)
                    .frame(width: 52, height: 39)
                    .clipShape(.rect(cornerRadius: 3))
                Text(item?.stem ?? " ").lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            column(0, item?.badge ?? "")
            column(1, item?.captured.map { DateMark(period: String($0.prefix(10)), index: 0, captures: 0, videos: 0).title() } ?? "No date")
            Stars(rating: Int(item?.rating ?? 0)) { stars in
                library.select(index)
                Task { await library.rate(stars) }
            }
            .frame(width: listColumns[2].width, alignment: .leading)
            column(3, item?.source ?? "")
            column(4, item?.archived == true ? "Verified" : "Not yet")
                .foregroundStyle(item?.archived == true ? Palette.sage : Palette.copper)
        }
        .font(.ui(12.5))
        .foregroundStyle(Palette.calm)
        .padding(.leading, 8)
        .frame(height: 51)
        .background(isSelected ? Palette.copper.opacity(0.2) : .clear)
        .overlay(alignment: .leading) { if isSelected { Palette.copper.frame(width: 3) } }
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .contentShape(.rect)
        .onTapGesture {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.command) {
                library.toggle(index)
            } else if flags.contains(.shift) {
                Task { await library.extend(to: index) }
            } else {
                library.select(index)
            }
        }
        .part("row-\(index)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item?.name ?? "Loading")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func column(_ index: Int, _ text: String) -> some View {
        Text(text).lineLimit(1).frame(width: listColumns[index].width, alignment: .leading)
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
                        }
                    }
                    .frame(width: 14, height: 14)
                    .frame(width: 23, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Select all results")
            .accessibilityLabel("Select all results")
            .part("select-all")
            Text("\(count.formatted()) selected").font(.ui(12, .medium)).monospacedDigit().frame(minWidth: 60, alignment: .leading)
            Palette.line.frame(width: 1, height: 16)
            action("Flag", .flag, "action-flag", 63) {
                Task { await library.toggleFlag() }
            }
            action("Tag", .tag, "action-tag", 60) { asking = .keyword }
            album
            action("Lightbox", .lightbox, "action-lightbox", 91) {
                Task { await library.toggleLightbox() }
            }
            Spacer(minLength: 8)
            if let undo = library.undo {
                Button(undo.title) { Task { await library.undoLast() } }
                    .buttonStyle(.plain)
                    .font(.ui(12))
                    .foregroundStyle(Palette.soft)
            }
            if navigator.layout != .list {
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

    private func selectAll() {
        if library.selected.count == library.total {
            library.select(nil)
        } else {
            Task { await library.selectAll() }
        }
    }

    private func label(_ name: String, _ sign: Glyph) -> some View {
        HStack(spacing: 7) {
            Icon(sign)
            Text(name).font(.ui(13))
        }
        .foregroundStyle(Palette.quiet)
        .frame(height: 30)
        .contentShape(.rect)
    }

    private func action(_ name: String, _ sign: Glyph, _ part: String, _ width: CGFloat,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) { label(name, sign).frame(width: width) }
            .buttonStyle(.plain)
            .disabled(library.selected.isEmpty)
            .opacity(library.selected.isEmpty ? 0.5 : 1)
            .part(part)
    }

    private var album: some View {
        Menu {
            Button("New Album…") { asking = .newAlbum(with: library.selected.sorted()) }
            Divider()
            ForEach(models.albums.albums, id: \.id) { album in
                Button(album.name) {
                    Task { await models.albums.choose(.include, for: library.selected.sorted(), in: album) }
                }
            }
        } label: { label("Add to album", .plus).frame(width: 119) }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(library.selected.isEmpty)
        .opacity(library.selected.isEmpty ? 0.5 : 1)
        .part("action-album")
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
