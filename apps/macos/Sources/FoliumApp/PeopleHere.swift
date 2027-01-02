import FoliumBindings
import FoliumKit
import SwiftUI

/// Who is in the photo of the inspector (ADR 045). Each face that was found stands here, so that it can get a name.
struct PeopleHere: View {
    let models: Models
    let photo: Int64
    @Binding var asking: Asking?
    @State private var found: PeopleOfPhoto?
    @State private var showsAll = false

    private static let most = 8
    private var people: PeopleModel { models.people }

    private struct Question: Equatable {
        let photo: Int64
        let revision: UInt64?
        let looks: Int
        let isOn: Bool
    }

    /// While the looking is off, only who was confirmed.
    private var faces: [FaceOfPhoto] {
        let all = found?.faces ?? []
        return models.faces.isOn ? all : all.filter { $0.person != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !faces.isEmpty || models.faces.isOn && found?.isLookedAt == true {
                Block {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("People").frame(height: 15)
                        if faces.isEmpty {
                            Text("No faces found").font(.ui(12)).foregroundStyle(Palette.quiet)
                        } else {
                            Flow {
                                ForEach(Array(faces.prefix(showsAll ? .max : Self.most).enumerated()), id: \.offset) { index, one in
                                    FaceMenu(models: models, one: one, asking: $asking).part("here-\(index)")
                                }
                                if faces.count > Self.most, !showsAll {
                                    Button("\(faces.count - Self.most) more") { showsAll = true }
                                        .buttonStyle(.plain).font(.ui(12)).foregroundStyle(Palette.lit).frame(height: 30).padding(.horizontal, 6)
                                }
                            }
                        }
                    }
                }
                .part("here")
            }
        }
        .task(id: Question(photo: photo, revision: models.library.revision, looks: models.faces.looks, isOn: models.faces.isOn)) {
            let now = await people.here(photo)
            // Somebody was named whom the page has not read yet.
            if now?.faces.compactMap({ $0.person ?? $0.maybe }).contains(where: { people.person($0) == nil }) == true, !Task.isCancelled {
                await people.load(models.library.view.filters.person)
            }
            if !Task.isCancelled { found = now }
        }
        .onChange(of: photo) { (found, showsAll) = (nil, false) }
    }
}

extension FaceOfPhoto {
    /// "Anna", "Anna?" for somebody who only looks alike, or a question.
    @MainActor func words(_ people: PeopleModel) -> String {
        if let person, let name = people.person(person)?.title { return name }
        if let maybe, let name = people.person(maybe)?.title { return name + "?" }
        return isLeftOut ? "Left out" : "Who is this?"
    }
}

/// A face with its name, and what can be said about it.
private struct FaceMenu: View {
    let models: Models
    let one: FaceOfPhoto
    @Binding var asking: Asking?

    private var people: PeopleModel { models.people }

    var body: some View {
        let words = one.words(people)
        Menu { choices } label: {
            HStack(spacing: 7) {
                if one.face.spot != nil {
                    Picture(data: people.picture(of: one.face)).frame(width: 24, height: 24).clipShape(.circle)
                }
                Text(words).font(.ui(12)).lineLimit(1).foregroundStyle(one.person == nil ? Palette.soft : Palette.ivory)
            }
            .padding(.leading, one.face.spot == nil ? 9 : 3)
            .padding(.trailing, 9)
            .frame(height: 30)
            .background(one.person == nil ? .clear : Palette.chip, in: .capsule)
            .overlay {
                if one.person == nil { Capsule().strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])) }
            }
            .opacity(one.isLeftOut ? 0.6 : 1)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(words)
        .task(id: one.face) { if one.face.spot != nil { await people.makePicture(of: one.face) } }
    }

    @ViewBuilder private var choices: some View {
        if let person = people.person(one.person) {
            Button("All Photos of \(person.title)") { show(person.id) }
            Divider()
            Button("Not \(person.title)") { refuse(person) }
            if one.face.spot != nil {
                Button("Somebody Else…", action: ask)
                Button("Leave Out", action: leaveOut)
            }
        } else if let person = people.person(one.maybe) {
            Button("This Is \(person.title)") { Task { await people.say(.known(person.id), of: [one.face], ticked: [one.face]) } }
            Button("Not \(person.title)") { refuse(person) }
            if one.face.spot != nil {
                Button("Somebody Else…", action: ask)
                Button("Leave Out", action: leaveOut)
            }
            Divider()
            Button("All Photos of \(person.title)") { show(person.id) }
        } else {
            Button("Give a Name…", action: ask)
            if !one.isLeftOut { Button("Leave Out", action: leaveOut) }
        }
    }

    private func ask() { asking = .whoIsThis(WhoIsThis(about: [], faces: 1, photos: 1, shown: [one.face])) }
    private func leaveOut() { Task { await people.leaveOut([one.face]) } }
    private func refuse(_ person: NamedPerson) { Task { await people.refuse([one.face], as: person.id) } }
    private func show(_ person: Int64) { Task { await models.library.show(LibraryView().of(person)) } }
}

extension LibraryView {
    fileprivate func of(_ person: Int64) -> LibraryView {
        var view = self
        view.filters.person = person
        return view
    }
}

/// Says behind the chip of a search how many photos it has only because a face looks alike, and leads to the confirmed ones.
struct PeopleSoughtChip: View {
    let models: Models

    private var library: LibraryModel { models.library }
    private var people: PeopleModel { models.people }

    private struct Question: Equatable {
        let view: LibraryView
        let revision: UInt64?
    }

    var body: some View {
        HStack(spacing: 4) {
            if !library.search.isEmpty {
                if people.sought.maybe > 0 {
                    Text("\(people.sought.maybe.formatted()) only because a face looks alike").font(.ui(12)).lineLimit(1).padding(.leading, 6)
                        .help("Nobody has confirmed these. The page People & pets asks about them.")
                        .part("search-maybe")
                }
                if people.sought.people.count == 1, let person = people.person(people.sought.people[0]) {
                    Button { Task { await library.narrow { ($0.search, $0.filters.person) = ("", person.id) } } } label: {
                        Text("Only \(person.title)").font(.ui(12)).lineLimit(1).padding(.horizontal, 6).frame(height: 27).contentShape(.rect)
                    }
                    .foregroundStyle(Palette.lit)
                    .help("Shows the photos in which \(person.title) is confirmed")
                    .part("only-person")
                }
            }
        }
        .allowsHitTesting(library.isCurrent)
        .task(id: Question(view: library.view, revision: library.revision)) { await people.readSought() }
    }
}
