import FoliumKit
import SwiftUI

/// The places of the present module.
struct Sidebar: View {
    let models: Models
    @Binding var asking: Asking?
    @State private var wanted = ""
    @AppStorage("folded sections") private var folded = ""
    @AppStorage("sidebar width") private var width = 216.0
    @Environment(\.windowWidth) private var window

    private var navigator: Navigator { models.navigator }
    private var library: LibraryModel { models.library }
    private var albums: AlbumsModel { models.albums }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let isShared = navigator.module == .shared && !models.shares.albums.isEmpty
            if !isShared { field }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 13) {
                    switch navigator.module {
                    case .explore: explorePlaces
                    case .shared where isShared: SharedList(models: models)
                    default: catalogPlaces
                    }
                }
                .padding(.leading, 11)
                .padding(.trailing, 11)
                .padding(.top, isShared ? 15 : 13)
                .padding(.bottom, 16)
            }
            if isShared { EmptyView() } else if navigator.module != .catalog { lightbox } else if let own = models.own {
                FolderCard(own: own, models: models, asking: $asking)
            } else if !models.home.isFolder {
                DrivePanel(models: models, asking: $asking)
            }
        }
        .frame(width: Navigator.width(width, in: Navigator.sidebarWidths, window: window) - 1)
        .frame(maxHeight: .infinity)
        .background(Palette.side)
        .overlay(alignment: .trailing) { Palette.line.frame(width: 1).offset(x: 1) }
        .padding(.trailing, 1)
        .part("sidebar")
        .overlay(alignment: .trailing) {
            PanelEdge(panel: "sidebar", width: $width, usual: 216, limits: Navigator.sidebarWidths, isLeading: true)
                .offset(x: 3)
        }
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
    }

    private var lightbox: some View {
        Button { Task { await navigator.show(.section(.lightbox)) } } label: {
            HStack(spacing: 11) {
                Icon(.lightbox).foregroundStyle(Palette.quiet)
                Text("Lightbox").font(.ui(13, .medium))
                Spacer()
                if let count = library.tally?.lightbox, count > 0 {
                    Text(count.formatted()).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                }
                Text("B").font(.ui(11)).foregroundStyle(Palette.quiet).frame(width: 19, height: 20)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.12)) }
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 21)
            .frame(height: 49)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Palette.drive)
        .overlay(alignment: .top) { Palette.line.frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
        .modifier(PhotoTarget(models: models, place: .lightbox))
        .part("sidebar-lightbox-foot")
    }

    private var field: some View {
        HStack(spacing: 8) {
            Icon(.search, 14).foregroundStyle(Palette.quiet)
            TextField("Filter sidebar", text: $wanted, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.ui(12))
                .hint("Filter sidebar", isShown: wanted.isEmpty, Color(0x95A49A), 12)
                .disabled(asking != nil)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(.white.opacity(0.035), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.05)) }
        .part("sidebar-search")
        .padding(.horizontal, 13)
        .padding(.top, 14)
        .padding(.bottom, 1)
    }

    /// Whether the text in the field allows a name.
    private func fits(_ name: String) -> Bool {
        let wanted = wanted.trimmingCharacters(in: .whitespaces)
        return wanted.isEmpty || name.localizedStandardContains(wanted)
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder rows: () -> some View,
                         @ViewBuilder accessory: () -> some View = { EmptyView() }) -> some View {
        let names = folded.split(separator: "|").map(String.init)
        // Looking for something opens every section.
        let isOpen = !wanted.isEmpty || !names.contains(title)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Button {
                    let rest = names.filter { $0 != title }
                    folded = (isOpen ? rest + [title] : rest).joined(separator: "|")
                } label: {
                    HStack(spacing: 6) {
                        Icon(.open, 12)
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                        Text(title).font(.ui(11, .semibold)).kerning(0.2)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Palette.heading)
                    .padding(.leading, 6)
                    .frame(height: 23)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(isOpen ? "Open" : "Folded")
                .accessibilityAddTraits(.isHeader)
                accessory()
            }
            .frame(height: 23)
            .part("section-\(title.lowercased())")
            if isOpen { VStack(spacing: 0) { rows() } }
        }
    }

    private var pinned: some View {
        section("Pinned") {
            ForEach(Array(library.pins.filter { fits($0.name) }.enumerated()), id: \.element.id) { index, pin in
                PinRow(models: models, pin: pin, index: index)
            }
            if wanted.isEmpty && library.pins.isEmpty {
                Button { pinView() } label: {
                    HStack(spacing: 7) {
                        Icon(.bookmark, 14)
                        Text("Pin current view").font(.ui(12))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Palette.quiet)
                    .padding(.leading, 11)
                    .frame(height: 29)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part("pin-view")
            }
        } accessory: {
            if !library.pins.isEmpty { addButton("Pin current view", "add-pin", pinView) }
        }
    }

    private func pinView() {
        if library.pin == nil { Task { await library.togglePin(named: models.pinName) } }
    }

    // MARK: Catalog

    @ViewBuilder private var catalogPlaces: some View {
        pinned
        section("Library") {
            ForEach(LibrarySection.listed(in: library.tally, at: library.scope).filter { fits($0.title) }) { section in
                place(section.title, section.sign, .section(section),
                      library.tally.flatMap { section.count(in: $0) })
                    .modifier(PhotoTarget(models: models, place: section == .lightbox ? .lightbox : nil))
                    .part("sidebar-\(section.rawValue)")
            }
        }
        section("Sources") {
            ForEach((library.tally?.sources ?? []).filter { fits($0.label) }, id: \.id) { source in
                place(source.label, Self.sign(for: source.label), .source(source.id, source.label), source.photos)
            }
            if let archive = library.archive, fits(archive.name) {
                place(archive.name, .drive, .archive(archive.name), library.tally?.archived)
            }
            folders
        } accessory: {
            if !models.home.isFolder { addButton("Add read-only source", "add-source") { asking = .sources } }
        }
        section("Albums") {
            ForEach(albums.albums.filter { fits($0.name) }, id: \.id) { album in
                AlbumRow(album: album, models: models, asking: $asking)
            }
            if !albums.putAway.isEmpty && wanted.isEmpty { putAway }
        } accessory: {
            Menu {
                Button(library.selected.isEmpty ? "New Album…" : "Add to Album…") { asking = .album(library.selected.isEmpty ? .new : .existing) }
                Button("New Smart Album…") { albums.startEditing() }
            } label: {
                plus
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Create album")
            .accessibilityLabel("Create album")
            .part("add-album")
        }
        if !models.home.isFolder { archive }
    }

    @ViewBuilder private var archive: some View {
        section("Archive") {
            SidebarRow(title: "Archive status", sign: .drive, isSelected: false) { asking = .archive(coverage: false) }
                .part("sidebar-archive")
            SidebarRow(title: "Import", sign: .card, isSelected: navigator.desk == .importing) {
                navigator.open(.importing)
            }
            .part("sidebar-import")
        }
        SyntheticMacPanel(models: models)
    }

    private var plus: some View {
        Icon(.plus, 17).foregroundStyle(Palette.quiet)
            .frame(width: 32, height: 22).contentShape(.rect)
    }

    private func addButton(_ name: String, _ part: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { plus }
            .buttonStyle(.plain)
            .help(name)
            .accessibilityLabel(name)
            .part(part)
    }

    private func place(_ title: String, _ sign: Glyph, _ scope: LibraryScope, _ count: UInt32?) -> some View {
        SidebarRow(title: title, sign: sign, count: count,
                   isSelected: navigator.desk == nil && library.scope == scope) {
            Task { await navigator.show(scope) }
        }
    }

    /// The archive's folders are named after days, so a year opens its days.
    @State private var showsFolders = false
    @State private var openYears: Set<String> = []

    @ViewBuilder private var folders: some View {
        if fits("Capture folders") && !library.years.isEmpty {
            SidebarRow(title: "Capture folders", sign: .folder, isSelected: false, opens: showsFolders) {
                showsFolders.toggle()
            }
            .part("folders")
            if showsFolders {
                ForEach(library.years, id: \.day) { year in
                    let isOpen = openYears.contains(year.day)
                    let isShown = navigator.desk == nil && library.scope == .folder(year.day)
                    SidebarRow(title: year.day, sign: .calendar, count: year.captures, isSelected: isShown, opens: isOpen) {
                        // A second click folds it. The first one after a look at a day only comes back.
                        if isOpen && isShown { openYears.remove(year.day) } else { openYears.insert(year.day) }
                        Task { await navigator.show(.folder(year.day)) }
                    }
                    .part("folder-\(year.day)")
                    .padding(.leading, 12)
                    if isOpen { YearDays(year: year.day, library: library) { day in
                        place(DateMark(period: day.day, index: 0, captures: 0, videos: 0).stamp(), .folder,
                              .folder(day.day), day.captures)
                            .part("folder-\(day.day)")
                            .padding(.leading, 24)
                    } }
                }
            }
        }
    }

    private var putAway: some View {
        DisclosureGroup("Put away") {
            ForEach(albums.putAway, id: \.id) { album in
                Button("Bring Back “\(album.name)”") { Task { await albums.bringBack(album) } }
                    .buttonStyle(.link)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.ui(11))
        .foregroundStyle(Palette.quiet)
        .padding(.horizontal, 11)
        .padding(.top, 4)
    }

    nonisolated static func sign(for source: String) -> Glyph {
        switch source {
        case "OneDrive": .cloud
        case "Apple Photos": .apple
        case "Google Photos": .google
        default: .card
        }
    }

    // MARK: Explore

    @ViewBuilder private var explorePlaces: some View {
        pinned
        ForEach(ExplorePage.sections, id: \.title) { group in
            section(group.title) {
                ForEach(group.pages.filter { fits($0.title) }) { page in
                    SidebarRow(title: page.title, sign: page.sign, isSelected: navigator.page == page,
                               isMarked: library.view.filters.finding(on: page) != nil) {
                        navigator.open(page)
                    }
                    .part("explore-\(page.rawValue)")
                }
            }
        }
    }
}

/// The days of a year that have photos. They are read when the year is opened.
private struct YearDays<Row: View>: View {
    let year: String
    let library: LibraryModel
    @ViewBuilder let row: (LibraryDay) -> Row
    @State private var days: [LibraryDay] = []

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(days, id: \.day) { row($0) }
        }
        .task(id: library.revision) { days = await library.days(inYear: year) }
    }
}

extension LibrarySection {
    var sign: Glyph {
        switch self {
        case .all: .photo
        case .flagged: .flag
        case .rejected: .close
        case .unrated: .star
        case .videos: .video
        case .raw: .camera
        case .lightbox: .lightbox
        case .notArchived: .drive
        case .departed: .close
        }
    }
}

extension LibraryScope {
    var sign: Glyph {
        switch self {
        case .section(let section): section.sign
        case .source(_, let name): Sidebar.sign(for: name)
        case .archive: .drive
        case .folder: .calendar
        case .album: .album
        case .rule: .sparkle
        case .shoot: .photo
        }
    }
}

extension ExplorePage {
    var sign: Glyph {
        switch self {
        case .home: .sparkle
        case .anniversary: .calendar
        case .recent: .again
        case .places: .place
        case .timeline: .clock
        case .people: .person
        case .trips: .trip
        case .subjects: .tag
        case .gear: .camera
        case .seasons: .leaf
        case .hours: .sun
        case .colours: .colours
        }
    }
}

struct SidebarRow: View {
    let title: String
    let sign: Glyph
    var count: UInt32?
    let isSelected: Bool
    /// Whether the rows below it are shown, for a row that has some.
    var opens: Bool?
    var picture: Data?
    /// Whether something was chosen there.
    var isMarked = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: picture == nil ? 9 : 10) {
                if let picture {
                    Picture(data: picture).frame(width: 24, height: 24).clipShape(.rect(cornerRadius: 4))
                } else {
                    Icon(sign).foregroundStyle(isSelected ? Palette.soft : Palette.quiet)
                }
                Text(title)
                    .font(.ui(13, isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Palette.ivory : Palette.calm)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count {
                    Text(count.formatted())
                        .font(.ui(11.5, isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Palette.soft : Color(0x9FADA3))
                        .monospacedDigit()
                }
                if isMarked { Circle().fill(Palette.copper).frame(width: 6, height: 6).padding(.trailing, 1) }
                if let opens {
                    Icon(.forward, 13)
                        .foregroundStyle(Palette.quiet)
                        .rotationEffect(.degrees(opens ? 90 : 0))
                }
            }
            .padding(.horizontal, 11)
            .frame(height: picture == nil ? 31 : 36)
            .background(.white.opacity(isSelected ? 0.082 : isHovered ? 0.035 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(.bottom, 1)
        .accessibilityLabel(title)
        .accessibilityValue(isMarked ? "Something is chosen" : count.map { counted(Int($0), "photo") } ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PinRow: View {
    let models: Models
    let pin: PinnedView
    let index: Int
    @State private var isHovered = false

    private var sign: Glyph {
        guard let view = LibraryView(pinned: pin.view) else { return .bookmark }
        if !view.filters.isEmpty || !view.search.isEmpty { return .search }
        if case .album = view.scope { return .album }
        return .photo
    }

    var body: some View {
        let isSelected = models.navigator.showsPhotos && models.library.pin == pin
        HStack(spacing: 0) {
            SidebarRow(title: pin.name, sign: sign,
                       isSelected: isSelected) {
                Task { await models.navigator.open(pin) }
            }
            .part("pin-\(index)")
            IconButton(name: "Unpin \(pin.name)", sign: .close, width: 24, height: 32, size: 13) {
                Task { await models.library.unpin(pin) }
            }
            .opacity(isHovered ? 1 : 0)
        }
        .onHover { isHovered = $0 }
    }
}

private struct AlbumRow: View {
    let album: AlbumInfo
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        SidebarRow(title: album.name, sign: album.smart ? .sparkle : .album, count: models.albums.counts[album.id]?.photos,
                   isSelected: isShown, picture: album.smart ? nil : models.albums.albumCovers[album.id]) {
            Task { await models.navigator.show(.album(album.id)) }
        }
        .modifier(PhotoTarget(models: models, place: album.smart ? nil : .album(album)))
        .part("album-\(album.name)")
        .contextMenu {
            if album.smart { Button("Edit Rule…") { models.albums.startEditing(album) } }
            Button("Album Details…") {
                Task {
                    await models.navigator.show(.album(album.id))
                    asking = .albumDetails(album.id)
                }
            }
            Button("Rename…") { asking = .albumName(album.id) }
            Button("Put Away") { Task { await models.albums.putAway(album) } }
        }
    }

    private var isShown: Bool {
        if case .album(let id, _) = models.library.scope { models.navigator.desk == nil && id == album.id } else { false }
    }
}

/// Coverage of known files. A click leads to what the scans have not established.
struct DrivePanel: View {
    let models: Models
    @Binding var asking: Asking?

    var body: some View {
        let archive = models.library.archive
        Button { asking = .archive(coverage: false) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(archive?.name ?? "Archive").font(.ui(13, .bold))
                    Spacer()
                    let asks = models.importer.waiting.isQuestion
                    Circle().fill(archive?.connected == true && !asks ? Palette.sage : Palette.copper).frame(width: 6, height: 6)
                    Text(asks ? "Needs you" : archive?.connected == true ? "Connected" : "Offline")
                        .font(.ui(12))
                        .foregroundStyle(Palette.quiet)
                }
                .frame(height: 18)
                GeometryReader { space in
                    Capsule(style: .circular).fill(Color(0x405047))
                    Capsule(style: .circular).fill(Palette.sage).frame(width: space.size.width * (archive?.share ?? 0))
                }
                .frame(height: 4)
                .padding(.top, 11)
                // A number stays with its noun.
                Text((archive?.queue ?? "").replacingOccurrences(of: " need", with: "\u{A0}need")).font(.ui(12)).monospacedDigit()
                    .foregroundStyle(archive?.trouble ?? 0 > 0 ? Palette.copper : Palette.quiet)
                    // Two lines where one is too short for whole words.
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .part("drive-state")
                    .frame(minHeight: 17)
                    .padding(.top, 8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            // What may need two lines starts higher.
            .padding(.top, archive?.trouble ?? 0 > 0 ? 10 : 15)
            .frame(height: 90)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Palette.drive)
        .overlay(alignment: .top) { Palette.line.frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
        .part("drive")
        .help("Archive status · \(archive?.account ?? "")")
        .accessibilityLabel("Archive drive \(archive?.name ?? "")")
        .accessibilityValue("\(models.importer.waiting.isQuestion ? "Needs you" : archive?.connected == true ? "Connected" : "Offline"), \(archive?.account ?? "")")
    }
}

/// Stands in for the real devices. A shipping build has nothing like it.
struct SyntheticMacPanel: View {
    let models: Models
    @State private var isOpen = false

    var body: some View {
        let (importer, sources) = (models.importer, models.sources)
        VStack(spacing: 0) {
            SidebarRow(title: "Synthetic Mac", sign: .adjust, isSelected: false, opens: isOpen) { isOpen.toggle() }
            if isOpen { switches(importer, sources) }
        }
    }

    private func switches(_ importer: ImportModel, _ sources: SourcesModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No real card, drive or photo is used.").foregroundStyle(Palette.quiet)
            Button("Insert Card") { importer.simulateCardInserted() }.disabled(importer.card != nil)
            Button("Insert Another Card") { importer.simulateOtherCardInserted() }
            Button("Remove Card") { importer.simulateCardRemoved() }.disabled(importer.card == nil)
            Button("Connect Archive") { connect("field") }
            Button("Connect Another Drive") { connect("other") }
            Button("Disconnect Drive") { connect(nil) }
            Button("Connect Sources") { Task { await sources.simulateSources() } }
                .disabled(!sources.sources.isEmpty)
            Button("Deliver Missing Files") { Task { await sources.simulateGapsFilled() } }
                .disabled(sources.sources.isEmpty)
        }
        .buttonStyle(.link)
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.ui(11))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
    }

    private func connect(_ volume: String?) {
        models.importer.simulateArchive(volume)
        Task { await models.library.reload() }
    }
}
