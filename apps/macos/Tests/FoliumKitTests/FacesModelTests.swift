import FoliumBindings
import Foundation
import Testing

@testable import FoliumKit

@MainActor
struct FacesModelTests {
    private final class Mac { var state = MacState() }
    private let settings = UserDefaults(suiteName: "folium-faces-\(UUID().uuidString)")!

    private func made(on: Bool = true) async throws -> (FacesModel, LibraryModel, PretendFinder, Mac) {
        let library = try await LibraryModelTests().library()
        let (finder, mac) = (PretendFinder(), Mac())
        return (FacesModel(library: library, finder: finder, settings: settings, isOnAtFirst: on) { mac.state }, library, finder, mac)
    }

    private func lookAtAll(_ model: FacesModel) async {
        while await model.step() == .zero {}
    }

    @Test func facesAreFoundGroupedAndNamed() async throws {
        let (model, library, finder, _) = try await made()
        await lookAtAll(model)
        #expect(model.state == .finished && model.progress?.waiting == 0 && model.looks > 80)
        #expect(finder.groupings == 1, "not after each picture")
        let folium = library.folium
        let asked = try folium.whoIsThis(most: 10, shown: 12)
        #expect(asked.count == 2 && asked[0].faces > asked[1].faces && asked[0].shown.count == 12)
        let anna = try folium.addPerson(name: PersonName(name: "Anna", apart: ""))
        let click = try folium.answerFaces(said: asked[0].shown.map { FaceSaid(face: $0, answer: .is(person: anna)) })
        let named = try folium.people()
        #expect(named.map(\.name) == ["Anna"] && named[0].photos == 12 && named[0].maybe == asked[0].faces - 12)
        #expect(try folium.whoIsThis(most: 10, shown: 12).count == 1)

        // Off: what was confirmed stays, and nothing is suggested.
        await model.turn(on: false)
        #expect(model.state == .off && !settings.bool(forKey: FacesModel.setting))
        #expect(try folium.people()[0].maybe == 0 && folium.people()[0].photos == 12)
        #expect(try folium.whoIsThis(most: 10, shown: 12).isEmpty)
        #expect(await model.step() == .seconds(1))
        // What macOS kept is gone, so all are looked at again.
        #expect(await model.forget())
        let before = model.looks
        await model.turn(on: true)
        #expect(await !model.forget(), "it would begin anew at once")
        await lookAtAll(model)
        #expect(model.looks == 2 * before)
        #expect(try folium.people()[0].maybe == asked[0].faces - 12)
        try folium.takeBackFaces(click: click, back: true)
        #expect(try folium.people()[0].photos == 0)
    }

    @Test func itWaitsForTheMacAndForMacOS() async throws {
        let (model, _, finder, mac) = try await made()
        for (state, expected) in [(MacState(isPluggedIn: false), FacesModel.State.unplugged), (MacState(savesPower: true), .savingPower),
                                  (MacState(isHot: true), .hot)] {
            mac.state = state
            #expect(await model.step() == .seconds(5))
            #expect(model.state == expected && model.looks == 0)
        }
        mac.state = MacState()
        finder.become("old-system")
        #expect(await model.step() == .seconds(600))
        #expect(model.state == .oldSystem)
        finder.become("failing")
        #expect(await model.step() == .seconds(5))
        #expect(await model.step() == .seconds(10))
        #expect(model.state == .troubled)
        finder.become("")
        #expect(await model.step() == .zero)
        #expect(model.state == .looking && model.looks == 1)
        // A picture that fails again and again does not hold up the others.
        finder.become("failing")
        _ = await model.step()
        finder.become("")
        await lookAtAll(model)
        #expect(model.state == .finished)
    }

    @Test func nothingHappensWithoutTheSwitchOrWhereItIsNotAllowed() async throws {
        let (model, library, finder, mac) = try await made(on: false)
        #expect(await model.step() == .seconds(1))
        #expect(model.looks == 0 && model.state == .off)
        settings.set(true, forKey: FacesModel.setting)
        let other = FacesModel(library: library, finder: finder, settings: settings, isAllowed: false) { mac.state }
        #expect(!other.isOn)
        await other.turn(on: true)
        #expect(!other.isOn)
    }
}
