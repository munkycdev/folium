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
    /// How the page showed the map before it was done.
    @ObservationIgnored private var early: ReliefView?

    /// `patience` is how long the page may be silent after an order.
    public init(places: PlacesModel, online: OnlineMap, patience: Duration = .seconds(8), send: @escaping (String) -> Void) {
        (self.places, self.online, self.patience, self.send) = (places, online, patience, send)
    }

    /// The page is there again, after macOS had stopped it, or for the first time.
    private func begin() {
        guard isReady, !hasBegun, !isOver, let frame = places.frame else { return }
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
        guard watch == nil else { return }
        watch = Task { [weak self, patience] in
            var seen = -1
            while !Task.isCancelled {
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled, let self, !isOver else { return }
                if heard >= given { return watch = nil }
                // It has heard nothing in all that time.
                if heard == seen { return end(.stopped) }
                seen = heard
            }
        }
    }

    public func hear(_ text: String) {
        guard !isOver, let report = MapReport(text) else { return }
        switch report {
        case .ready:
            isReady = true
            hasBegun = false
            online.isDrawn = false
            places.relief = nil
            begin()
        case .heard(let number): heard = max(heard, number)
        case .camera(let view): if isDrawn { places.relief = view } else { early = view }
        case .heights(let nets): places.take(nets)
        case .drawn: Task { await look() }
        case .over: end(.stopped)
        }
    }

    /// The page says that it is done, and only Folium knows whether anything of the map has come.
    private func look() async {
        let trouble = await online.whyEmpty()
        guard !isOver else { return }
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
