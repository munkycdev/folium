import FoliumBindings
import Foundation
import Testing

@testable import FoliumKit

@MainActor
struct PeopleModelTests {
    /// A library in which macOS has found two people, as far as the stand-in goes.
    private func made() async throws -> (PeopleModel, LibraryModel, LastChange) {
        let library = try await LibraryModelTests().library()
        let settings = UserDefaults(suiteName: "folium-people-\(UUID().uuidString)")!
        let faces = FacesModel(library: library, finder: PretendFinder(), settings: settings) { MacState() }
        while await faces.step() == .zero {}
        let people = PeopleModel(library: library) { jpeg, _, _, _ in jpeg }
        await people.load(nil)
        let albums = AlbumsModel(folium: library.folium, changes: library.changes)
        return (people, library, LastChange(library: library, albums: albums))
    }

    private func name(_ people: PeopleModel, _ index: Int, _ who: PeopleModel.Who, without left: Int = 0) async {
        let faces = people.questions[index].shown
        #expect(await people.say(who, of: faces, ticked: Set(faces.dropFirst(left))))
        await people.load(nil)
    }

    private func new(_ name: String, _ apart: String = "") -> PeopleModel.Who { .new(PersonName(name: name, apart: apart)) }

    @Test func aNameIsForTheTickedFacesAndUndoLeavesNothingOfIt() async throws {
        let (people, library, back) = try await made()
        #expect(people.questions.count == 2 && people.isRead)
        #expect(await !people.say(new("Anna"), of: people.questions[0].shown, ticked: []), "nobody was ticked")
        await name(people, 0, new("Anna"), without: 2)
        #expect(people.people.map(\.photos) == [10] && library.notice?.text == "10 photos are of Anna")
        #expect(try library.folium.simulatedFaceAnswers() == [10, 2, 0])
        await back.takeBack()
        await people.load(nil)
        #expect(people.people.isEmpty && people.off.isEmpty && people.questions.count == 2)
        #expect(try library.folium.simulatedFaceAnswers() == [0, 0, 0])
    }

    @Test func aPersonIsAViewOfTheLibraryThatCannotBePinnedOrBecomeARule() async throws {
        let (people, library, _) = try await made()
        await name(people, 0, new("Anna"))
        let anna = try #require(people.people.first)
        await library.narrow { $0.filters.person = anna.id }
        #expect(library.total == 12 && library.view.isNarrowed && !library.view.canBeRule)
        await library.pinView(named: "Anna")
        #expect(library.pins.isEmpty && library.notice?.text.contains("cannot be pinned") == true)
        #expect(library.view.pinned?.contains("Anna") == false, "only a number is kept")

        await people.load(anna.id)
        #expect(people.maybe.count == 12)
        await people.say(.known(anna.id), of: people.maybe, ticked: Set(people.maybe))
        #expect(library.total == 24)
    }

    @Test func twoCanHaveOneNameAndOneCanHaveTwo() async throws {
        let (people, library, back) = try await made()
        await name(people, 0, new("Zoë"))
        #expect(people.called(" zoe ").count == 1 && people.called("Zo").isEmpty && people.meant(by: "z").count == 1)
        #expect(people.obstacle(to: PersonName(name: "zoe", apart: "")) != nil)
        #expect(people.obstacle(to: PersonName(name: "Zoë", apart: "aunt")) == nil)
        await name(people, 0, new("Zoë", "aunt"))
        #expect(people.people.map(\.title) == ["Zoë", "Zoë (aunt)"])
        let (one, aunt) = (people.people[0], people.people[1])
        #expect(people.obstacle(to: PersonName(name: "Zoë", apart: ""), for: one.id) == nil, "it is this person's own")

        await library.narrow { $0.filters.person = aunt.id }
        await people.join(aunt, with: one)
        await people.load(nil)
        #expect(people.people.count == 1 && library.view.filters.person == one.id)
        // Some photos show both.
        #expect(library.total == Int(people.people[0].photos) && library.total > 12)
        #expect(people.person(aunt.id)?.id == one.id && people.called("zoë (aunt)").count == 1)
        await people.part(try #require(people.people[0].joined.first), from: one)
        await people.load(nil)
        #expect(people.people.count == 2)
        await back.takeBack()
        await back.takeBack()
        await people.load(nil)
        #expect(people.people.count == 2, "both steps are taken back")
    }

    @Test func aNameCanBeTakenOffOrErased() async throws {
        let (people, library, back) = try await made()
        await name(people, 0, new("Anna"))
        let anna = people.people[0].id
        await people.giveName(anna, to: PersonName(name: "Annika", apart: ""))
        await library.narrow { $0.filters.person = anna }
        await people.load(anna)
        await people.take("Annika", anna, off: true)
        await people.load(nil)
        #expect(people.people.isEmpty && people.off.map(\.name.name) == ["Annika"] && library.view.filters.person == nil)
        #expect(library.total == 93, "no photo leaves the library")
        await back.takeBack()
        await people.load(nil)
        #expect(people.people.map(\.name) == ["Annika"] && people.off.isEmpty)

        await people.erase(anna)
        await people.load(nil)
        #expect(people.people.isEmpty && people.off.isEmpty)
        await back.takeBack()
        #expect(library.notice?.text == "An erased name cannot be brought back.")
        await people.load(nil)
        #expect(people.people.isEmpty)
    }

    @Test func aSearchKnowsWhomItIsAbout() async throws {
        let (people, library, _) = try await made()
        await name(people, 0, new("Anna"))
        await library.find("anna")
        await people.readSought()
        #expect(people.sought.people == [people.people[0].id] && people.sought.maybe > 0)
        #expect(library.total == 12 + Int(people.sought.maybe))
        await library.find("dscf6070")
        await people.readSought()
        #expect(people.sought.people.isEmpty && people.sought.maybe == 0)
    }

    @Test func aFaceIsCutOutWithWhatIsAroundIt() {
        func cut(_ x: UInt32, _ y: UInt32, _ side: UInt32, isWide: Bool = false) -> FaceCut {
            FaceCut(FaceShown(photo: 1, file: 1, wide: 3000, high: 2000, spot: FaceSpot(x: x, y: y, width: side, height: side)), isWide: isWide)
        }
        for part in [cut(4000, 4000, 1000), cut(0, 0, 1000), cut(9500, 9500, 500), cut(0, 0, 10000), cut(4000, 4000, 1000, isWide: true), cut(0, 0, 10000, isWide: true)] {
            #expect(part.x >= 0 && part.y >= 0 && part.x + part.width <= 1.000001 && part.y + part.height <= 1.000001)
        }
        let square = cut(4000, 4000, 1000)
        #expect(abs(square.width * 3000 - square.height * 2000) < 0.001)
        #expect(abs(square.x + square.width / 2 - 0.45) < 0.001 && abs(square.y + square.height / 2 - 0.45) < 0.001)
        #expect(square.width > 0.1)
        let wide = cut(4000, 4000, 1000, isWide: true)
        #expect(abs(wide.width * 3000 / (wide.height * 2000) - FaceCut.wide) < 0.001)
    }
}
