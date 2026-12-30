import FoliumMapTiler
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
        case .notKept: "macOS did not keep this key in the Keychain, so Folium does not know it after a restart."
        case .notForgotten: "macOS did not remove the key from the Keychain. Search there for “MapTiler”."
        case .service(.refused): "MapTiler did not accept this key. Copy the whole key again from “MapTiler keys”, and see there that it is not locked."
        case .service(.limited): "MapTiler knows this key, but it is locked to certain websites or apps. Edit it in “MapTiler keys” and empty the allowed origins and the User-Agent."
        case .service(.tooMany): "MapTiler gives no more pictures for this key at the moment. Its free plan has a limit for each month."
        case .service(.nothingThere): "MapTiler did not find your Folium map."
        case .service(.away): "MapTiler cannot be reached, so this is the offline map."
        case .service(.unreadable): "Folium cannot read what MapTiler sent for your map, so this is the offline map."
        case .service(.notAllowed): "MapTiler knows this key, but your plan does not include what Folium needs for this map."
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
    /// The question to the Keychain while macOS thinks about it, or asks somebody.
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var isKept = true
    /// The last work on the Keychain. One waits for the other, so that what was removed is not written back.
    @ObservationIgnored private var keyWork: Task<Void, Never>?
    /// Whether the key that is being tried was typed, and what was wrong before somebody typed a wrong one.
    @ObservationIgnored private var isTyped = false
    @ObservationIgnored private var earlier: (known: Bool, problem: OnlineMapProblem?) = (false, nil)
    @ObservationIgnored private var service: (any MapPictures)?
    /// Goes up with every start and stop. A picture for an earlier one no longer counts.
    @ObservationIgnored private var run = 0
    /// The same for the first question with a key. A map that is shown goes on meanwhile.
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var lastTry: ContinuousClock.Instant?

    /// The squares on the screen, from the middle outwards.
    private var wanted: [MapTile] = []
    /// Squares that MapTiler does not have, and those that did not arrive.
    @ObservationIgnored private var absent: Set<MapTile> = []
    /// Those that arrived and could not be read. They are not asked for again either.
    @ObservationIgnored private var unreadable: Set<MapTile> = []
    @ObservationIgnored private var failed: Set<MapTile> = []
    @ObservationIgnored private var loading: Set<MapTile> = []
    @ObservationIgnored private var stored: [MapTile: Data] = [:]
    @ObservationIgnored private var order: [MapTile] = []

    public init(place: any MapKeyPlace, settings: UserDefaults, connect: @escaping @Sendable (String) -> (any MapPictures)?,
                decode: @escaping @Sendable (Data) -> Picture?) {
        (self.place, self.settings, self.connect, self.decode) = (place, settings, connect, decode)
    }

    // MARK: The key

    /// Asks the Keychain until it has answered. macOS may ask back, so this is not done before the map is looked at.
    public func readKey() async {
        guard !hasRead else { return }
        // Whoever comes while it is asked waits for the same answer, so that macOS asks once.
        let question = reading ?? Task { await askKeychain() }
        reading = question
        await question.value
    }

    private func askKeychain() async {
        let answer = await atKeychain { try $0.read() }
        reading = nil
        guard !hasRead else { return }
        switch answer {
        case .success(let found):
            (key, hasKey, hasRead) = (found, found != nil, true)
            if problem == .notRead { problem = nil }
        case .failure: problem = .notRead
        }
    }

    private func atKeychain<Answer: Sendable>(
        _ work: @escaping @Sendable (any MapKeyPlace) throws -> Answer
    ) async -> Result<Answer, any Error> {
        let (place, before) = (place, keyWork)
        let task = Task.detached {
            await before?.value
            return Result { try work(place) }
        }
        keyWork = Task { _ = await task.value }
        return await task.value
    }

    /// Shows the map of MapTiler with this key, or with the known one if nothing was typed. A new key is kept
    /// once a picture has come with it.
    @discardableResult
    public func use(_ typed: String = "") async -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            let before = attempt
            await readKey()
            // Another key was typed meanwhile, and that one counts.
            guard before == attempt else { return false }
        }
        guard let key = typed.isEmpty ? key : typed else { return false }
        if typed.isEmpty { earlier = (false, nil) } else if !earlier.known { earlier = (true, problem) }
        isTyped = !typed.isEmpty
        guard await start(key) else { return false }
        earlier = (false, nil)
        settings.set(false, forKey: Self.isOffline)
        guard key != self.key || !isKept else { return true }
        (self.key, hasKey, hasRead, isKept) = (key, true, true, true)
        if case .failure = await atKeychain({ try $0.keep(key) }), self.key == key { (isKept, problem) = (false, .notKept) }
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
        (key, hasKey, hasRead, isKept) = (nil, false, true, true)
        // Should macOS not remove it, Folium still does not use it after a restart.
        settings.set(true, forKey: Self.isOffline)
        if case .failure = await atKeychain({ try $0.forget() }), key == nil { problem = .notForgotten }
    }

    /// The dialog is closed. A typed key that is still being tried is dropped, and a wrong one no longer matters if
    /// there is another.
    public func endTyping() {
        if isTrying, isTyped {
            attempt += 1
            isTrying = false
        }
        if earlier.known, hasKey || problem == .notAKey { problem = earlier.problem }
        earlier = (false, nil)
        // The Keychain may have been opened for the dialog.
        if isReady { Task { await use() } }
    }

    /// Whether the map could be shown and nobody has tried.
    private var isReady: Bool { problem == nil && key != nil && !isOn && !isTrying && !settings.bool(forKey: Self.isOffline) }

    // MARK: On and off

    /// Asks for one picture. Only when that is there does the page change.
    private func start(_ key: String) async -> Bool {
        guard let service = connect(key) else {
            problem = .notAKey
            return false
        }
        attempt += 1
        let mine = attempt
        (isTrying, lastTry) = (true, .now)
        let first = wanted.first ?? MapTile(zoom: 0, column: 0, row: 0)
        // The map may move meanwhile, which ends the question of the page and must not end this one.
        let answer = await Task.detached { await Self.ask(service, first) }.value
        guard mine == attempt else {
            service.close()
            return false
        }
        isTrying = false
        switch answer {
        case .failure(let trouble):
            service.close()
            // The map that is shown stays when only a new key is refused.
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
        (run, attempt) = (run + 1, attempt + 1)
        leave()
        (isOn, isTrying, self.problem, lastTry) = (false, false, problem, .now)
        // What was said before is out of date.
        earlier = (false, nil)
        (pictures, stored, order) = ([:], [:], [])
    }

    private func leave() {
        service?.close()
        service = nil
        (loading, absent, unreadable, failed) = ([], [], [], [])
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
        if problem == nil {
            await readKey()
            // Meanwhile somebody may have typed another key or left the page.
            if isReady, !wanted.isEmpty { await use() }
        } else if problem == .service(.away), let lastTry, lastTry.duration(to: .now) > Self.pause {
            await use()
        }
    }

    /// The page is gone. What was asked for may still arrive, and nothing more is asked for.
    public func hide() {
        wanted = []
        if isOn { fill() }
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
            guard pictures[tile] == nil, !loading.contains(tile), !absent.contains(tile), !unreadable.contains(tile), !failed.contains(tile) else { continue }
            loading.insert(tile)
            Task { [run] in await load(tile, run) }
        }
        let isComplete = wanted.allSatisfy { pictures[$0] != nil }
        if isComplete || pictures.count > Self.most.shown {
            let onScreen = Set(wanted)
            pictures = pictures.filter { onScreen.contains($0.key) }
        }
        // One lost picture is no reason to leave. That none is there is one.
        if loading.isEmpty, !wanted.isEmpty, !wanted.contains(where: { pictures[$0] != nil }) {
            if !failed.isEmpty { stop(.service(.away)) } else if wanted.contains(where: unreadable.contains) { stop(.service(.unreadable)) }
        }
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
        case (.failure(.unreadable), _): unreadable.insert(tile)
        case (.failure(.notAllowed), _): return stop(.service(.notAllowed))
        case (.failure(.refused), _): return stop(.service(.refused))
        case (.failure(.limited), _): return stop(.service(.limited))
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

    /// Where a square lies on a map of this size, once for each world that is shown. The edges are on whole points,
    /// so that no line shows between two of them on any screen.
    public func places(of tile: MapTile, in size: CGSize) -> [CGRect] {
        let side = scale / Double(1 << tile.zoom)
        let origin = origin(in: size)
        func edge(_ start: Double, _ number: Int) -> Double { (start + Double(number) * side).rounded() }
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
