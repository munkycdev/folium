import Foundation
import Observation

/// Who gives pictures of the map. In checks somebody else than MapTiler does.
public protocol MapPictures: Sendable {
    func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data
    func close()
}

extension MapTiler: MapPictures {}

/// Why the page shows the offline map although somebody wanted the other one.
public enum OnlineMapProblem: Equatable, Sendable {
    /// The typed text is no key.
    case notAKey
    /// macOS did not hand out the key, or did not keep it.
    case notRead, notKept, notForgotten
    case service(MapTilerProblem)

    public var explanation: String {
        switch self {
        case .notAKey: "This cannot be a key of MapTiler. A key has at least 8 letters and digits and no spaces."
        case .notRead: "macOS did not let Folium read the key in the Keychain."
        case .notKept: "macOS did not keep the key in the Keychain, so Folium asks for it again after a restart."
        case .notForgotten: "macOS did not remove the key from the Keychain. It is there as “Folium MapTiler key”."
        case .service(.refused): "MapTiler did not accept this key. It may be wrong, or limited to other apps and websites."
        case .service(.tooMany): "MapTiler gives no more pictures for this key at the moment. Its free plan has a limit for each month."
        case .service(.nothingThere): "MapTiler did not find your Folium map."
        case .service(.away): "MapTiler cannot be reached, so this is the offline map."
        }
    }
}

/// The map of MapTiler: whether it is wanted, the key for it, and its pictures for what the page shows.
///
/// It asks for nothing until it has a key, and only for squares that are on the screen. Pictures are kept in
/// memory alone, because their addresses tell where somebody looked.
@MainActor
@Observable
public final class OnlineMap<Picture: Sendable> {
    /// Whether the page shows the map of MapTiler.
    public private(set) var isOn = false
    /// Whether a first picture is being asked for.
    public private(set) var isTrying = false
    public private(set) var problem: OnlineMapProblem?
    public private(set) var hasKey = false
    public private(set) var pictures: [MapTile: Picture] = [:]

    private static var most: (atOnce: Int, stored: Int, shown: Int) { (6, 400, 64) }
    /// How long it waits before it tries again by itself.
    private static var pause: Duration { .seconds(30) }
    private static var isOffline: String { "map stays offline" }

    @ObservationIgnored private let place: any MapKeyPlace
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let connect: @Sendable (String) -> (any MapPictures)?
    @ObservationIgnored private let decode: @Sendable (Data) -> Picture?

    @ObservationIgnored private var key: String?
    @ObservationIgnored private var hasRead = false
    @ObservationIgnored private var service: (any MapPictures)?
    /// Goes up with every start and stop. What belongs to an earlier one no longer counts.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var lastTry: ContinuousClock.Instant?

    /// The squares on the screen, from the middle outwards.
    private var wanted: [MapTile] = []
    /// Squares that MapTiler does not have, and those that did not arrive.
    @ObservationIgnored private var absent: Set<MapTile> = []
    @ObservationIgnored private var failed: Set<MapTile> = []
    @ObservationIgnored private var loading: Set<MapTile> = []
    @ObservationIgnored private var stored: [MapTile: Data] = [:]
    @ObservationIgnored private var order: [MapTile] = []

    public init(place: any MapKeyPlace, settings: UserDefaults, connect: @escaping @Sendable (String) -> (any MapPictures)?,
                decode: @escaping @Sendable (Data) -> Picture?) {
        (self.place, self.settings, self.connect, self.decode) = (place, settings, connect, decode)
    }

    // MARK: The key

    /// Asks the Keychain, once. macOS may ask back, so this is not done before the map is looked at.
    public func readKey() async {
        guard !hasRead else { return }
        hasRead = true
        let place = place
        let answer = await Task.detached { Result { try place.read() } }.value
        guard key == nil else { return }
        switch answer {
        case .success(let found): (key, hasKey) = (found, found != nil)
        case .failure: problem = .notRead
        }
    }

    /// Shows the map of MapTiler with this key, or with the known one if nothing was typed. A new key is kept
    /// once a picture has come with it.
    @discardableResult
    public func use(_ typed: String = "") async -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let key = typed.isEmpty ? key : typed else { return false }
        guard await start(key) else { return false }
        settings.set(false, forKey: Self.isOffline)
        guard key != self.key else { return true }
        (self.key, hasKey, hasRead) = (key, true, true)
        let place = place
        let isKept = await Task.detached { (try? place.keep(key)) != nil }.value
        if !isKept && self.key == key { problem = .notKept }
        return true
    }

    /// Back to the offline map. The key stays.
    public func turnOff() {
        settings.set(true, forKey: Self.isOffline)
        stop(nil)
    }

    /// Removes the key, and with it the map of MapTiler.
    public func forget() async {
        stop(nil)
        (key, hasKey) = (nil, false)
        let place = place
        let isGone = await Task.detached { (try? place.forget()) != nil }.value
        if !isGone && key == nil { problem = .notForgotten }
    }

    /// What was wrong with a typed key no longer matters when the dialog is closed and the map works or never did.
    public func forgetMistakes() {
        if case .service = problem, isOn { problem = nil }
        if problem == .notAKey { problem = nil }
    }

    // MARK: On and off

    /// Asks for one picture. Only when that is there does the page change.
    private func start(_ key: String) async -> Bool {
        guard let service = connect(key) else {
            problem = .notAKey
            return false
        }
        run += 1
        let mine = run
        (isTrying, lastTry) = (true, .now)
        let first = wanted.first ?? MapTile(zoom: 0, column: 0, row: 0)
        // The map may move meanwhile, which ends the question of the page and must not end this one.
        let answer = await Task.detached { await Self.ask(service, first) }.value
        guard mine == run else {
            service.close()
            return false
        }
        isTrying = false
        switch answer {
        case .failure(let trouble):
            service.close()
            // A key that worked before still does its work when only the new one is refused.
            problem = .service(trouble)
            return false
        case .success(let picture):
            leave()
            run += 1
            store(picture, of: first)
            (self.service, isOn, problem) = (service, true, nil)
            fill()
            return true
        }
    }

    private func stop(_ problem: OnlineMapProblem?) {
        run += 1
        leave()
        (isOn, isTrying, self.problem, lastTry) = (false, false, problem, .now)
        (pictures, stored, order) = ([:], [:], [])
    }

    private func leave() {
        service?.close()
        service = nil
        (loading, absent, failed) = ([], [], [])
    }

    private nonisolated static func ask(_ service: any MapPictures, _ tile: MapTile) async -> Result<Data, MapTilerProblem> {
        do throws(MapTilerProblem) { return .success(try await service.picture(of: tile)) } catch { return .failure(error) }
    }

    // MARK: Pictures

    /// The page shows this part of the world and stays there for a moment.
    public func show(_ frame: MapFrame, in size: CGSize) async {
        wanted = frame.tiles(in: size)
        failed = []
        if isOn { return fill() }
        guard !settings.bool(forKey: Self.isOffline), !isTrying else { return }
        if problem == nil, !hasRead {
            await readKey()
            if key != nil { await use() }
        } else if problem == .service(.away), let lastTry, lastTry.duration(to: .now) > Self.pause {
            await use()
        }
    }

    /// Whether pictures are on their way.
    public var isBusy: Bool { isTrying || !loading.isEmpty }

    /// Of the squares on the screen, how many are still without a picture.
    public var missing: Int { isOn ? wanted.count { pictures[$0] == nil } : 0 }

    /// The pictures in the order they are drawn. Those of another step lie below until the right ones are there.
    public var layers: [(tile: MapTile, picture: Picture)] {
        let zoom = wanted.first?.zoom ?? 0
        return pictures.sorted { abs($0.key.zoom - zoom) > abs($1.key.zoom - zoom) }.map { ($0.key, $0.value) }
    }

    private func fill() {
        // What was asked for and has left the screen may still arrive. It counts at MapTiler either way.
        for tile in wanted where loading.count < Self.most.atOnce {
            guard pictures[tile] == nil, !loading.contains(tile), !absent.contains(tile), !failed.contains(tile) else { continue }
            loading.insert(tile)
            Task { [run] in await load(tile, run) }
        }
        let isComplete = wanted.allSatisfy { pictures[$0] != nil }
        if isComplete || pictures.count > Self.most.shown {
            let onScreen = Set(wanted)
            pictures = pictures.filter { onScreen.contains($0.key) }
        }
        // One lost picture is no reason to leave. That none is there is one.
        if loading.isEmpty, !failed.isEmpty, !wanted.contains(where: { pictures[$0] != nil }) { stop(.service(.away)) }
    }

    private func load(_ tile: MapTile, _ mine: Int) async {
        guard let service else { return }
        let (known, decode) = (stored[tile], decode)
        let answer = await Task.detached { () -> (Result<Data, MapTilerProblem>, Picture?) in
            let answer = if let known { Result<Data, MapTilerProblem>.success(known) } else { await Self.ask(service, tile) }
            return (answer, (try? answer.get()).flatMap(decode))
        }.value
        guard mine == run else { return }
        loading.remove(tile)
        switch answer {
        case (.success(let data), let picture?):
            store(data, of: tile)
            if wanted.contains(tile) { pictures[tile] = picture }
        case (.failure(.nothingThere), _): absent.insert(tile)
        case (.failure(.refused), _): return stop(.service(.refused))
        case (.failure(.tooMany), _): return stop(.service(.tooMany))
        default: failed.insert(tile)
        }
        fill()
    }

    private func store(_ picture: Data, of tile: MapTile) {
        if stored.updateValue(picture, forKey: tile) == nil { order.append(tile) }
        if order.count > Self.most.stored { stored[order.removeFirst()] = nil }
    }
}

extension MapFrame {
    /// The squares that cover a map of this size, from its middle outwards. They are shown at most half a step
    /// larger or smaller than they were made.
    func tiles(in size: CGSize) -> [MapTile] {
        guard size.width > 0, size.height > 0 else { return [] }
        let step = Int(zoom.rounded())
        let count = 1 << step
        let side = scale / Double(count)
        let origin = origin(in: size)
        func range(_ start: Double, _ length: Double) -> ClosedRange<Int> {
            Int((-start / side).rounded(.down))...Int(((length - start) / side).rounded(.up)) - 1
        }
        let rows = range(origin.y, size.height).clamped(to: 0...count - 1)
        var found: [(tile: MapTile, away: Double)] = []
        for column in range(origin.x, size.width) {
            for row in rows {
                let (across, down) = (origin.x + (Double(column) + 0.5) * side - size.width / 2,
                                      origin.y + (Double(row) + 0.5) * side - size.height / 2)
                let tile = MapTile(zoom: step, column: ((column % count) + count) % count, row: row)
                if !found.contains(where: { $0.tile == tile }) { found.append((tile, across * across + down * down)) }
            }
        }
        return found.sorted { $0.away < $1.away }.map(\.tile)
    }

    /// Where a square lies on a map of this size, once for each world that is shown. The edges are on whole pixels
    /// of a fine screen, so that no line shows between two of them.
    public func places(of tile: MapTile, in size: CGSize) -> [CGRect] {
        let side = scale / Double(1 << tile.zoom)
        let origin = origin(in: size)
        func edge(_ start: Double, _ number: Int) -> Double { ((start + Double(number) * side) * 2).rounded() / 2 }
        let (top, bottom) = (edge(origin.y, tile.row), edge(origin.y, tile.row + 1))
        guard bottom > 0, top < size.height else { return [] }
        // The first world that reaches onto the map.
        let first = origin.x - (origin.x / scale).rounded(.up) * scale
        return stride(from: first, to: size.width, by: scale).compactMap { start in
            let (left, right) = (edge(start, tile.column), edge(start, tile.column + 1))
            return right > 0 && left < size.width ? CGRect(x: left, y: top, width: right - left, height: bottom - top) : nil
        }
    }
}
