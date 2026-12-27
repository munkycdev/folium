import FoliumBindings
import Foundation
import Observation

/// The page Places of Explore: which places the present view has, on which days, and what the map shows.
@MainActor
@Observable
public final class PlacesModel {
    /// What the page says about a view.
    private struct Answer: Sendable {
        var pins: [MapPin] = []
        var without = 0
        var unknown = 0
        var nearInTime = 0
        var days: [MapDay] = []
    }

    /// Every place of the library, with those of its photos that match. The choice of a place on
    /// this page does not count, so that another one can be chosen.
    public var pins: [MapPin] { answer?.pins ?? [] }
    /// Photos that match and do not say where they were taken.
    public var without: Int { answer?.without ?? 0 }
    /// Photos that match and of which Folium does not know that yet.
    public var unknown: Int { answer?.unknown ?? 0 }
    /// Photos without a position that were taken within an hour of one at the chosen place.
    public var nearInTime: Int { answer?.nearInTime ?? 0 }
    public var days: [MapDay] { answer?.days ?? [] }
    public var hasAnswer: Bool { answer != nil }
    public private(set) var isLoading = false

    /// What the map shows, or nil until it knows where to begin.
    public private(set) var frame: MapFrame?
    private var size = CGSize.zero

    private var answer: Answer?
    /// The view that was asked about last.
    private var asked = 0
    /// The place that the last answer was about.
    private var place: Int64?
    /// The place that the map goes to as soon as it can.
    private var wanted: Int64?
    /// The library of the last answer.
    private var library: Whole?

    /// All places of the library, or of what was deleted at its source.
    private struct Whole: Sendable {
        let revision: UInt64
        let view: LibraryView
        let places: LibraryPlaces
    }

    public let folium: Folium

    public init(folium: Folium) { self.folium = folium }

    // MARK: The library

    public func load(_ view: LibraryView) async {
        asked += 1
        let (mine, folium, known) = (asked, folium, library)
        isLoading = true
        let result = await Task.detached { Self.ask(folium, view, known) }.value
        guard mine == asked else { return }
        isLoading = false
        guard let (answer, whole) = result else { return }
        (self.answer, library) = (answer, whole)
        begin()
        // Whoever comes from a photo or from a name below the map wants to see the place.
        let chosen = view.filters.place
        if let chosen, chosen != place { reveal(chosen) } else { goToWanted() }
        // A place that is not there is not waited for.
        if frame != nil { wanted = nil }
        place = chosen
        apart = [:]
    }

    /// Close enough to tell a place from its neighbours.
    private static let near = 8.0

    private nonisolated static func ask(_ folium: Folium, _ view: LibraryView,
                                        _ known: Whole?) -> (Answer, Whole)? {
        var open = view
        open.filters.choose(nil, on: .places)
        // A photo that was deleted at its source is in no other view, and nor is its place.
        let everything = view.scope == .section(.departed) ? LibraryView(.section(.departed)) : LibraryView()
        let revision = folium.libraryRevision()
        let isKnown = known?.revision == revision && known?.view == everything
        guard let whole = isKnown ? known?.places : try? folium.libraryPlaces(filter: everything.filter),
              let here = open.isWhole ? whole : try? folium.libraryPlaces(filter: open.filter) else { return nil }
        var answer = Answer()
        let found = Dictionary(uniqueKeysWithValues: here.pins.map { ($0.place.id, $0) })
        answer.pins = whole.pins.enumerated().map { number, pin in
            let match = found[pin.place.id]
            return MapPin(number: number, place: pin.place, photos: Int(match?.photos ?? 0), capture: match?.capture ?? pin.capture)
        }
        (answer.without, answer.unknown) = (Int(here.without), Int(here.unknown))
        if let place = view.filters.place {
            answer.nearInTime = Int((try? folium.libraryCountByTime(filter: open.filter, place: place)) ?? 0)
        }
        answer.days = days(folium, view, of: everything)
        return (answer, Whole(revision: revision, view: everything, places: whole))
    }

    private nonisolated static func days(_ folium: Folium, _ view: LibraryView, of everything: LibraryView) -> [MapDay] {
        // A chosen day stays among its neighbours, and is taken back with a click.
        var around = view
        let chosen = view.filters.period.flatMap { $0.count == 10 ? $0 : nil }
        if chosen != nil { around.filters.period = nil }
        let days = ((try? folium.libraryDays(filter: around.filter)) ?? []).map(\.day)
        return MapDay.shown(of: days, chosen: chosen).map { day in
            func hours(_ view: LibraryView) -> [LibraryDay] {
                var view = view
                view.filters.period = day
                return (try? folium.libraryHours(filter: view.filter)) ?? []
            }
            return MapDay(day, all: hours(everything), found: chosen == nil || chosen == day ? hours(view) : [])
        }
    }

    /// For tests with other places than those of the sample library.
    func replacePins(_ pins: [MapPin]) { (answer, apart) = (Answer(pins: pins), [:]) }

    // MARK: The map

    /// The map has this size on the screen.
    public func place(in size: CGSize) {
        (self.size, apart) = (size, [:])
        begin()
        goToWanted()
    }

    /// Moves the map to a place, unless that is on it.
    public func reveal(_ place: Int64) {
        wanted = place
        goToWanted()
    }

    private func goToWanted() {
        guard let wanted, let frame, let pin = pins.first(where: { $0.id == wanted }) else { return }
        self.wanted = nil
        guard !frame.contains(pin.spot, in: size) else { return }
        self.frame = MapFrame(middle: pin.spot, zoom: max(frame.zoom, Self.near))
    }

    /// The map opens where most photos are.
    private func begin() {
        guard frame == nil, size.width > 0, let answer else { return }
        let matching = answer.pins.filter { $0.photos > 0 }
        frame = Self.home(matching.isEmpty ? answer.pins : matching, in: size)
    }

    /// The area as far as a day trip reaches that has the most photos.
    static func home(_ pins: [MapPin], in size: CGSize, reach: Double = 75) -> MapFrame? {
        func around(_ pin: MapPin) -> [MapPin] { pins.filter { $0.spot.distance(to: pin.spot) <= reach } }
        func photos(_ pins: [MapPin]) -> Int { pins.reduce(0) { $0 + $1.photos } }
        // The first few places are enough: another area with more photos would have one of them.
        let areas = pins.sorted { $0.photos > $1.photos }.prefix(40).map(around)
        let best = areas.enumerated().max { (photos($0.element), -$0.offset) < (photos($1.element), -$1.offset) }
        return best.flatMap { MapFrame(around: $0.element.map(\.spot), in: size) }
    }

    /// Everything that matches, on one map.
    public func showAll() {
        let matching = pins.filter { $0.photos > 0 }
        show(matching.isEmpty ? pins : matching)
    }

    /// Takes the places of a label apart.
    public func open(_ label: MapLabel) { show(label.pins, closest: Self.closest) }

    private static let closest = 16.0

    /// What is known about the places of labels, because the map asks with each movement.
    @ObservationIgnored private var apart: [[Int64]: Bool] = [:]

    /// Whether the places of a label would no longer share one after `open`. A town and what is near it always do.
    public func canOpen(_ label: MapLabel, chosen: Int64?) -> Bool {
        let places = label.pins.map(\.id)
        let question = places + [chosen ?? 0]
        if let known = apart[question] { return known }
        guard let frame = MapFrame(around: label.pins.map(\.spot), in: size, closest: Self.closest) else { return false }
        let answer = !MapLabel.arrange(pins, chosen: chosen, on: frame, in: size).contains { Set($0.pins.map(\.id)).isSuperset(of: places) }
        apart[question] = answer
        return answer
    }

    private func show(_ pins: [MapPin], closest: Double = 12) {
        if let frame = MapFrame(around: pins.map(\.spot), in: size, closest: closest) { self.frame = frame }
    }

    public func drag(from start: MapFrame, by way: CGSize) {
        var moved = start
        moved.drag(by: way, in: size)
        frame = moved
    }

    /// Comes closer by so many steps, or goes away.
    public func zoom(from start: MapFrame? = nil, by steps: Double, at point: CGPoint? = nil) {
        guard var moved = start ?? frame else { return }
        moved.zoom(by: steps, at: point, in: size)
        frame = moved
    }

    public var canComeCloser: Bool { frame.map { $0.zoom < MapFrame.zooms.upperBound } ?? false }
    public var canGoAway: Bool { frame.map { $0.zoom > MapFrame.zooms.lowerBound } ?? false }

    public func labels(chosen: Int64?) -> [MapLabel] {
        frame.map { MapLabel.arrange(pins, chosen: chosen, on: $0, in: size) } ?? []
    }

    /// The chosen place and the largest ones with photos, as far as the map does not show them.
    public func outside(chosen: Int64?) -> [MapPin] {
        guard let frame else { return [] }
        func rank(_ pin: MapPin) -> (Int, Int, Int) { (pin.id == chosen ? 0 : 1, -pin.photos, pin.number) }
        return Array(pins.filter { ($0.photos > 0 || $0.id == chosen) && !frame.contains($0.spot, in: size) }
            .sorted { rank($0) < rank($1) }.prefix(2))
    }
}

extension Finding {
    public static func at(_ place: PlaceInfo) -> Finding {
        Finding(page: .places, title: place.title, rule: .condition(criterion: .place(id: place.id)))
    }

    public static let withoutPosition = Finding(page: .places, title: "Without GPS", rule: .condition(criterion: .position(wanted: false)))
}

extension LibraryView {
    /// Every photo of a place.
    public static func at(_ place: PlaceInfo, in scope: LibraryScope = .section(.all)) -> LibraryView {
        var view = LibraryView(scope)
        view.filters.choose(.at(place), on: .places)
        return view
    }
}
