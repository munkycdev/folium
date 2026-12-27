import FoliumBindings
@testable import FoliumKit
import Foundation
import Testing

/// The page Places. The numbers of the map were worked out apart from this code.
@MainActor
struct PlacesTests {
    static let size = CGSize(width: 1093, height: 292.4)

    /// The scanned sample library, and the map as wide as in the mockup.
    func places() async throws -> (PlacesModel, LibraryModel) {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanAndRead()
        let model = PlacesModel(folium: folium)
        model.place(in: Self.size)
        await model.load(library.view)
        return (model, library)
    }

    func label(_ name: String, in labels: [MapLabel]) throws -> MapLabel {
        try #require(labels.first { $0.pins[0].place.name == name }, "\(labels.map(\.account))")
    }

    // MARK: The map

    @Test func aSpotIsWhereOnlineMapsHaveIt() {
        let frame = MapFrame(middle: Spot(0, 0), zoom: 2)
        #expect(frame.point(Spot(0, 0), in: Self.size) == CGPoint(x: 546.5, y: 146.2))
        // The world is 1024 points wide here, and 85.0511° is its upper edge.
        #expect(abs(frame.point(Spot(0, 90), in: Self.size).x - (546.5 + 256)) < 0.001)
        #expect(abs(MapFrame.world(48.85661, 2.35222).x - 0.506534) < 0.000001)
        #expect(abs(MapFrame.world(48.85661, 2.35222).y - 0.344028) < 0.000001)
        let there = MapFrame(middle: Spot(47.96, -124.02), zoom: 10).middle
        #expect(abs(there.latitude - 47.96) < 1e-9 && abs(there.longitude + 124.02) < 1e-9)
    }

    @Test func theMapFitsAcrossTheDateLine() throws {
        let (fiji, samoa) = (Spot(-17, 179), Spot(-14, -172))
        let frame = try #require(MapFrame(around: [fiji, samoa], in: Self.size))
        #expect(abs(frame.middle.longitude - -176.5) < 0.001)
        let (left, right) = (frame.point(fiji, in: Self.size), frame.point(samoa, in: Self.size))
        #expect(left.x < right.x && frame.contains(fiji, in: Self.size) && frame.contains(samoa, in: Self.size))
        #expect(MapFrame(around: [], in: Self.size) == nil)
        #expect(MapFrame(around: [fiji], in: .zero) == nil)
        #expect(MapFrame(around: [fiji], in: Self.size)?.zoom == 12)
    }

    @Test func whatIsUnderThePointerStaysThereWhileTheMapComesCloser() {
        var frame = MapFrame(middle: Spot(48, -124), zoom: 6)
        let (spot, pointer) = (Spot(48.4, -125.2), MapFrame(middle: Spot(48, -124), zoom: 6).point(Spot(48.4, -125.2), in: Self.size))
        frame.zoom(by: 2, at: pointer, in: Self.size)
        #expect(frame.zoom == 8 && frame.point(spot, in: Self.size).distance(to: pointer) < 0.001)
        frame.zoom(by: 40, in: Self.size)
        #expect(frame.zoom == MapFrame.zooms.upperBound)
        frame.zoom(by: -40, in: Self.size)
        #expect(frame.zoom == MapFrame.zooms.lowerBound)
    }

    @Test func theMapEndsAtThePolesAndGoesAroundTheWorld() {
        var frame = MapFrame(middle: Spot(0, 170), zoom: 3)
        frame.drag(by: CGSize(width: -20.0 * 2048 / 360, height: 90_000), in: Self.size)
        #expect(abs(frame.middle.longitude - -170) < 0.001)
        #expect(abs(frame.edges(in: Self.size).north - 85.0511) < 0.001)
        #expect(frame.point(Spot(0, 179), in: Self.size).x < frame.point(Spot(0, -179), in: Self.size).x)
    }

    // MARK: Labels

    @Test func labelsNeverCoverEachOther() async throws {
        let (model, _) = try await places()
        for zoom in stride(from: 1.0, through: 13, by: 0.5) {
            let frame = MapFrame(middle: Spot(47.96, -124.02), zoom: zoom)
            let labels = MapLabel.arrange(model.pins, chosen: nil, on: frame, in: Self.size)
            for (index, one) in labels.enumerated() {
                for other in labels.dropFirst(index + 1) {
                    #expect(abs(one.middle.x - other.middle.x) >= (one.width + other.width) / 2 || abs(one.middle.y - other.middle.y) >= 64)
                }
                #expect(abs(one.middle.y - one.spot.y) <= 44)
                #expect((32...292.4 - 32).contains(one.middle.y))
            }
            // Nothing that lies on the map is left out.
            let there = model.pins.filter { frame.contains($0.spot, in: Self.size) }
            #expect(labels.flatMap(\.pins).map(\.id).sorted() == there.map(\.id).sorted())
        }
    }

    @Test func placesThatWouldCoverEachOtherShareALabel() async throws {
        let (model, _) = try await places()
        model.zoom(by: -2)
        let shared = try label("Lake Crescent", in: model.labels(chosen: nil))
        #expect(shared.account == "Lake Crescent and 2 more places, 24 photos" && shared.title == "Lake Crescent + 2 · 24")
        // The chosen place always has a label of its own name.
        let hoh = try #require(model.pins.first { $0.place.name == "Hoh Rain Forest" })
        #expect(model.labels(chosen: hoh.id)[0].pins[0] == hoh)
        model.open(shared)
        #expect(model.labels(chosen: nil).filter { $0.pins.count > 1 }.isEmpty)
        #expect(abs((model.frame?.middle.longitude ?? 0) - -123.8698) < 0.001)
    }

    @Test func aClickOnASharedLabelAlwaysLeadsFurther() async throws {
        let (model, _) = try await places()
        // Sixty places in a small area. The same numbers each time.
        var seed: UInt64 = 7
        func chance() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 40) / Double(1 << 24) }
        model.replacePins((0..<60).map { number in
            MapPin(number: number, place: PlaceInfo(id: Int64(number + 1), name: "Place \(number)", region: "", country: "", latitude: 47 + chance() * 0.02,
                                                    longitude: -124 + chance() * 0.03, isNear: false), photos: 60 - number, capture: 1)
        })
        for _ in 0..<40 {
            model.showAll()
            for _ in 0..<60 {
                guard let label = model.labels(chosen: nil).filter({ $0.pins.count > 1 && model.canOpen($0, chosen: nil) }).max(by: { $0.pins.count < $1.pins.count }) else { break }
                let before = model.labels(chosen: nil).map(\.pins)
                model.open(label)
                #expect(model.labels(chosen: nil).map(\.pins) != before)
            }
        }
    }

    @Test func aLineLeadsOnlyToAPlaceBesideTheLabel() async throws {
        let (model, _) = try await places()
        #expect(model.labels(chosen: nil).allSatisfy { !$0.isAway })
        let spot = CGPoint(x: 100, y: 100)
        func label(_ middle: CGPoint) -> MapLabel { MapLabel(pins: [model.pins[0]], spot: spot, middle: middle, width: 120) }
        #expect(!label(CGPoint(x: 100, y: 120)).isAway && label(CGPoint(x: 100, y: 144)).isAway && label(CGPoint(x: 150, y: 100)).isAway)
        #expect(label(spot).title == "Hurricane Ridge" + label(spot).numbers && label(spot).numbers == " · 12")
    }

    // MARK: The page

    @Test func theMapOpensWhereMostPhotosAre() async throws {
        let (model, _) = try await places()
        let frame = try #require(model.frame)
        #expect(abs(frame.zoom - 9.9284) < 0.0001)
        #expect(abs(frame.middle.latitude - 47.9603) < 0.0001 && abs(frame.middle.longitude - -124.0239) < 0.0001)
        let labels = model.labels(chosen: nil)
        #expect(labels.map(\.account) == ["Hurricane Ridge, 12 photos", "Lake Crescent, 12 photos", "Rialto Beach, 11 photos",
                                          "Sol Duc Falls, 8 photos", "Hoh Rain Forest, 4 photos"])
        let rialto = try label("Rialto Beach", in: labels).spot
        #expect(abs(rialto.x - 120.8) < 0.1 && abs(rialto.y - 190.8) < 0.1)
        #expect(model.outside(chosen: nil).map(\.place.title) == ["Near Qacavula Settlement", "Uluru National Park"])
        model.showAll()
        #expect(abs((model.frame?.zoom ?? 0) - 1.5161) < 0.0001 && model.outside(chosen: nil).isEmpty)
        #expect(model.labels(chosen: nil).map(\.account).contains("39.95° S, 119.95° W, 2 photos"))
    }

    @Test func aChosenPlaceNarrowsThePhotosAndNotThePins() async throws {
        let (model, library) = try await places()
        let rialto = try #require(model.pins.first { $0.place.name == "Rialto Beach" })
        await library.narrow { $0.filters.choose(.at(rialto.place), on: .places) }
        await model.load(library.view)
        #expect(library.total == 11 && library.view.filters.place == rialto.id)
        #expect(model.pins.map(\.photos).reduce(0, +) == 64 && model.without == 29)
        #expect(model.days.map(\.id) == ["2025-10-10", "2025-10-11"] && model.days.map(\.found) == [5, 6] && model.days[0].all == 12)
        #expect(model.nearInTime == 3)

        await library.narrow { $0.filters.includesNearInTime = true }
        await model.load(library.view)
        #expect(library.total == 14 && library.view.filters.chips.map(\.name) == ["Rialto Beach + nearby"])
        #expect(!library.view.canBeRule && model.nearInTime == 3)
        // A pinned view keeps it.
        #expect(library.view.pinned.flatMap(LibraryView.init(pinned:)) == library.view)

        await library.narrow { $0.filters.choose(.withoutPosition, on: .places) }
        await model.load(library.view)
        #expect(library.total == 29 && !library.view.filters.includesNearInTime && library.view.canBeRule)
        #expect(model.nearInTime == 0 && library.view.filters.place == nil)
    }

    @Test func theDaysTellWhatMatches() async throws {
        let (model, library) = try await places()
        #expect(model.days.map(\.id) == ["2025-10-10", "2025-10-11", "2025-12-21", "2026-05-02", "2026-07-19", "2026-12-20"])
        #expect(model.days.allSatisfy { $0.all == $0.found })
        await library.narrow { $0.filters.period = "2025-10-10" }
        await model.load(library.view)
        #expect(model.days.map(\.found) == [12, 0, 0, 0, 0, 0] && model.days.map(\.all) == [12, 6, 5, 9, 14, 7])
        #expect(model.pins.filter { $0.photos > 0 }.map(\.place.name) == ["Rialto Beach", "Hoh Rain Forest"])
        // A day that is older than the six latest brings its neighbours.
        await library.narrow { $0.filters.period = "2024-08-12" }
        await model.load(library.view)
        #expect(model.days.first?.id == "2024-08-12" && model.days.count == 6)
        #expect(model.frame?.middle.latitude ?? 0 > 47, "a filter leaves the map where it is")
    }

    @Test func aPlaceOutsideTheMapIsShown() async throws {
        let (model, library) = try await places()
        let fiji = model.outside(chosen: nil)[0]
        await library.narrow { $0.filters.choose(.at(fiji.place), on: .places) }
        await model.load(library.view)
        let middle = try #require(model.frame?.middle)
        #expect(abs(middle.latitude - -16.8708) < 0.001 && abs(middle.longitude - 179.9611) < 0.001)
        #expect(abs((model.frame?.zoom ?? 0) - 9.9284) < 0.0001)
        // Afterwards the map stays where somebody moves it.
        model.showAll()
        let everything = model.frame
        await model.load(library.view)
        #expect(model.frame == everything)
        // Moved off the map, it is the first below it, and the way back needs no new choice.
        let start = try #require(model.frame)
        model.zoom(from: start, by: 9)
        #expect(model.outside(chosen: fiji.id).map(\.id) == [fiji.id, model.pins[0].id])
        model.reveal(fiji.id)
        #expect(model.frame.map { $0.contains(fiji.spot, in: Self.size) } == true)
        #expect(model.outside(chosen: fiji.id).first?.id != fiji.id)
    }

    @Test func aTownAndWhatIsNearItCanBeToldApartInAMenu() async throws {
        let (model, _) = try await places()
        model.showAll()
        let all = try #require(model.labels(chosen: nil).first)
        #expect(all.pins.count == 8 && model.canOpen(all, chosen: nil))
        model.open(all)
        let shores = try label("Ocean Shores", in: model.labels(chosen: nil))
        #expect(shores.account == "Ocean Shores and 1 more place, 2 photos" && !model.canOpen(shores, chosen: nil))
        #expect(Set(shores.pins.map(\.place.title)) == ["Ocean Shores", "Near Ocean Shores"])
    }

    @Test func whatWasDeletedAtItsSourceHasPlacesOfItsOwn() async throws {
        let (model, library) = try await places()
        let everything = model.pins.count
        await library.show(LibraryView(.section(.departed)))
        await model.load(library.view)
        #expect(model.hasAnswer && model.pins.isEmpty && model.days.isEmpty)
        // From one of them the inspector stays among them, and from any other photo it leads to all.
        let place = try #require(library.folium.ruleChoices().places.first)
        let navigator = Navigator(library: library)
        await navigator.showOnMap(place)
        #expect(library.scope == .section(.departed) && library.view.filters.place == place.id)
        await library.show(LibraryView(.section(.flagged)))
        await navigator.showOnMap(place)
        #expect(library.scope == .section(.all))
        await library.show(LibraryView())
        await model.load(library.view)
        #expect(model.pins.count == everything)
    }

    @Test func aLibraryWithoutPositionsHasNoMapToOpenOn() async throws {
        let model = PlacesModel(folium: try Folium.synthetic(catalogPath: nil))
        model.place(in: Self.size)
        await model.load(LibraryView())
        #expect(model.hasAnswer && model.pins.isEmpty && model.frame == nil && model.days.isEmpty && !model.canGoAway)
        model.showAll()
        model.zoom(by: 1)
        #expect(model.frame == nil)
    }

    // MARK: Words

    @Test func placesHaveNames() {
        func place(_ name: String, _ region: String, near: Bool = false) -> PlaceInfo {
            PlaceInfo(id: 1, name: name, region: region, country: "France", latitude: 48.853, longitude: -2.3488, isNear: near)
        }
        #expect(place("Paris", "Île-de-France").fullTitle == "Paris, Île-de-France, France")
        #expect(place("Paris", "").titleWithRegion == "Paris · France")
        #expect(place("Forks", "Washington", near: true).titleWithRegion == "Near Forks · Washington")
        #expect(place("", "").title == "48.85° N, 2.35° W")
    }

    @Test func anAlbumByPlaceBecomesFiltersAgain() async throws {
        let (model, library) = try await places()
        let place = model.pins[2].place
        let choices = try library.folium.ruleChoices()
        let there = LibraryView(filtering: .condition(criterion: .place(id: place.id)), choices)
        #expect(there.filters.place == place.id && there.filters.chips.map(\.name) == ["Rialto Beach"])
        #expect(RuleCriterion.place(id: place.id).phrase(choices) == "Taken at Rialto Beach")
        #expect(RuleCriterion.placeNamed(text: "wash*").phrase(choices) == "Place, region or country begins with “wash”")
        #expect(RuleCriterion.placeNamed(text: "United States").phrase(choices) == "Place, region or country is “United States”")
        #expect(RuleCriterion.place(id: -1).phrase(choices) == "Taken at a place that Folium does not know")
        let none = LibraryView(filtering: .condition(criterion: .position(wanted: false)), choices)
        #expect(none.filters.finding(on: .places) == .withoutPosition)
        for kind in [CriterionKind.place, .placeNamed, .position] {
            #expect(RuleCriterion.starting(kind, with: choices).kind == kind)
        }
    }
}
