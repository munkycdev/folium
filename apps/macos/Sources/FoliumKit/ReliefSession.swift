import Foundation
import Observation

/// The map with relief as long as its page is there. It passes on how somebody moves the map, and what the page says about it.
@MainActor
@Observable
public final class ReliefSession {
    /// Whether the page has drawn the whole map once. Before that the offline map is shown.
    public var isDrawn: Bool { online.isDrawn && !isOver }

    @ObservationIgnored private let places: PlacesModel
    @ObservationIgnored private let online: OnlineMap
    @ObservationIgnored private let send: (String) -> Void
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var isOver = false
    /// The last order, and the last one that the page has heard.
    @ObservationIgnored private var given = 0
    @ObservationIgnored private var heard = 0
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// What the page has said so far, and for how long it is being waited for.
    @ObservationIgnored private var said = 0
    @ObservationIgnored private var rounds = 0
    /// Goes up with each page that is waited for.
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var wasReady = false
    /// Starts the page once more. False if that was tried often enough.
    @ObservationIgnored public var startAgain: () -> Bool = { false }
    /// macOS lets a page rest while nobody can see it, and then its silence means nothing.
    @ObservationIgnored public var isVisible: () -> Bool = { true }
    /// How the page showed the map before it was done.
    @ObservationIgnored private var early: ReliefView?

    /// `patience` is how long the page may be silent after an order. It gets three times as long to come further with a new map.
    public init(places: PlacesModel, online: OnlineMap, patience: Duration = .seconds(8), send: @escaping (String) -> Void) {
        (self.places, self.online, self.patience, self.send) = (places, online, patience, send)
        watch = Task { [weak self, patience] in
            var (asked, progress, quiet) = (0, -1, 0)
            while (try? await Task.sleep(for: patience)) != nil {
                guard let self, !isOver else { return }
                guard isVisible() else { continue }
                if online.isDrawn {
                    // It has had all that time for the orders of the last look.
                    if heard < asked { fail() }
                } else {
                    let now = said + (await online.squares())
                    quiet = now == progress ? quiet + 1 : 0
                    progress = now
                    rounds += 1
                    if quiet >= 3 || rounds >= 15 { fail(); quiet = 0 }
                }
                asked = given
            }
        }
    }

    private func begin() {
        guard isReady, !hasBegun, !isOver, let frame = places.shown else { return }
        hasBegun = true
        places.mover = { [weak self] in self?.order($0) }
        order(.begin(frame, turn: places.angle?.turn, tilt: places.angle?.tilt))
    }

    /// The map knows by now where to begin, or it has another size.
    public func lookAgain() { begin() }

    private func order(_ order: MapOrder) {
        guard isReady, !isOver else { return }
        given += 1
        send(order.text(number: given))
    }

    /// The page is not there, or it is of no use. Until it has begun again, the offline map shows.
    public func fail() {
        guard !isOver else { return }
        guard startAgain() else { return end(wasReady ? .stopped : .notStarted) }
        waitForPage()
        isReady = false
    }

    private func waitForPage() {
        (hasBegun, heard, rounds, early) = (false, given, 0, nil)
        page += 1
        online.isDrawn = false
        places.relief = nil
    }

    public func hear(_ text: String) {
        guard !isOver, let report = MapReport(text) else { return }
        said += 1
        // What a page that is gone had said may arrive late.
        guard isReady || report == .ready || report == .over else { return }
        switch report {
        case .ready:
            waitForPage()
            (isReady, wasReady) = (true, true)
            begin()
        case .heard(let number): heard = max(heard, number)
        case .camera(let view): if isDrawn { places.relief = view } else { early = view }
        case .heights(let nets): places.take(nets)
        case .drawn: Task { [page] in await look(at: page) }
        case .over: fail()
        }
    }

    /// The page says that it is done, and only Folium knows whether anything of the map has come.
    private func look(at mine: Int) async {
        let trouble = await online.whyEmpty()
        guard !isOver, mine == page else { return }
        if let trouble { return online.end(.service(trouble)) }
        online.isDrawn = true
        if let early { places.relief = early }
        early = nil
    }

    /// The page is gone, because somebody left it or because it does not work.
    public func end(_ problem: OnlineMapProblem? = nil) {
        guard !isOver else { return }
        isOver = true
        online.isDrawn = false
        watch?.cancel()
        (places.mover, places.relief) = (nil, nil)
        if let problem { online.end(problem) }
    }
}
