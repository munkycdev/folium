import FoliumBindings
import FoliumKit
import SwiftUI

/// What the window asks for in a dialog.
enum Asking: Equatable {
    case album(AlbumTab)
    case albumName(Int64)
    /// New keywords for all selected photos.
    case keywords
    /// The keywords of the shown photo.
    case editKeywords
    case date
    case sources
    /// The folder that Folium only reads.
    case folder
    /// What the archive holds. The coverage of the sources can be folded.
    case archive(coverage: Bool)
    case albumDetails(Int64)
    case versionName(PhotoEdit)
    case maskName(Int64)
    /// Keeping light and color as a preset, and another name for one.
    case newPreset, presetName(OwnPreset)
    case export(PhotoEdit)
    /// Something that Folium does not have where it only reads.
    case onlyReading
    case help
    /// Files on the archive drive that can move.
    case identical, undated
    /// Which map the page Places shows.
    case map
    /// Whether the AI of macOS looks at the photos (ADR 034).
    case suggestedTags
    /// Who the faces of a group are, another name for somebody, and whether a name has to go for good (ADR 045).
    case whoIsThis(WhoIsThis), personName(Int64), erasePerson(Int64, String)
    /// Shared albums (ADR 030).
    case share(Sharing)
    /// When these photos were taken. `fromList` leads back to the undated photos.
    case addDate([Int64], fromList: Bool)
}

extension Asking {
    var isList: Bool { self == .identical || self == .undated }
}

enum AlbumTab: String, CaseIterable, Identifiable {
    case existing = "Existing", new = "New album", smart = "Smart album"
    var id: Self { self }
}

/// The top of a dialog.
struct DialogHead: View {
    let eyebrow: String
    let title: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(eyebrow).lineLimit(1).frame(height: 14.7)
            Text(title).font(.display(27)).kerning(-0.68).lineLimit(1).frame(height: 32.9)
                .accessibilityAddTraits(.isHeader)
                .part("dialog-title")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            IconButton(name: "Close", sign: .close, size: 20, action: close).part("dialog-close")
        }
    }
}

/// The small questions of the window.
struct Dialog: View {
    @Binding var asking: Asking?
    let models: Models

    var body: some View {
        if asking == .share(.quit) {
            box(width: Sharing.quit.width) { ShareDialog(sharing: .quit, asking: $asking, models: models, limit: $0) }
        } else if let editing = models.albums.editing {
            // Groups inside groups need more room than a question.
            box(width: 640) { limit in
                RuleEditor(model: models.albums, last: editing, limit: limit) { id in
                    Task { await models.navigator.show(.album(id)) }
                }
            }
        } else if let picker = models.importer.picker {
            box(width: 820) { ItemPicker(model: models.importer, picker: picker, height: $0) }
        } else if let asking {
            if case .share(let sharing) = asking {
                box(width: sharing.width) { ShareDialog(sharing: sharing, asking: $asking, models: models, limit: $0) }
            } else {
                let isNotHere = models.home.isFolder && asking.isMissing(inFirstLook: models.isFirstLook)
                box(width: asking == .help ? 820 : asking.isList && !isNotHere ? 640 : 500) { limit in
                    if isNotHere {
                        VStack(alignment: .leading, spacing: 0) { OnlyReadingDialog(asking: asking, isFirstLook: models.isFirstLook, close: close) }.padding(25)
                    } else if asking == .folder, let own = models.own {
                        FolderDialog(own: own, models: models, limit: limit, close: close)
                    } else if case .archive = asking {
                        ArchiveDialog(asking: $asking, models: models, limit: limit)
                    } else if asking == .identical {
                        IdenticalDialog(asking: $asking, models: models, limit: limit)
                    } else if asking == .undated {
                        UndatedDialog(asking: $asking, models: models, limit: limit)
                    } else {
                        VStack(alignment: .leading, spacing: 0) { question(asking) }.padding(25)
                    }
                }
            }
        }
    }

    /// The content learns how high it may be.
    private func box(width: CGFloat, @ViewBuilder _ content: @escaping (CGFloat) -> some View) -> some View {
        GeometryReader { space in
            Layer {
                content((space.size.height * 0.91).rounded())
                    .font(.ui(14))
                    .frame(width: min(width, space.size.width * 0.96))
                    .box(Palette.dialog)
                    .part("dialog")
                    .accessibilityElement(children: .contain)
            }
        }
    }

    @ViewBuilder private func question(_ asking: Asking) -> some View {
        switch asking {
        case .album(let tab): AlbumDialog(models: models, tab: tab, close: close)
        case .albumName(let id): RenameDialog(models: models, album: id, close: close)
        case .versionName(let version):
            NameDialog(kind: "version", old: version.name ?? "", close: close) { models.edit.changeName(of: version, to: $0) }
        case .newPreset: PresetDialog(edit: models.edit, close: close)
        case .presetName(let own):
            NameDialog(kind: "preset", old: own.name, close: close, obstacle: { models.edit.obstacle(toPreset: $0, of: own.id) }) {
                models.edit.changeName(of: own, to: $0)
            }
        case .maskName(let id):
            NameDialog(kind: "mask", old: models.edit.values[mask: id].name, close: close) { models.edit.changeName(ofMask: id, to: $0) }
        case .export(let version): ExportDialog(model: models.export, version: version, close: close)
        case .albumDetails(let id): AlbumDetailsDialog(models: models, album: id, close: close)
        case .keywords: KeywordsDialog(models: models, close: close)
        case .editKeywords: EditKeywordsDialog(models: models, close: close)
        case .date: DateDialog(models: models, close: close)
        case .sources: SourcesDialog(close: close) { self.asking = .archive(coverage: true) }
        case .archive, .identical, .undated, .folder, .onlyReading, .share: EmptyView()
        case .addDate(let photos, let fromList):
            AddDateDialog(models: models, photos: photos) { self.asking = fromList ? .undated : nil }
        case .map: MapSettingsDialog(map: models.map, close: close)
        case .whoIsThis(let question): WhoIsThisDialog(models: models, question: question, close: close)
        case .personName(let id): if let person = models.people.person(id) { PersonNameDialog(people: models.people, person: person, close: close) }
        case .erasePerson(let id, let name): ErasePersonDialog(people: models.people, person: id, name: name, close: close)
        case .suggestedTags: SuggestedTagsDialog(tagging: models.tagging, close: close)
        case .help: Guide(archive: models.isFirstLook ? Guide.firstLook : models.home.isFolder ? Guide.folder : nil, close: close)
        }
    }

    private func close() { asking = nil }
}

/// A line of text in a dialog. It has the focus from the start.
struct Field: View {
    let name: String
    let prompt: String
    @Binding var text: String
    var part = "dialog-field"
    /// Shows dots instead of what is typed.
    var isSecret = false
    /// Another number gives it the focus again.
    var turn = 0
    /// Whether it has the focus at the beginning.
    var isFirst = true
    let done: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).frame(height: 19.6)
            Group {
                if isSecret {
                    SecureField(name, text: $text, prompt: Text(verbatim: ""))
                } else {
                    TextField(name, text: $text, prompt: Text(verbatim: ""))
                }
            }
                .textFieldStyle(.plain)
                .hint(prompt, isShown: text.isEmpty, Color(0x8A968D), 14)
                .focused($isTyping)
                .onSubmit(done)
                .padding(.horizontal, 13)
                .frame(height: 41.6)
                .background(Color(0x151A17), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.133)) }
                .overlay {
                    if isTyping { RoundedRectangle(cornerRadius: 9).stroke(Palette.copper, lineWidth: 2).padding(-3) }
                }
                .part(part)
        }
        .task(id: turn) {
            guard isFirst else { return }
            // SwiftUI turns the first requests down while a slow Mac still puts up the dialog.
            for _ in 1...40 where !isTyping {
                isTyping = true
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// A sentence of a dialog.
struct Words: View {
    let text: String
    let size: CGFloat
    /// How high a line is, for the size of its text.
    let line: CGFloat
    init(_ text: String, size: CGFloat = 14, line: CGFloat = 1.55) {
        (self.text, self.size, self.line) = (text, size, line)
    }

    /// What a line of the mockup has more than one of macOS, which adds it only between lines.
    private var extra: CGFloat { size * line - (size * 1.2).rounded(.up) }

    var body: some View {
        Text(text).font(.ui(size)).foregroundStyle(Palette.quiet).lineSpacing(extra)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, extra / 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small pictures of the selected photos.
private struct Covers: View {
    let library: LibraryModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(library.firstSelected(6), id: \.self) { capture in
                SmallPicture(library: library, capture: capture)
                    .frame(width: 62, height: 44)
                    .clipShape(.rect(cornerRadius: 4))
            }
            if library.selected.count > 6 {
                Text("+ \((library.selected.count - 6).formatted())").font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
            }
        }
    }
}

/// The one thing a dialog is for, at its foot. It looks the same before anything is typed.
struct Finish: View {
    let title: String
    let sign: Glyph
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button(action: action) { Signed(title, sign) }
                .buttonStyle(.foliumPrimary)
                .part("dialog-done")
        }
    }
}

// MARK: Keywords

private struct KeywordsDialog: View {
    let models: Models
    let close: () -> Void
    @State private var text = ""

    private var library: LibraryModel { models.library }

    var body: some View {
        DialogHead(eyebrow: counted(library.selected.count, "selected item"), title: "Add keywords", close: close)
        Covers(library: library).padding(.top, 15)
        Field(name: "Keywords, separated by commas", prompt: "Coast, landscape, family", text: $text, done: save)
            .padding(.top, 16)
        Flow {
            ForEach(suggestions, id: \.self) { word in
                Button { add(word) } label: {
                    Signed(word, .plus)
                        .font(.ui(12))
                        .foregroundStyle(Color(0xC5DFCA))
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 24.8)
                        .background(Palette.chip, in: .rect(cornerRadius: 5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add “\(word)”")
            }
        }
        .padding(.top, 16)
        .part("dialog-suggestions")
        Words("Keywords are stored in the catalog. Source files stay untouched.", size: 12).padding(.top, 11)
        Finish(title: "Apply keywords", sign: .check, action: save).padding(.top, 20)
    }

    private var words: [String] { LibraryModel.keywords(in: text) }

    /// Those in use, and a few to start with.
    private var suggestions: [String] {
        let here = Set(((library.sum?.keywords ?? library.details?.keywords ?? []) + words).map { $0.lowercased() })
        var some: [String] = []
        for word in models.albums.choices.keywords + ["Landscape", "Family", "Travel", "Portfolio"]
        where !here.contains(word.lowercased()) && !some.contains(where: { $0.lowercased() == word.lowercased() }) {
            some.append(word)
        }
        return Array(some.prefix(4))
    }

    private func add(_ word: String) { text = (words + [word]).joined(separator: ", ") }

    private func save() {
        guard !words.isEmpty else { return }
        let words = words
        Task { await library.addKeywords(words) }
        close()
    }
}

private struct EditKeywordsDialog: View {
    let models: Models
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        DialogHead(eyebrow: models.library.details?.files.first?.name ?? "", title: "Edit keywords", close: close)
        Words("Separate keywords with commas. Only this catalog record will change.").padding(.top, 11)
        Field(name: "Keywords", prompt: "", text: $text, done: save).padding(.top, 15)
            .onAppear { text = (models.library.details?.keywords ?? []).joined(separator: ", ") }
        Finish(title: "Save keywords", sign: .check, action: save).padding(.top, 36)
    }

    private func save() {
        let words = LibraryModel.keywords(in: text)
        Task { await models.library.replaceKeywords(with: words) }
        close()
    }
}

// MARK: Albums

private struct AlbumDialog: View {
    let models: Models
    @State var tab: AlbumTab
    let close: () -> Void
    @State private var name = ""
    /// A click on a button takes the focus from the name.
    @State private var nameTurn = 0

    private var library: LibraryModel { models.library }
    private var albums: AlbumsModel { models.albums }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogHead(eyebrow: "Private library", title: "Add to album", close: close)
        HStack(spacing: 0) {
            ForEach(AlbumTab.allCases) { tab in
                let isOn = tab == self.tab
                Button { self.tab = tab } label: {
                    Text(tab.rawValue)
                        .font(.ui(12, .medium))
                        .foregroundStyle(isOn ? Palette.ivory : Palette.quiet)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(isOn ? Color(0x393F3A) : .clear, in: .rect(cornerRadius: 5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .part("album-tab-\(tab)")
            }
        }
        .padding(3)
        .background(Color(0x111512), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.063)) }
        .padding(.top, 18)
        switch tab {
        case .existing: existing
        case .new: new
        case .smart: smart
        }
    }

    private var several: String { counted(library.selected.count, "selected item") }

    @ViewBuilder private var existing: some View {
        let some = albums.albums.filter { !$0.smart }
        if library.selected.isEmpty {
            Words("Select photos first. Then choose the album they belong to.").padding(.top, 11)
        } else if some.isEmpty {
            Words("There is no handpicked album yet. Make one under New album.").padding(.top, 11)
        } else {
            Words("Add \(several) to a handpicked album.").padding(.top, 11).padding(.bottom, 15)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(some, id: \.id) { album in row(album).part("choose-\(album.name)") }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(some.count) * 54, 324))
        }
    }

    private func row(_ album: AlbumInfo) -> some View {
        Button {
            let photos = library.selected.sorted()
            Task { await albums.choose(.include, for: photos, in: album) }
            close()
        } label: {
            HStack(spacing: 10) {
                Picture(data: albums.albumCovers[album.id]).frame(width: 46, height: 34).clipShape(.rect(cornerRadius: 4))
                Text(album.name).font(.ui(13)).lineLimit(1)
                Spacer()
                Text((albums.counts[album.id]?.photos ?? 0).formatted()).font(.ui(12)).foregroundStyle(Palette.quiet)
                Icon(.plus)
            }
            .padding(10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add to \(album.name)")
    }

    @ViewBuilder private var new: some View {
        Words(library.selected.isEmpty ? "The album starts empty. Add photos to it whenever you want."
            : "Keep \(several) together.").padding(.top, 11)
        if !library.selected.isEmpty { Covers(library: library).padding(.top, 30) }
        Field(name: "Name", prompt: "Album name", text: $name, done: create).padding(.top, 16)
        Finish(title: "Create album", sign: .plus, action: create).padding(.top, 36)
    }

    @ViewBuilder private var smart: some View {
        if let rule = library.rule() {
            Words("Save all current filters. New matches join this private album automatically.").padding(.top, 11)
            VStack(alignment: .leading, spacing: 5) {
                Text("\(counted(library.total, "match", "matches")) now").font(.ui(14, .bold))
                Text(models.pinName).font(.ui(12)).foregroundStyle(Palette.quiet)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .padding(.top, 15)
            OnlySuggestedNote(library: library) { nameTurn += 1 }
            Field(name: "Name", prompt: "Album name", text: $name, turn: nameTurn) { save(rule) }.padding(.top, 15)
            Finish(title: "Save smart album", sign: .sparkle) { save(rule) }
                .overlay(alignment: .leading) {
                    QuietButton("Change the rule…", .adjust) {
                        albums.startEditing(rule: rule, name: trimmed)
                        close()
                    }
                }
                .padding(.top, 36)
        } else {
            Words("A Smart Album holds everything that passes its rule, and new matches join by themselves. Filter or search the photos first, or write a rule.")
                .padding(.top, 11)
            Finish(title: "Write a rule…", sign: .adjust) {
                albums.startEditing()
                close()
            }
            .padding(.top, 36)
        }
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        let (name, photos) = (trimmed, library.selected.sorted())
        Task {
            if let id = await albums.createAlbum(name, with: photos) {
                await models.navigator.show(.album(id))
            }
        }
        close()
    }

    private func save(_ rule: SmartRule) {
        guard !trimmed.isEmpty else { return }
        let name = trimmed
        Task {
            if let id = await albums.createSmartAlbum(name, rule: rule) { await models.navigator.show(.album(id)) }
        }
        close()
    }
}

private struct RenameDialog: View {
    let models: Models
    let album: Int64
    let close: () -> Void
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogHead(eyebrow: "Private library", title: "Rename album", close: close)
        Field(name: "Name", prompt: "Album name", text: $name, done: save).padding(.top, 15)
            .onAppear { name = models.albums.album(album)?.name ?? "" }
        Finish(title: "Save name", sign: .check, action: save).padding(.top, 36)
    }

    private func save() {
        guard !trimmed.isEmpty, let album = models.albums.album(album) else { return }
        let name = trimmed
        Task { await models.albums.changeName(of: album, to: name) }
        close()
    }
}

/// Another name for a version, a mask or a preset.
private struct NameDialog: View {
    let kind: String
    let old: String
    let close: () -> Void
    /// Why it cannot be this name.
    var obstacle: (String) -> String? = { _ in nil }
    let change: (String) -> Void
    @State private var name = ""

    var body: some View {
        DialogHead(eyebrow: "\(kind.capitalized)s", title: "Rename \(kind)", close: close)
        Field(name: "Name", prompt: "\(kind.capitalized) name", text: $name, done: save).padding(.top, 15)
            .onAppear { name = old }
        NameObstacle(text: obstacle(name))
        Finish(title: "Save name", sign: .check, action: save).padding(.top, 36)
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, obstacle(name) == nil else { return }
        change(name)
        close()
    }
}

/// What keeps a name from being saved.
private struct NameObstacle: View {
    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            Text(text).font(.ui(12)).foregroundStyle(Palette.copper).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
    }
}

/// Keeps the light and the color of the photo for others (ADR 037).
private struct PresetDialog: View {
    let edit: EditModel
    let close: () -> Void
    @State private var name = ""
    @State private var withExposure = true
    @State private var withBalance = true

    var body: some View {
        DialogHead(eyebrow: "Presets", title: "Save preset", close: close)
        Field(name: "Name", prompt: "Preset name", text: $name, done: save).padding(.top, 15)
        NameObstacle(text: edit.obstacle(toPreset: name))
        VStack(spacing: 10) {
            SwitchRow(title: "Include exposure", isOn: withExposure, help: "Off: each photo keeps its own", part: "preset-with-exposure") { withExposure.toggle() }
            SwitchRow(title: "Include temperature and tint", isOn: withBalance, help: "Off: each photo keeps its own", part: "preset-with-balance") { withBalance.toggle() }
        }
        .padding(.top, 18)
        NameObstacle(text: !edit.isReady ? "The photo is not ready." : keeps ? nil : "Nothing would be left in this preset. Include one of the two.")
        Text("With a switch off, each photo keeps its own. All other light and color settings are included and replace those of the photo. Crop, sharpening, noise and masks are not included.")
            .font(.ui(12)).foregroundStyle(Palette.quiet).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
        Finish(title: "Save preset", sign: .check, action: save).padding(.top, 26)
    }

    private var keeps: Bool { edit.keepsAnything(withExposure: withExposure, withBalance: withBalance) }

    private func save() {
        guard edit.obstacle(toPreset: name) == nil,
              edit.savePreset(name, withExposure: withExposure, withBalance: withBalance) else { return }
        close()
    }
}

/// What an album is, and what can be done with the whole of it.
private struct AlbumDetailsDialog: View {
    let models: Models
    let album: Int64
    let close: () -> Void
    @State private var rule: SmartRule?
    /// How many photos the rule finds without what was said by hand.
    @State private var found: Int?

    private var albums: AlbumsModel { models.albums }
    private var library: LibraryModel { models.library }

    var body: some View {
        if let info = albums.album(album) {
            let photos = Int(albums.counts[album]?.photos ?? 0)
            DialogHead(eyebrow: info.smart ? "Smart album" : "Handpicked album", title: info.name, close: close)
            Words(info.smart ? "This private album updates automatically when the rule matches."
                : "This album uses a handpicked selection. Adjusting membership leaves every file intact.")
                .padding(.top, 11)
            VStack(alignment: .leading, spacing: 3) {
                Text(info.smart ? rule?.summary(albums.choices) ?? "" : counted(photos, "item"))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 19.6)
                if info.smart, let found, found != photos {
                    Text("The rule alone finds \(found.formatted()). The album has \(photos.formatted()), because some were kept in or out by hand.")
                        .font(.ui(12)).foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .part("album-well")
            .padding(.top, 15)
            HStack {
                if info.smart {
                    Button { if let rule { open(rule) } } label: { Signed("Open rule as filters", .filter) }
                        .disabled(rule == nil)
                        .part("album-rule")
                    Button {
                        close()
                        albums.startEditing(info)
                    } label: { Signed("Edit rule…", .adjust) }
                        .disabled(rule == nil)
                        .part("album-edit-rule")
                } else {
                    Button { takeOut(of: info) } label: { Signed("Take selection out of album", .album) }
                        .disabled(!isShown || library.selected.isEmpty)
                        .help("Changes the album only. The photos stay in the library.")
                        .part("album-take-out")
                }
                Spacer()
                Button("Done", action: close).buttonStyle(.foliumPrimary).part("album-done")
            }
            .buttonStyle(.folium)
            .padding(.top, 14)
            .task { (rule, found) = await albums.rule(of: info) }
        }
    }

    /// Only then does the selection belong to it.
    private var isShown: Bool { library.scope == .album(album) }

    private func takeOut(of info: AlbumInfo) {
        let photos = library.selected.sorted()
        Task { await albums.choose(.unsaid, for: photos, in: info) }
        close()
    }

    private func open(_ rule: SmartRule) {
        let view = LibraryView(filtering: rule, albums.choices)
        Task { await models.navigator.show(view) }
        close()
    }
}

// MARK: Date

private struct DateDialog: View {
    let models: Models
    let close: () -> Void
    @State private var date = Date()

    var body: some View {
        DialogHead(eyebrow: "Capture date", title: "Go to a date", close: close)
        Words("A day without photos leads to the nearest one that has some. Your selection and filters stay.")
            .padding(.top, 11)
        MonthPicker(library: models.library, date: $date, done: go)
            .part("date-picker")
            .padding(.top, 15)
            .onAppear {
                // A mark can be a year, a month, a day or an hour. From the photos without a
                // date, it starts at the last one that has a date, or else today.
                let (now, marks) = (models.library.currentMark, models.library.marks)
                let mark = now?.period.isEmpty == false ? now : marks.last { !$0.period.isEmpty }
                guard let period = mark?.period.prefix(10) else { return }
                if let shown = try? Date(String(period + "2026-01-01".dropFirst(period.count)), strategy: Self.day) { date = shown }
            }
        Finish(title: "Go to date", sign: .calendar, action: go).padding(.top, 20)
    }

    private static let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

    private func go() {
        let wanted = date.formatted(Self.day)
        let models = models
        Task {
            guard let found = await models.library.go(toDay: wanted) else {
                return models.library.say("No photo here has a known date.")
            }
            models.navigator.showTimeline()
            if found != wanted, let day = try? Date(found, strategy: Self.day) {
                models.library.say("Nothing on that day. Showing \(day.formatted(date: .long, time: .omitted)).")
            }
        }
        close()
    }
}

// MARK: Sources

private struct SourcesDialog: View {
    let close: () -> Void
    let showCoverage: () -> Void

    var body: some View {
        DialogHead(eyebrow: "Read-only inventory", title: "Add a source", close: close)
        Words("This build works with synthetic media only. Folium will only ever read from a source, and each one waits for your permission.")
            .padding(.top, 11)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(["Apple Photos", "Google Photos", "OneDrive"], id: \.self) { name in
                HStack(spacing: 10) {
                    Icon(Sidebar.sign(for: name), 15).foregroundStyle(Palette.quiet)
                    Text(name).font(.ui(13, .bold))
                    Spacer()
                    Text("Not connected").font(.ui(12)).foregroundStyle(Palette.quiet)
                }
                .frame(height: 46)
                .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 10)
        Finish(title: "See the coverage", sign: .shield, action: showCoverage).padding(.top, 20)
    }
}

// MARK: Guide

private struct Guide: View {
    /// Takes the place of what is said about the archive.
    let archive: (String, String)?
    let close: () -> Void

    static let folder = ("Your folder stays as it is", "Folium only reads it, and it is no backup. The card below the sidebar says what was read and what was left out, and leads to another folder.")
    static let firstLook = ("This is a first look", FirstLookLine.words + " What you do here stays in the catalog of this first look.")
    private static let topics = [
        ("Collect in the Lightbox", "Press B to collect the selected photos. Open the Lightbox with ⇧⌘B, and compare them there or save them as an album. Taking a photo out only changes the Lightbox."),
        ("Make it yours", "Pin a view to keep it in the sidebar, and fold the sections you do not need. F, I and T show and hide the filters, the inspector and the timeline."),
        ("Browse by capture date", "Point at the timeline for a preview, or drag it to jump. Press D for an exact date, or ⇧T to go along it with the arrow keys. Double-click a year, a month or a day to see what is inside it."),
        ("Catalog a shoot", "Click a photo to inspect it. Use ⌘ or ⇧ to select several, and flag, rate, reject or tag them together. The More menu can go to the next photo after each rating."),
        ("Save a Smart Album", "Filter the photos, and choose Smart album above them. New matches join by themselves. You can still keep any photo in or out by hand."),
        ("Look closely", "Space opens Quick Look, L turns off the lights, and Z shows the actual size, which ⇧ and arrows move. C compares two photos, and Return keeps one. ⇧C shows RAW and JPEG."),
        ("Check the archive", "Choose Archive status in the sidebar. A file counts as archived only when its copy was read back and matched."),
        ("Originals stay", "Folium never deletes a photo or a video. Ratings, keywords and albums live in the catalog, and the files are only read."),
    ]
    private static let keys = "⌘ [ / ] history   /   B Lightbox   /   ⇧⌘B open it   /   F filters   /   ⇧F focus   /   G grid   /   ⌘K search   /   ⌘A all   /   0–5 rate   /   P flag   /   X reject   /   I inspector   /   T timeline   /   S series   /   C compare   /   ⇧C RAW and JPEG   /   E edit   /   ⇧⌘E export   /   Space preview   /   Z zoom   /   L lights   /   ⌘Z undo   /   ← → ↑ ↓ move   /   Esc back"

    var body: some View {
        DialogHead(eyebrow: "Folium · Your library", title: "A quick tour", close: close)
        Words("Photos are found through the catalog, so you can search, sort and rate while the \(archive == nil ? "drive" : "folder") is away.").padding(.top, 11)
        Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: Self.topics.count, by: 2)), id: \.self) { row in
                GridRow {
                    topic(row)
                    topic(row + 1)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 15)
        Words(Self.keys, size: 12).padding(.top, 11)
    }

    private func topic(_ index: Int) -> some View {
        let topic: (title: String, text: String) = index == 6 ? archive ?? Self.topics[6] : Self.topics[index]
        return VStack(alignment: .leading, spacing: 6) {
            Text(topic.title).font(.ui(15, .medium)).foregroundStyle(Palette.lit).frame(height: 19.5)
                .accessibilityAddTraits(.isHeader)
            Words(topic.text, size: 12, line: 1.4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .accessibilityElement(children: .combine)
    }
}
