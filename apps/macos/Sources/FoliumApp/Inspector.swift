import FoliumKit
import SwiftUI

/// Everything about the selected photo.
struct InspectorPanel: View {
    let models: Models
    @Binding var asking: Asking?
    @AppStorage("inspector width") private var width = 270.0
    @Environment(\.windowWidth) private var window

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }

    var body: some View {
        VStack(spacing: 0) {
            if let details = library.details, let first = details.files.first {
                tabs
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        InspectorHead(models: models, asking: $asking, details: details, first: first)
                            .padding(.vertical, 16)
                        if tab == .details && isSeveral {
                            SeveralTab(models: models, asking: $asking)
                        } else {
                            switch tab {
                            case .details: DetailsTab(models: models, asking: $asking, details: details, first: first)
                            case .files: FilesTab(models: models, asking: $asking, details: details)
                            case .versions: VersionsTab(models: models, asking: $asking)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
                .textSelection(.enabled)
            } else {
                Text("Select an item to inspect its files.")
                    .foregroundStyle(Palette.quiet)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity)
                    .frame(height: 127.6)
                    .part("inspector-empty")
                Spacer(minLength: 0)
            }
        }
        .frame(width: Navigator.width(width, in: Navigator.inspectorWidths, window: window) - 1)
        .background(Palette.inspector)
        .padding(.leading, 1)
        .background(Palette.line)
        .part("inspector")
        .overlay(alignment: .leading) {
            PanelEdge(panel: "inspector", width: $width, usual: 270, limits: Navigator.inspectorWidths, isLeading: false)
                .offset(x: -3)
        }
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private var isSeveral: Bool { library.selected.count > 1 }
    /// Versions belong to one photo.
    private var tab: InspectorTab { isSeveral && navigator.tab == .versions ? .details : navigator.tab }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(InspectorTab.allCases) { tab in
                let isOn = self.tab == tab
                let isOff = isSeveral && tab == .versions
                Button { navigator.tab = tab } label: {
                    Text(tab.title)
                        .font(.ui(13, .medium))
                        .foregroundStyle((isOn ? Palette.ivory : Palette.quiet).opacity(isOff ? 0.4 : 1))
                        .frame(maxWidth: .infinity)
                        .frame(height: 39)
                        .overlay(alignment: .bottom) { if isOn { Palette.sage.frame(height: 2) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(isOff)
                .part("tab-\(tab.rawValue)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }
}

/// A group of the inspector, with a line above it.
struct Block<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        // One view, so that a name or a frame around it adds no space between its parts.
        VStack(spacing: 0) {
            Palette.line.frame(height: 1)
            content.padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What the photos are called, their stars and flag, and the way to edit them. Every tab
/// starts with it.
private struct InspectorHead: View {
    let models: Models
    @Binding var asking: Asking?
    let details: LibraryDetails
    let first: LibraryFile

    private var library: LibraryModel { models.library }
    private var isSeveral: Bool { library.selected.count > 1 }
    private var rating: Int { isSeveral ? Int(library.sum?.rating ?? 0) : Int(details.rating) }
    private var isFlagged: Bool { isSeveral ? library.sum?.flagged ?? false : details.flagged }
    private var isRejected: Bool { isSeveral ? library.sum?.rejected ?? false : details.rejected }
    private var files: Int { isSeveral ? Int(library.sum?.files ?? 0) : details.files.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(name).font(.ui(16, .semibold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                    .part("photo-name")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if files > 1 {
                    Button { models.navigator.tab = .files } label: {
                        HStack(spacing: 7) {
                            Icon(.files, 13)
                            Text(counted(files, "file")).font(.ui(12))
                        }
                        .foregroundStyle(Palette.quiet)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .part("file-link")
                }
            }
            .frame(height: 22)
            HStack(spacing: 0) {
                Stars(rating: rating, size: 19, width: 23, height: 26, part: "star") { stars in
                    Task { await library.rate(stars) }
                }
                .part("stars")
                Spacer()
                IconButton(name: isRejected ? "Take rejection back · X" : "Reject · X", sign: .close, isOn: isRejected,
                           width: 30, height: 33, size: 13) {
                    Task { await library.toggleRejection() }
                }
                .part("reject")
                Button { Task { await library.toggleFlag() } } label: {
                    HStack(spacing: 7) {
                        Icon(.flag, 14, isFilled: isFlagged)
                        Text(isFlagged ? "Flagged" : "Flag").font(.ui(13, .medium))
                    }
                    .foregroundStyle(isFlagged ? Color(0xC0DDC6) : Palette.quiet)
                    .padding(.horizontal, 10)
                    .frame(width: isFlagged ? 91 : nil, height: 33)
                    .background(isFlagged ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part("flag")
                .accessibilityAddTraits(isFlagged ? .isSelected : [])
            }
            .frame(height: 33)
            .padding(.top, 7)
            Button {
                if isSeveral {
                    asking = .keywords
                } else if details.isVideo {
                    Task { await Parts.whileUnderway { await models.play() } }
                } else {
                    models.startEdit()
                }
            } label: {
                Signed(isSeveral ? "Tag selection" : details.isVideo ? "Play video" : "Edit photo",
                       isSeveral ? .tag : details.isVideo ? .video : .adjust)
                    .font(.ui(13, .semibold))
                    .foregroundStyle(Color(0xD0E6D6))
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(Palette.button, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(0x4D6654)) }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part(isSeveral ? "tag-selection" : details.isVideo ? "play-video" : "edit")
            .padding(.top, 13)
        }
    }

    private var name: String {
        isSeveral ? "\(library.selected.count.formatted()) items selected"
            : library.selectedIndex.flatMap { library.item(at: $0)?.name } ?? first.name
    }
}

/// One line of facts: what it is, and how much.
private struct Fact: View {
    let name: String
    let value: String
    var warns = false

    init(_ name: String, _ value: String, warns: Bool = false) {
        (self.name, self.value, self.warns) = (name, value, warns)
    }

    var body: some View {
        HStack {
            Text(name).foregroundStyle(Palette.quiet)
            Spacer()
            Text(value).foregroundStyle(warns ? Palette.copper : Palette.ivory).monospacedDigit()
        }
        .font(.ui(12))
        .frame(height: 16.8)
        .accessibilityElement(children: .combine)
    }
}

/// A keyword as it is shown. What a click does depends on where it is.
private struct Chip: View {
    let word: String

    var body: some View {
        Text(word).font(.ui(12)).foregroundStyle(Color(0xC5DFCA)).lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 24.8)
            .background(Palette.chip, in: .rect(cornerRadius: 5))
    }
}

/// The way to say when photos were taken whose files do not.
private struct AddDate: View {
    let models: Models
    @Binding var asking: Asking?
    let photos: [Int64]
    let isGiven: Bool

    var body: some View {
        HStack {
            Spacer()
            Button { asking = .addDate(photos, fromList: false) } label: {
                Text(isGiven ? "Change date…" : "Add date…")
                    .font(.ui(12, .medium)).foregroundStyle(Palette.soft).frame(height: 16.8).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("add-date")
        }
    }
}

/// What several photos add up to.
private struct SeveralTab: View {
    let models: Models
    @Binding var asking: Asking?
    /// Those of them without a date, or all that somebody gave one if none is without.
    @State private var undated: [Int64] = []
    @State private var isGiven = false

    private var library: LibraryModel { models.library }

    var body: some View {
        let sum = library.sum
        let (photos, videos) = (sum?.photos ?? 0, sum?.videos ?? 0)
        Block {
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle("Selection").frame(height: 14.7).padding(.bottom, 20)
                Fact("Photos", (photos - videos).formatted())
                Fact("Videos", videos.formatted())
                if !models.home.isFolder {
                    Fact("Files verified", sum?.files == 0 ? "No files left" : "\((sum?.verified ?? 0).formatted()) of \((sum?.files ?? 0).formatted())",
                         warns: sum.map { $0.verified < $0.files } ?? false)
                }
            }
            .part("selection-sum")
            .task(id: "\(library.selected.hashValue) \(library.revision ?? 0)") {
                let dates = await models.moves.dates(of: library.selected.sorted())
                (undated, isGiven) = dates.missing.isEmpty ? (dates.given, true) : (dates.missing, false)
            }
            if !undated.isEmpty, !models.home.isFolder {
                HStack {
                    Text("\(counted(undated.count, "photo")) \(isGiven ? "with a date that you gave" : "without a date")")
                        .font(.ui(12)).foregroundStyle(isGiven ? Palette.quiet : Palette.copper)
                    AddDate(models: models, asking: $asking, photos: undated, isGiven: isGiven)
                }
                .padding(.top, 7)
            }
        }
        Block {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle("Keywords")
                    Spacer()
                    IconButton(name: "Add keywords", sign: .plus, size: 17) { asking = .keywords }.part("add-keyword")
                }
                .frame(height: 32)
                if let words = sum?.keywords, !words.isEmpty {
                    Flow { ForEach(words, id: \.self) { Chip(word: $0) } }
                } else {
                    Text("No keywords yet").font(.ui(12)).foregroundStyle(Palette.quiet)
                }
                SuggestedTags(models: models)
            }
            .readsSuggestions(models)
        }
        VStack(spacing: 19) {
            Button { Task { await models.navigator.toggleCompare() } } label: { Signed("Compare first two", .compare) }
                .buttonStyle(FoliumButtonStyle(isWide: true))
                .part("compare-first")
            QuietButton("Keep first selected", .close) { library.keepFirst() }.part("keep-first")
        }
        .frame(maxWidth: .infinity)
    }
}

private struct DetailsTab: View {
    let models: Models
    @Binding var asking: Asking?
    let details: LibraryDetails
    let first: LibraryFile
    /// The photo, if somebody can say when it was taken.
    @State private var datable: Int64?

    private var library: LibraryModel { models.library }
    /// A RAW speaks for the photo. A JPEG fills in what the RAW leaves out.
    private var known: LibraryFile { details.files.first { $0.camera != nil } ?? first }

    var body: some View {
        Block { capture }
        Block { keywords }
        if !models.isFirstLook, let photo = library.selection { PeopleHere(models: models, photo: photo, asking: $asking) }
        if let photo = library.selection { Block { PhotoLocation(models: models, capture: photo, captured: details.captured) } }
        Block { locations }
        if !details.pairs.isEmpty || details.lacksMotion || !models.albums.albums.isEmpty {
            Block {
                VStack(alignment: .leading, spacing: 12) {
                    if details.lacksMotion {
                        Label("The motion of this Live Photo has not been found.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(Palette.copper)
                    }
                    ForEach(details.pairs, id: \.pairing) { PairChoice(model: library, pair: $0) }
                    if let capture = library.selection, library.selected.count == 1 {
                        AlbumMembership(model: models.albums, scope: library.scope, capture: capture)
                    }
                }
            }
        }
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Capture").frame(height: 15)
            HStack(spacing: 10) {
                Icon(.camera, 17)
                Text(known.camera ?? "Camera not recorded")
                    .font(.ui(13, .medium))
                    .foregroundStyle(known.camera == nil ? Palette.quiet : Palette.ivory)
            }
            .frame(height: 18)
            .padding(.top, 12)
            Text(known.lens ?? " ").font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                .frame(height: 18)
                .padding(.top, 6)
            exposure.padding(.top, 12)
            VStack(spacing: 7) {
                if let captured = details.captured {
                    Fact("Captured", PhotoTime.text(captured))
                } else {
                    Fact("Captured", "No date in the file", warns: true)
                }
                if let photo = datable, photo == library.selection, !models.home.isFolder {
                    AddDate(models: models, asking: $asking, photos: [photo], isGiven: details.captured != nil)
                }
                if let place = library.selectedIndex.flatMap({ library.item(at: $0) })?.seriesPlace {
                    HStack {
                        Text("\(place) in a series").font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit().part("series-place")
                        Spacer()
                        Button { Task { await models.navigator.compareSeries() } } label: {
                            Text("Compare").font(.ui(12, .medium)).foregroundStyle(Palette.soft).frame(height: 16.8).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .part("compare-series")
                    }
                }
                if let sized = files.first(where: { $0.width != nil }), let width = sized.width,
                   let height = sized.height {
                    Fact("Dimensions", "\(width) × \(height)")
                }
                Fact("File size", Int64(files.reduce(0) { $0 + $1.size }).formatted(.byteCount(style: .file)))
            }
            .padding(.top, 18)
            .task(id: "\(library.selection ?? 0) \(library.revision ?? 0) \(details.captured ?? "")") {
                guard let capture = library.selection else { return datable = nil }
                let dates = await models.moves.dates(of: [capture])
                datable = (dates.missing + dates.given).first
            }
        }
    }

    private var exposure: some View {
        let parts = known.settings?.components(separatedBy: " · ") ?? []
        return HStack(spacing: 0) {
            if parts.isEmpty {
                Text("Exposure not recorded").foregroundStyle(Palette.quiet).frame(maxWidth: .infinity)
            }
            ForEach(parts, id: \.self) { part in
                if part != parts.first {
                    Spacer(minLength: 0)
                    Color.white.opacity(0.12).frame(width: 1, height: 16)
                }
                Spacer(minLength: 0)
                Text(part).monospacedDigit().fixedSize()
                if part == parts.last { Spacer(minLength: 0) }
            }
        }
        .font(.ui(12))
        .foregroundStyle(Palette.ivory)
        .padding(.horizontal, 3)
        .frame(height: 35)
        .background(Palette.sunken, in: .rect(cornerRadius: 6))
        .part("exposure")
    }

    private var keywords: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                SectionTitle("Keywords")
                Spacer()
                IconButton(name: "Edit keywords", sign: .pencil, size: 14) { asking = .editKeywords }
                    .part("edit-keywords")
                IconButton(name: "Add keywords", sign: .plus, size: 17) { asking = .keywords }
                    .part("add-keyword")
            }
            .frame(height: 32)
            if details.keywords.isEmpty {
                Text("No keywords yet").font(.ui(12)).foregroundStyle(Palette.quiet)
            } else {
                Flow {
                    ForEach(details.keywords, id: \.self) { word in
                        Menu {
                            Button("Find “\(word)”") { Task { await library.find(word) } }
                            Button("Take Off") { Task { await library.takeOffKeyword(word) } }
                        } label: {
                            Chip(word: word)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
            }
            SuggestedTags(models: models)
        }
        .readsSuggestions(models)
    }

    /// What is left speaks for the photo. The files say for themselves what is gone.
    private var files: [LibraryFile] {
        let left = details.files.filter { $0.departed == nil }
        return left.isEmpty ? details.files : left
    }

    private var locations: some View {
        let places = Self.places(files)
        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("File locations").frame(height: 15).padding(.bottom, 10)
            ForEach(Array(places.enumerated()), id: \.element.name) { index, place in
                PlaceLine(name: place.name, isArchive: place.isArchive, state: place.state, colour: place.colour,
                          part: "place-\(index)", height: 27)
            }
            if let deleted = details.deleted {
                Text(deleted).font(.ui(12)).foregroundStyle(Palette.copper)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .part("place-deleted")
            }
            Button { models.navigator.tab = .files } label: {
                Signed(details.files.count == 1 ? "View file details"
                    : details.files.count == 2 ? "Inspect both files" : "Inspect all files", .forward)
                    .font(.ui(13, .medium))
                    .foregroundStyle(Palette.quiet)
                    .frame(height: 30)
                    .padding(.leading, 10)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("inspect-files")
            BesideButton(models: models)
        }
    }

    private struct Whereabouts {
        let name: String
        let isArchive: Bool
        let state: String
        let colour: Color
    }

    /// One line for each place. The least certain of its files speaks for it.
    private static func places(_ files: [LibraryFile]) -> [Whereabouts] {
        var names: [String] = []
        for place in files.flatMap(\.places) where !names.contains(place.storage) { names.append(place.storage) }
        return names.map { name in
            // A copy that was moved or made again is there under another name.
            let here = files.map { file in file.places.filter { $0.storage == name && !($0.onArchive && $0.state == .gone) } }
            let known = here.flatMap(\.telling)
            let isArchive = known.contains(where: \.onArchive)
            if let trouble = known.first(where: { $0.state != .seen && $0.state != .verified }) {
                return Whereabouts(name: name, isArchive: isArchive, state: trouble.state.explanation, colour: Palette.copper)
            }
            guard isArchive else {
                let lasts = known.contains(where: \.lasting)
                // A photo is as safe as the least safe of its files.
                let isNeeded = zip(files, here).contains { $0.needsItsCard && !$1.isEmpty }
                return Whereabouts(name: name, isArchive: false,
                                   state: lasts ? "Original" : isNeeded ? "Keep this card" : "Read from here",
                                   colour: lasts ? Palette.sage : isNeeded ? Palette.copper : Palette.quiet)
            }
            let isWhole = here.allSatisfy { $0.contains { $0.state == .verified } }
            let isOnly = files.contains(where: \.onlyCopy)
            return Whereabouts(name: name, isArchive: true, state: !isWhole ? "In part" : isOnly ? "Only known copy" : "Verified",
                               colour: isWhole && !isOnly ? Palette.sage : Palette.copper)
        }
    }
}

private struct FilesTab: View {
    let models: Models
    @Binding var asking: Asking?
    let details: LibraryDetails

    /// Several photos can have more files than a list like this helps with.
    private static let limit = 40

    var body: some View {
        let files = files
        ForEach(Array(files.prefix(Self.limit).enumerated()), id: \.offset) { index, file in
            Block { FileRow(file: file, part: "file-\(index)") }.part("file-\(index)")
        }
        if files.count > Self.limit {
            Text("and \(counted(files.count - Self.limit, "more file"))").font(.ui(12)).foregroundStyle(Palette.quiet)
                .padding(.bottom, 16)
        }
        if models.library.selected.count == 1 {
            if !details.companions.isEmpty {
                Text("Beside it\(details.companionsOnArchive || models.home.isFolder ? "" : " at its source"): \(details.companions.formatted(.list(type: .and)))")
                    .font(.ui(12)).foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
                    .part("companions")
            }
            ForEach(details.pairs, id: \.pairing) { PairChoice(model: models.library, pair: $0).padding(.bottom, 14) }
        }
        if !models.home.isFolder {
            Button { asking = .archive(coverage: false) } label: { Signed("Archive status", .drive) }
                .buttonStyle(FoliumButtonStyle(isWide: true))
                .part("files-archive")
        }
    }

    /// The RAW comes first, because the photo is called after it.
    private var files: [LibraryFile] {
        let library = models.library
        let all = library.selected.count > 1
            ? library.firstSelected(Self.limit + 1).flatMap { (try? library.folium.libraryDetails(capture: $0).files) ?? [] }
            : details.files
        guard library.selected.count == 1 else { return all }
        return all.filter { $0.kind == .raw } + all.filter { $0.kind != .raw }
    }
}

private struct VersionsTab: View {
    let models: Models
    @Binding var asking: Asking?
    @State private var listed = EditModel.Listed()
    @State private var photo: Int64?

    var body: some View {
        Block {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Versions").frame(height: 14.7)
                VStack(spacing: 0) {
                    VersionRow(title: "Original", isOn: listed.chosen == nil, part: "original") { choose(nil) }
                    ForEach(Array(listed.versions.enumerated()), id: \.element.id) { index, version in
                        VersionRow(title: listed.title(version), isOn: listed.chosen == version.id, part: "\(index)") {
                            choose(version)
                        } menu: {
                            Button("Export…") { asking = .export(version) }
                        }
                    }
                }
                .padding(.top, 12)
                Text(listed.versions.isEmpty ? "Originals stay unchanged. Versions that you save in Edit appear here."
                        : "Originals stay unchanged. The one you choose is shown in the Catalog.")
                    .font(.ui(12))
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .task(id: "\(models.library.selection ?? 0) \(models.library.revision ?? 0)") {
            guard let photo = models.library.selection else { return }
            let found = await models.edit.list(photo)
            if !Task.isCancelled { (listed, self.photo) = (found, photo) }
        }
    }

    private func choose(_ version: PhotoEdit?) {
        // The list may still be that of the photo before.
        guard let photo, photo == models.library.selection, version?.id != listed.chosen else { return }
        listed.chosen = version?.id
        models.edit.choose(version, for: photo)
    }
}

enum PhotoTime {
    /// "Oct 8, 2025 · 18:24", by the camera's own clock.
    /// Or only the day, if nobody knows the time.
    static func text(_ captured: String) -> String {
        let day = DateMark(period: String(captured.prefix(10)), index: 0, captures: 0, videos: 0)
        return captured.count > 10 ? "\(day.title()) · \(captured.dropFirst(11).prefix(5))" : day.title()
    }
}

struct PairChoice: View {
    let model: LibraryModel
    let pair: PossiblePair

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
            HStack(spacing: 14) {
                if pair.together != true {
                    Button("Same Photo") { Task { await model.answer(pair, together: true) } }
                }
                if pair.together != false {
                    Button("Keep Separate") { Task { await model.answer(pair, together: false) } }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.soft)
        }
        .font(.ui(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.sunken, in: .rect(cornerRadius: 6))
    }

    private var text: String {
        switch pair.together {
        case nil: "\(pair.otherName) looks like the same photo."
        case true? where pair.automatic:
            "Shown as one photo with \(pair.otherName) automatically: \(pair.basis)."
        case true?: "Shown as one photo with \(pair.otherName)."
        case false?: "Kept separate from \(pair.otherName)."
        }
    }
}

/// A place, and what is known of the copies there.
private struct PlaceLine: View {
    let name: String
    let isArchive: Bool
    let state: String
    let colour: Color
    let part: String
    /// Of a single line.
    let height: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                sign
                title.fixedSize()
                Spacer()
                words.fixedSize()
            }
            .frame(height: height)
            // What does not fit beside the name goes below it.
            HStack(alignment: .top, spacing: 10) {
                sign
                VStack(alignment: .leading, spacing: 2) {
                    title
                    words
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, (height - 15) / 2)
        }
        .font(.ui(12))
        .lineLimit(1)
        .part(part)
        .accessibilityElement(children: .combine)
    }

    private var sign: some View {
        Icon(isArchive ? .drive : Sidebar.sign(for: name), 15).foregroundStyle(Palette.quiet)
    }
    private var title: some View { Text(name).foregroundStyle(Palette.ivory).part(part + "-name") }
    private var words: some View {
        Text(state).foregroundStyle(colour).part(part + "-state")
    }
}

/// One file, with every place that holds it, and what makes its copy trustworthy.
struct FileRow: View {
    let file: LibraryFile
    let part: String
    @Environment(\.home) private var home

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(file.name).font(.ui(15, .semibold)).lineLimit(1).truncationMode(.middle).frame(height: 19.5)
            Text("\(Int64(file.size).formatted(.byteCount(style: .file))) · \(kind)")
                .font(.ui(12)).foregroundStyle(Palette.quiet)
                .frame(height: 15)
                .padding(.top, 3)
                .padding(.bottom, 12)
            ForEach(Array(file.places.enumerated()), id: \.offset) { index, place in
                PlaceLine(name: place.storage, isArchive: place.onArchive, state: state(place), colour: colour(place),
                          part: "\(part)-place-\(index)", height: 26.8)
            }
            ForEach(Array(file.places.filter(\.onArchive).enumerated()), id: \.offset) { _, place in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(place.storage) / \(place.path)").fixedSize(horizontal: false, vertical: true)
                    Text(proof(place))
                    if file.onlyCopy && place.state == .verified { only }
                }
                .font(.ui(12))
                .foregroundStyle(Palette.quiet)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.well, in: .rect(cornerRadius: 7))
                .padding(.top, 10)
            }
            if let warning = home.isFolder ? file.warningInFolder : file.warning {
                Text(warning).font(.ui(12, .bold)).foregroundStyle(Palette.copper)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            } else if file.places.count == 1 && !file.places[0].onArchive && file.places[0].state == .seen {
                only.padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var only: some View {
        Text("Only known location").font(.ui(12, .bold)).foregroundStyle(Palette.copper)
    }

    private var kind: String {
        switch file.kind {
        case .raw: "Camera RAW"
        case .image: "Image"
        case .video: "Video"
        default: "File"
        }
    }

    /// A card is emptied and used again, so it is neither good news nor bad.
    private func colour(_ place: FilePlace) -> Color {
        switch place.state {
        case .seen where !place.onArchive:
            place.lasting ? Palette.sage : file.needsItsCard ? Palette.copper : Palette.quiet
        case .verified: file.onlyCopy ? Palette.copper : Palette.sage
        case .aside where file.archived: Palette.quiet
        default: Palette.copper
        }
    }

    private func state(_ place: FilePlace) -> String {
        if place.state == .verified && file.onlyCopy { return "Only known copy" }
        guard place.state == .seen && !place.onArchive else { return place.state.explanation }
        return place.lasting ? "Original" : file.needsItsCard ? "Keep this card" : "Read from here"
    }

    /// A copy counts once it was read back and matched. Anything else says what it is.
    private func proof(_ place: FilePlace) -> String {
        guard place.state == .verified else { return place.state.explanation }
        guard let at = place.at else { return "Checksum matched" }
        let date = Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .omitted)
        return "Checksum matched · \(date)"
    }
}
