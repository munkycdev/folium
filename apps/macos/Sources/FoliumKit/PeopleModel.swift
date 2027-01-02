import FoliumBindings
import Foundation
import Observation

/// Who is in the photos, for the page People & pets (ADR 045). Every answer names the faces as they were shown, so that nothing
/// goes wrong if macOS groups them anew in between.
@MainActor
@Observable
public final class PeopleModel {
    /// Everybody with a name, by name.
    public private(set) var people: [NamedPerson] = []
    /// Names that were taken off. They can be brought back or erased.
    public private(set) var off: [PersonWithName] = []
    /// The groups about which somebody has to be asked, the largest first.
    public private(set) var questions: [WhoIsThis] = []
    /// Faces that may be the person whose page is open.
    public private(set) var maybe: [FaceShown] = []
    /// Whom the search on the screen is about, and how many of its photos it has only because a face looks alike.
    public private(set) var sought = PeopleSought(people: [], maybe: 0)
    /// Nobody is missing from the page only because it was not read yet.
    public private(set) var isRead = false

    /// How many faces are asked about at once.
    public nonisolated static let most = 12

    private let library: LibraryModel
    /// Cuts a part out of a picture of so many points, if it has that shape.
    private let cut: @Sendable (_ jpeg: Data, _ wide: UInt32, _ high: UInt32, _ part: FaceCut) -> Data?
    private var pictures: [Wanted: Data?] = [:]
    private var folium: Folium { library.folium }
    private var asked = 0

    struct Wanted: Hashable {
        let face: FaceShown
        let isWide: Bool
    }

    public init(library: LibraryModel, cut: @escaping @Sendable (Data, UInt32, UInt32, FaceCut) -> Data?) {
        (self.library, self.cut) = (library, cut)
    }

    /// Reads everything again. `person` is whose page is open.
    public func load(_ person: Int64?) async {
        asked += 1
        let (folium, mine) = (folium, asked)
        let found = await Task.detached {
            Result {
                (try folium.people(), try folium.peopleOff(), try folium.whoIsThis(most: 60, shown: UInt32(Self.most)),
                 try person.map { try folium.maybeThisPerson(person: $0, most: UInt32(Self.most)) } ?? [])
            }
        }.value
        // A later question knows better.
        guard mine == asked, case .success(let (people, off, questions, maybe)) = found else { return }
        (self.people, self.off, self.questions, self.maybe, isRead) = (people, off, questions, maybe, true)
    }

    /// Who is in a photo, or nil if nothing is known about it.
    public func here(_ photo: Int64) async -> PeopleOfPhoto? {
        let folium = folium
        return await Task.detached { try? folium.peopleIn(photo: photo) }.value
    }

    /// Reads whom the search is about.
    public func readSought() async {
        let (folium, view) = (folium, library.view)
        let found = view.search.isEmpty ? nil : await Task.detached { try? folium.peopleSought(filter: view.filter) }.value
        guard library.view == view else { return }
        sought = found ?? PeopleSought(people: [], maybe: 0)
        if let first = sought.people.first, person(first) == nil { await load(view.filters.person) }
    }

    // MARK: Names

    /// The person who counts under a number, also after being joined with somebody.
    public func person(_ id: Int64?) -> NamedPerson? {
        people.first { $0.id == id } ?? people.first { $0.joined.contains { $0.id == id } }
    }

    /// Everybody who is called so, also those who are somebody else in the end. Case and accents don't count.
    public func called(_ name: String) -> [NamedPerson] {
        let name = name.plain
        return name.isEmpty ? [] : people.filter { $0.names.contains { $0.plain == name } }
    }

    /// Whom somebody may mean who has typed this much, those who are in the question first.
    public func meant(by text: String, about: [Int64] = []) -> [NamedPerson] {
        let text = text.plain
        let fitting = people.filter { text.isEmpty || $0.names.contains { $0.plain.hasPrefix(text) } }
        let first = fitting.filter { about.contains($0.id) }
        return Array((first + fitting.filter { !about.contains($0.id) }.sorted { $0.photos > $1.photos }).prefix(6))
    }

    /// Why somebody cannot have this name, or nil.
    public func obstacle(to name: PersonName, for person: Int64? = nil) -> String? {
        let same = people.filter { $0.id != person && $0.name.plain == name.name.plain }
        guard same.contains(where: { $0.apart.plain == name.apart.plain }) else { return nil }
        return name.apart.plain.isEmpty ? "There is another \(name.name). Add a word that tells them apart."
            : "There is another \(name.name) with this word."
    }

    // MARK: Answers

    public enum Who: Equatable, Sendable {
        case known(Int64)
        case new(PersonName)
    }

    /// Says who the ticked faces are. The others were seen too, so they are not this person.
    @discardableResult
    public func say(_ who: Who, of faces: [FaceShown], ticked: Set<FaceShown>) async -> Bool {
        let yes = faces.filter(ticked.contains)
        guard !yes.isEmpty else { return false }
        let photos = Set(yes.map(\.photo)).count
        let name = switch who {
        case .known(let id): person(id)?.title ?? ""
        case .new(let name): name.title
        }
        return await library.changePeople("\(counted(photos, "photo is", "photos are")) of \(name)") { folium in
            let person = switch who {
            case .known(let id): id
            case .new(let name): try folium.addPerson(name: name)
            }
            do {
                let click = try folium.answerFaces(said: faces.map {
                    FaceSaid(face: $0, answer: ticked.contains($0) ? .is(person: person) : .isNot(person: person))
                })
                return Change(title: "Undo Name") {
                    try $0.takeBackFaces(click: click, back: true)
                    // A name that was given by mistake is not kept anywhere.
                    if case .new = who { try $0.erasePerson(person: person) }
                }
            } catch {
                if case .new = who { try? folium.erasePerson(person: person) }
                throw error
            }
        }
    }

    /// None of these faces is this person.
    public func refuse(_ faces: [FaceShown], as person: Int64) async {
        guard !faces.isEmpty, let name = self.person(person)?.title else { return }
        await answer(faces.count == 1 ? "This is not \(name)" : "\(counted(faces.count, "face is", "faces are")) not \(name)", "Undo Not This Person", faces, .isNot(person: person))
    }

    /// Nobody needs to be asked about these faces.
    public func leaveOut(_ faces: [FaceShown]) async {
        guard !faces.isEmpty else { return }
        await answer("\(counted(faces.count, "face is", "faces are")) left out", "Undo Leave Out", faces, .leaveOut)
    }

    private func answer(_ text: String, _ undo: String, _ faces: [FaceShown], _ answer: FaceAnswer) async {
        await library.changePeople(text) { folium in
            let click = try folium.answerFaces(said: faces.map { FaceSaid(face: $0, answer: answer) })
            return Change(title: undo) { try $0.takeBackFaces(click: click, back: true) }
        }
    }

    // MARK: A person

    public func giveName(_ person: Int64, to name: PersonName) async {
        await library.changePeople("Renamed to \(name.title)") { folium in
            let before = try folium.renamePerson(person: person, name: name)
            return Change(title: "Undo Rename") { _ = try $0.renamePerson(person: person, name: before) }
        }
    }

    /// One person is another one, whose name stays. Somebody who looks at the photos of the first then sees those of both.
    public func join(_ one: NamedPerson, with other: NamedPerson) async {
        let isDone = await library.changePeople("\(one.title) is \(other.title)") { folium in
            let parted = try folium.joinPeople(one: one.id, other: other.id)
            return Change(title: "Undo The Same Person") { try $0.partPeople(person: parted) }
        }
        if isDone, library.view.filters.person == one.id { await library.narrow { $0.filters.person = other.id } }
    }

    public func part(_ joined: PersonWithName, from person: NamedPerson) async {
        await library.changePeople("\(joined.name.title) is somebody else again") { folium in
            try folium.partPeople(person: joined.id)
            return Change(title: "Undo Not the Same Person") { _ = try $0.joinPeople(one: joined.id, other: person.id) }
        }
    }

    /// Takes a name off everywhere, or brings it back. What was said about faces stays.
    public func take(_ name: String, _ person: Int64, off: Bool) async {
        let isDone = await library.changePeople(off ? "\(name) is taken off" : "\(name) is back") { folium in
            try folium.takePersonOff(person: person, off: off)
            return Change(title: off ? "Undo Take the Name Off" : "Undo Bring Back") { try $0.takePersonOff(person: person, off: !off) }
        }
        if isDone, off { await leave(person) }
    }

    /// Erases a name for good. No photo is changed by it.
    public func erase(_ person: Int64) async {
        let isDone = await library.changePeople("The name is erased", hasWayBack: false) { folium in
            try folium.erasePerson(person: person)
            return Change(title: "") { _ in }
        }
        if isDone { await leave(person) }
    }

    /// The page of somebody without a name shows nothing.
    private func leave(_ person: Int64) async {
        guard let open = library.view.filters.person, open == person || self.person(open)?.id == person else { return }
        await library.narrow { $0.filters.person = nil }
    }

    // MARK: Pictures

    /// A face with some of what is around it, or nil while that is made, or if there is no such picture.
    public func picture(of face: FaceShown, isWide: Bool = false) -> Data? { pictures[Wanted(face: face, isWide: isWide)] ?? nil }

    public func makePicture(of face: FaceShown, isWide: Bool = false) async {
        let wanted = Wanted(face: face, isWide: isWide)
        guard pictures[wanted] == nil else { return }
        let (folium, cut) = (folium, cut)
        let made = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let jpeg = (try? folium.pictureWithFaces(file: face.file)) ?? nil else { return nil }
            return cut(jpeg, face.wide, face.high, FaceCut(face, isWide: isWide))
        }.value
        // Enough for several pages of them.
        if pictures.count > 600 { pictures = [:] }
        pictures[wanted] = .some(made)
    }
}

/// The part of a picture around a face, in shares of it.
public struct FaceCut: Equatable, Sendable {
    public let x, y, width, height: Double

    /// A card is this much wider than high.
    static let wide = 355.7 / 151.2

    init(_ face: FaceShown, isWide: Bool) {
        guard let spot = face.spot, face.wide > 0, face.high > 0 else {
            (x, y, width, height) = (0, 0, 1, 1)
            return
        }
        let (wide, high) = (Double(face.wide), Double(face.high))
        let size = (width: Double(spot.width) / 10000 * wide, height: Double(spot.height) / 10000 * high)
        // In points, so that the part has the right shape.
        let shape = isWide ? Self.wide : 1
        var tall = max(size.width, size.height) * (isWide ? 1.5 : 1.6)
        tall = min(tall, high, wide / shape)
        let (across, down) = (tall * shape / wide, tall / high)
        let middle = (x: Double(2 * spot.x + spot.width) / 20000, y: Double(2 * spot.y + spot.height) / 20000)
        x = min(max(middle.x - across / 2, 0), 1 - across)
        y = min(max(middle.y - down / 2, 0), 1 - down)
        (width, height) = (across, down)
    }
}

extension NamedPerson {
    /// "Anna", or "Anna (aunt)".
    public var title: String { PersonName(name: name, apart: apart).title }
    fileprivate var names: [String] { [name, title] + joined.flatMap { [$0.name.name, $0.name.title] } }
}

extension PersonName {
    public var title: String { apart.isEmpty ? name : "\(name) (\(apart))" }
}

extension String {
    /// How names are compared.
    fileprivate var plain: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
