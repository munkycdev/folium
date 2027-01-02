import FoliumBindings
import FoliumKit
import SwiftUI

extension FacesModel {
    /// The one for this start of the app. A first look only shows somebody's photos, and no more was asked for it.
    static func forThisStart(_ library: LibraryModel, isFirstLook: Bool) -> FacesModel {
        let isChecked = Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested
        // Folium as it is started from its source has no service that could look for faces, and no photos of anybody.
        if isFirstLook || isChecked || !InstalledApp.isThis {
            let finder = PretendFinder.shared
            return FacesModel(library: library, finder: finder, settings: Snapshot.settings, isOnAtFirst: !isChecked, isAllowed: !isFirstLook) { finder.mac }
        }
        return FacesModel(library: library, finder: FaceLink(service: InstalledApp.facesService), settings: Snapshot.settings) { .now }
    }
}

extension PretendFinder {
    static let shared = PretendFinder()
}

/// The page People & pets: what Folium does and how far it is, who has to be asked about, and everybody with a name. The page of
/// a person has the photos in which somebody confirmed that person, and apart from them the faces that may be the same.
struct PeoplePage: View {
    let models: Models
    @Binding var asking: Asking?
    /// Which of the faces below "Is this Anna too?" are ticked. It belongs to those faces alone.
    @State private var ticks = Ticks()

    private var people: PeopleModel { models.people }
    private var faces: FacesModel { models.faces }
    private var library: LibraryModel { models.library }
    private var open: Int64? { library.view.filters.person }

    private struct Question: Equatable {
        let person: Int64?
        let revision: UInt64?
        let isOn: Bool
    }

    var body: some View {
        Group {
            if models.isFirstLook {
                PageNote(title: "Not in a first look", detail: "A first look only shows your photos. The installed app can look for people.")
            } else if let open {
                page(of: open)
            } else {
                everybody
            }
        }
        .task(id: Question(person: open, revision: library.revision, isOn: faces.isOn)) { await people.load(open) }
    }

    private func show(_ person: Int64?) { Task { await library.narrow { $0.filters.person = person } } }

    // MARK: Everybody

    private var everybody: some View {
        VStack(alignment: .leading, spacing: 0) {
            FacesStrip(faces: faces)
            if !people.questions.isEmpty {
                heading("Who is this?", "who-title")
                grid {
                    ForEach(Array(people.questions.prefix(6).enumerated()), id: \.offset) { index, question in
                        let face = question.shown.first
                        FacetCard(title: title(of: question), detail: "", count: question.photos,
                                  cover: face.flatMap { people.picture(of: $0, isWide: true) }, part: "who-\(index)") { asking = .whoIsThis(question) }
                            .task(id: face) { if let face { await people.makePicture(of: face, isWide: true) } }
                    }
                }
            }
            if !people.people.isEmpty {
                heading("People", "people-title")
                grid {
                    ForEach(Array(people.people.enumerated()), id: \.element.id) { index, person in
                        PersonCard(models: models, person: person, part: "person-\(index)") { show(person.id) }
                    }
                }
            }
            HStack(spacing: 10) {
                Text("macOS cannot tell one pet from another. A search for dog or cat finds them by their suggested tags.")
                    .font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1).part("pets-note")
                Spacer()
                if !people.off.isEmpty { namesOff }
            }
            .frame(height: 27)
            .padding(.horizontal, 4)
            .padding(.top, 14)
        }
        .padding(.bottom, -5)
    }

    private func title(of question: WhoIsThis) -> String {
        let about = question.about.compactMap { people.person($0)?.title }
        return about.isEmpty ? "Give a name" : about.joined(separator: ", ") + " or somebody else?"
    }

    private var namesOff: some View {
        Menu {
            ForEach(people.off, id: \.id) { one in
                Button("Bring Back \(one.name.title)") { Task { await people.take(one.name.title, one.id, off: false) } }
                Button("Erase \(one.name.title)…") { asking = .erasePerson(one.id, one.name.title) }
            }
        } label: {
            Text(counted(people.off.count, "name taken off", "names taken off")).font(.ui(12, .medium)).foregroundStyle(Palette.lit)
                .frame(height: 27).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .part("names-off")
    }

    private func heading(_ text: String, _ part: String) -> some View {
        Text(text).font(.ui(17, .medium)).accessibilityAddTraits(.isHeader)
            .frame(height: 22.1)
            .part(part)
            .padding(.top, 20)
            .padding(.bottom, 14)
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 13), count: 3), alignment: .leading, spacing: 16, content: content)
    }

    // MARK: Somebody

    @ViewBuilder private func page(of id: Int64) -> some View {
        let person = people.person(id)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { show(nil) } label: {
                    Signed("Everybody", .back)
                        .font(.ui(13, .medium)).foregroundStyle(Palette.lit)
                        .padding(.trailing, 10).frame(height: 33).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part("show-all")
                Spacer()
                if let person { PersonMenu(models: models, person: person, asking: $asking) }
            }
            if faces.isOn, let person, !people.maybe.isEmpty { too(person) }
        }
        .padding(.bottom, -7)
    }

    private func too(_ person: NamedPerson) -> some View {
        let shown = people.maybe
        let ticked = ticks.of(shown)
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Is this \(person.title) too?").font(.ui(14, .medium)).accessibilityAddTraits(.isHeader).part("maybe-title")
                Spacer()
                Text(counted(Int(person.maybe), "photo waits", "photos wait")).font(.ui(12)).foregroundStyle(Palette.quiet).part("maybe-count")
            }
            HStack(spacing: 9) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, face in
                    FaceTile(people: people, face: face, isTicked: ticked.contains(face), part: "face-\(index)") { ticks.toggle(face, of: shown) }
                        .frame(maxWidth: 80)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Text("Take the tick off everybody else.").font(.ui(12)).foregroundStyle(Palette.quiet)
                Spacer()
                Button("None of them") { Task { await people.refuse(shown, as: person.id) } }.buttonStyle(.folium).part("maybe-none")
                Button { Task { await people.say(.known(person.id), of: shown, ticked: ticked) } } label: {
                    Signed(ticked.count == shown.count ? "Yes" : "Yes, the \(ticked.count) ticked", .check)
                }
                .buttonStyle(.foliumPrimary)
                .disabled(ticked.isEmpty)
                .part("maybe-yes")
            }
        }
        .padding(14)
        .background(Palette.note, in: .rect(cornerRadius: 8))
        .part("maybe")
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

/// Everything is ticked at first. What was taken off belongs to the faces that are shown, and other faces begin anew.
struct Ticks: Equatable {
    private var shown: [FaceShown] = []
    private var off: Set<FaceShown> = []

    func of(_ faces: [FaceShown]) -> Set<FaceShown> { Set(faces).subtracting(faces == shown ? off : []) }

    mutating func toggle(_ face: FaceShown, of faces: [FaceShown]) {
        if faces != shown { (shown, off) = (faces, []) }
        if off.remove(face) == nil { off.insert(face) }
    }
}

/// What Folium does on this page, how far it is, and the switch for it.
private struct FacesStrip: View {
    let faces: FacesModel

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(said.title).font(.ui(14, .bold)).lineLimit(1).part("faces-state")
                Text(said.more).font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !faces.isOn, !faces.isForgotten {
                Button("Throw away what macOS keeps") { Task { await faces.forget() } }
                    .buttonStyle(.folium)
                    .help("What macOS keeps to compare faces. The names stay, and no photo is changed.")
                    .part("forget-faces")
            }
            Toggle(isOn: Binding { faces.isOn } set: { on in Task { await faces.turn(on: on) } }) { Text("Look for faces") }
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Palette.sage)
                .part("faces-switch")
        }
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 86)
        .background(Palette.note, in: .rect(cornerRadius: 8))
        .part("people-strip")
    }

    private static let what = "Folium looks for faces in all your photos, on this Mac only, also of people who were never asked. "
        + "The names that you give are kept in its catalog and in the backups of that."

    private var seen: String {
        guard let progress = faces.progress, progress.seen + progress.waiting > 0 else { return "" }
        return " · \(progress.seen.formatted()) of \(counted(Int(progress.seen + progress.waiting), "photo"))"
    }

    private var said: (title: String, more: String) {
        switch faces.state {
        case _ where !faces.isOn: ("Folium does not look for faces", "Turned on, Folium looks for faces in all your photos, on this Mac only. Whoever has a name keeps it and can be found.")
        case .off, .looking: ("Looking for faces" + seen, Self.what)
        case .finished where (faces.progress?.waiting ?? 0) > 0: ("Nearly all photos looked at" + seen, "macOS gave no answer for the rest. Folium tries again later. " + Self.what)
        case .finished: ("All photos looked at", Self.what)
        case .unplugged: ("Waits until the Mac is plugged in" + seen, Self.what)
        case .savingPower: ("Waits while Low Power Mode is on" + seen, Self.what)
        case .hot: ("Waits until the Mac has cooled down" + seen, Self.what)
        case .troubled: ("macOS gives no answer now" + seen, "Folium tries again by itself. " + Self.what)
        case .oldSystem: ("Needs macOS 27", "Older versions cannot tell people apart. If this Mac has macOS 27, Folium was built with an older Xcode. Names stay and can be found.")
        }
    }
}

/// Somebody with a name.
private struct PersonCard: View {
    let models: Models
    let person: NamedPerson
    let part: String
    let action: () -> Void

    var body: some View {
        // Somebody of whom only suggestions are left can be opened all the same.
        let isEmpty = person.photos == 0
        FacetCard(title: person.title, detail: person.maybe > 0 ? "\(person.maybe.formatted()) more to check" : isEmpty ? "Nobody is confirmed" : "All checked",
                  count: person.photos, cover: person.cover.flatMap { models.people.picture(of: $0, isWide: true) }, part: part, canBeEmpty: true, action: action)
            .task(id: person.cover) { if let face = person.cover { await models.people.makePicture(of: face, isWide: true) } }
    }
}

/// What can be done with a person.
private struct PersonMenu: View {
    let models: Models
    let person: NamedPerson
    @Binding var asking: Asking?

    private var people: PeopleModel { models.people }

    var body: some View {
        let others = people.people.filter { $0.id != person.id }
        Menu {
            Button("Rename…") { asking = .personName(person.id) }
            if !others.isEmpty {
                Divider()
                if others.count > 8 {
                    Menu("The Same as") { ForEach(others, id: \.id) { other in Button(other.title) { join(other) } } }
                } else {
                    ForEach(others, id: \.id) { other in Button("The Same as \(other.title)") { join(other) } }
                }
            }
            ForEach(person.joined, id: \.id) { one in
                Button("Not the Same as \(one.name.title)") { Task { await people.part(one, from: person) } }
            }
            Divider()
            Button("Take the Name Off") { Task { await people.take(person.title, person.id, off: true) } }
            Button("Erase the Name…") { asking = .erasePerson(person.id, person.title) }
        } label: {
            Signed("More", .more).font(.ui(13, .medium)).foregroundStyle(Palette.quiet).padding(.horizontal, 8).frame(height: 33).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(person.title)")
        .part("person-more")
    }

    private func join(_ other: NamedPerson) { Task { await people.join(person, with: other) } }
}

/// A face that can be ticked.
struct FaceTile: View {
    let people: PeopleModel
    let face: FaceShown
    let isTicked: Bool
    let part: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Picture(data: people.picture(of: face))
                .aspectRatio(1, contentMode: .fit)
                .opacity(isTicked ? 1 : 0.45)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { if isTicked { RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.copper, lineWidth: 2) } }
                .overlay(alignment: .bottomLeading) { PickerCheck(isChosen: isTicked).padding(5) }
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .accessibilityLabel(face.spot == nil ? "A photo without a face" : "A face")
        .accessibilityAddTraits(isTicked ? .isSelected : [])
        .task(id: face) { await people.makePicture(of: face) }
        .part(part)
    }
}

/// Asks who the faces are that macOS holds for one person.
struct WhoIsThisDialog: View {
    let models: Models
    let question: WhoIsThis
    let close: () -> Void
    @State private var ticks = Ticks()
    @State private var name = ""
    @State private var apart = ""
    /// Who was clicked. It counts only as long as the name is still that one's.
    @State private var clicked: Int64?
    @State private var isAnother = false

    private var people: PeopleModel { models.people }
    private var faces: [FaceShown] { question.shown }
    private var ticked: Set<FaceShown> { ticks.of(faces) }
    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var same: [NamedPerson] { people.called(typed) }
    private var known: NamedPerson? { same.first { $0.id == clicked } }

    /// Who it is, or nil while that is not clear.
    private var who: PeopleModel.Who? {
        if let known { return .known(known.id) }
        guard !typed.isEmpty else { return nil }
        if same.isEmpty { return .new(PersonName(name: typed, apart: "")) }
        let new = PersonName(name: typed, apart: apart.trimmingCharacters(in: .whitespacesAndNewlines))
        return isAnother && !new.apart.isEmpty && people.obstacle(to: new) == nil ? .new(new) : nil
    }

    var body: some View {
        DialogHead(eyebrow: faces.count == 1 ? "A face in this photo" : counted(Int(question.faces), "face that looks alike", "faces that look alike"), title: "Who is this?", close: close)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 6), spacing: 9) {
            ForEach(Array(faces.enumerated()), id: \.element) { index, face in
                FaceTile(people: people, face: face, isTicked: ticked.contains(face), part: "face-\(index)") { ticks.toggle(face, of: faces) }
            }
        }
        .padding(.top, 17)
        if faces.count > 1 {
            Text("Take the tick off everybody else. \(ticked.count) of \(faces.count) ticked.")
                .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit().padding(.top, 9)
        }
        Field(name: "Name", prompt: "Who is it?", text: $name, done: save).padding(.top, 13)
            .onChange(of: name) { isAnother = false }
        let meant = people.meant(by: typed, about: question.about)
        if !meant.isEmpty, known == nil, same.isEmpty {
            HStack(spacing: 6) {
                ForEach(Array(meant.enumerated()), id: \.element.id) { index, person in
                    Button(person.title) { (name, clicked) = (person.name, person.id) }.buttonStyle(.folium).lineLimit(1).part("known-\(index)")
                }
            }
            .padding(.top, 9)
        }
        if !same.isEmpty, known == nil { sameOrNot }
        HStack(spacing: 8) {
            Button("Nobody I need to name") { finish { await people.leaveOut(faces.filter(ticked.contains)); return true } }
                .buttonStyle(.folium)
                .help("Folium does not ask about the ticked faces again.")
                .disabled(ticked.isEmpty)
                .part("leave-out")
            Spacer()
            Button(action: save) { Signed("Save name", .check) }
                .buttonStyle(.foliumPrimary)
                .disabled(who == nil || ticked.isEmpty)
                .part("dialog-done")
        }
        .padding(.top, 28)
    }

    private var sameOrNot: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(same.count == 1 ? "Is this the same \(same[0].name)?" : "Which \(typed) is this?").font(.ui(13, .medium)).part("same-question")
            HStack(spacing: 6) {
                ForEach(Array(same.prefix(4).enumerated()), id: \.element.id) { index, person in
                    Button(same.count == 1 ? "Yes, the same" : person.title) { clicked = person.id }.buttonStyle(.folium).part("same-\(index)")
                }
                Button("Somebody else") { isAnother = true }.buttonStyle(.folium).part("another-person")
            }
            if isAnother {
                Field(name: "A word that tells them apart", prompt: "Such as aunt, or a last name", text: $apart, part: "apart", done: save)
                if let why = people.obstacle(to: PersonName(name: typed, apart: apart)), !apart.isEmpty {
                    Text(why).font(.ui(12)).foregroundStyle(Palette.copper)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .padding(.top, 11)
    }

    private func save() {
        guard let who else { return }
        finish { await people.say(who, of: faces, ticked: ticked) }
    }

    /// The dialog stays if it could not be kept.
    private func finish(_ work: @escaping () async -> Bool) { Task { if await work() { close() } } }
}

/// Another name for somebody.
struct PersonNameDialog: View {
    let people: PeopleModel
    let person: NamedPerson
    let close: () -> Void
    @State private var name = ""
    @State private var apart = ""

    private var new: PersonName {
        PersonName(name: name.trimmingCharacters(in: .whitespacesAndNewlines), apart: apart.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        DialogHead(eyebrow: "People", title: "Rename person", close: close)
        Field(name: "Name", prompt: "Name", text: $name, done: save).padding(.top, 15)
            .onAppear { (name, apart) = (person.name, person.apart) }
        Field(name: "A word that tells them apart, if two have one name", prompt: "Not needed", text: $apart, part: "apart", isFirst: false, done: save).padding(.top, 13)
        if let why = people.obstacle(to: new, for: person.id) {
            Text(why).font(.ui(12)).foregroundStyle(Palette.copper).padding(.top, 8)
        }
        Finish(title: "Save name", sign: .check, action: save).padding(.top, 30)
    }

    private func save() {
        guard !new.name.isEmpty, people.obstacle(to: new, for: person.id) == nil else { return }
        let new = new
        Task { await people.giveName(person.id, to: new) }
        close()
    }
}

/// Asks before a name is gone for good.
struct ErasePersonDialog: View {
    let people: PeopleModel
    let person: Int64
    let name: String
    let close: () -> Void

    var body: some View {
        DialogHead(eyebrow: "People", title: "Erase this name?", close: close)
        Words("\(name) is erased from Folium's catalog, and that cannot be taken back. No photo is changed, and none is removed. Folium does not ask about these faces again.")
            .padding(.top, 11)
        Words("Older recovery points still have the name, and so has a catalog that was set aside when you brought one back. Albums, keywords and pins that you called so keep the word. If you only want the name out of sight, take it off instead.")
            .padding(.top, 8)
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel", action: close).buttonStyle(.folium).part("dialog-cancel")
            Button {
                Task { await people.erase(person) }
                close()
            } label: { Signed("Erase the name", .check) }
                .buttonStyle(.foliumPrimary)
                .part("dialog-done")
        }
        .padding(.top, 30)
    }
}

/// Cuts a face out of a picture, if that is still the one of this shape.
@Sendable func cutFace(_ jpeg: Data, _ wide: UInt32, _ high: UInt32, _ part: FaceCut) -> Data? {
    guard let image = NSBitmapImageRep(data: jpeg)?.cgImage else { return nil }
    let (width, height) = (Double(image.width), Double(image.height))
    // One point of rounding is the same shape. 480 by 320 and 2560 by 1707 are one picture.
    guard wide == 0 || abs(width * Double(high) - height * Double(wide)) <= max(width + Double(wide), height + Double(high)) else { return nil }
    let place = CGRect(x: part.x * width, y: part.y * height, width: part.width * width, height: part.height * height).integral
    guard let cut = image.cropping(to: place) else { return nil }
    return NSBitmapImageRep(cgImage: cut).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
}
