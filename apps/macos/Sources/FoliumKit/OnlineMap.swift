import FoliumMapTiler
import Foundation
import Observation

/// Why the page shows the offline map although somebody wanted the other one.
public enum OnlineMapProblem: Equatable, Sendable {
    /// The typed text is no key.
    case notAKey
    /// macOS did not hand out the key, or did not keep it.
    case notRead, notKept, notForgotten
    case service(MapTilerProblem)
    /// Only the installed app has the part that draws this map.
    case notInstalled
    /// macOS did not start that part, or the part gave up.
    case notStarted, stopped

    public var explanation: String {
        switch self {
        case .notAKey: "This cannot be a key of MapTiler. A key has at least 8 letters and digits and no spaces."
        case .notRead: "macOS did not let Folium read the key in the Keychain."
        case .notKept: "macOS did not keep this key in the Keychain, so Folium does not know it after a restart."
        case .notForgotten: "macOS did not remove the key from the Keychain. Search there for “MapTiler”."
        case .service(.refused): "MapTiler did not accept this key. Copy the whole key again from “MapTiler keys”, and see there that it is not locked."
        case .service(.limited): "MapTiler knows this key, but it is locked to certain websites or apps. Edit it in “MapTiler keys” and empty the allowed origins and the User-Agent."
        case .service(.tooMany): "MapTiler gives nothing more for this key at the moment. Its free plan has a limit for each month."
        case .service(.nothingThere): "MapTiler did not find your Folium map."
        case .service(.away): "MapTiler cannot be reached, so this is the offline map."
        case .service(.unreadable): "Folium cannot read what MapTiler sent for your map, so this is the offline map."
        case .service(.notAllowed): "MapTiler knows this key, but your plan does not include what Folium needs for this map."
        case .notInstalled: "This map is only in the installed app, and this Folium was started from its source."
        case .notStarted: "macOS did not start the part of Folium that draws this map. Quit Folium and open it again."
        case .stopped: "The map stopped drawing, so this is the offline map."
        }
    }
}

/// The map of MapTiler: whether it is wanted, the key for it, and the way to its pieces.
///
/// It asks for nothing until it has a key. What came is kept in memory alone, because the names of the pieces tell where
/// somebody looked.
@MainActor
@Observable
public final class OnlineMap {
    /// Whether the page shows the map of MapTiler, or is about to.
    public private(set) var isOn = false
    /// Whether the first question with a key is under way.
    public private(set) var isTrying = false
    public private(set) var problem: OnlineMapProblem?
    public private(set) var hasKey = false
    /// Whether the map with relief is on the screen. Before that the offline map is.
    public internal(set) var isDrawn = false
    /// Whether it is on its way.
    public var isBusy: Bool { isTrying || isOn && isSeen && !isDrawn }
    /// Goes up with every start, so that the page of the map begins anew.
    public private(set) var run = 0

    /// How long it waits before it tries again by itself.
    private static let pause = Duration.seconds(30)
    private static let isOffline = "map stays offline"

    @ObservationIgnored private let place: any MapKeyPlace
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let connect: @Sendable (String) -> (any MapPieces)?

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
    @ObservationIgnored private var service: (any MapPieces)?
    @ObservationIgnored private var relay: MapRelay?
    /// Goes up with every first question with a key. A map that is shown goes on meanwhile.
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var lastTry: ContinuousClock.Instant?

    public init(place: any MapKeyPlace, settings: UserDefaults, connect: @escaping @Sendable (String) -> (any MapPieces)?) {
        (self.place, self.settings, self.connect) = (place, settings, connect)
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
    /// once something has come with it.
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

    /// Asks what the map looks like. Only when that is there does the page change.
    private func start(_ key: String) async -> Bool {
        guard let service = connect(key) else {
            problem = .notAKey
            return false
        }
        attempt += 1
        let mine = attempt
        (isTrying, lastTry) = (true, .now)
        let relay = MapRelay(service) { [weak self] trouble in
            Task { @MainActor in self?.end(.service(trouble), of: mine) }
        }
        // The map may move meanwhile, which ends the question of the page and must not end this one.
        let answer = await Task.detached { await Self.ask(relay) }.value
        guard mine == attempt else {
            service.close()
            return false
        }
        isTrying = false
        if let trouble = answer {
            service.close()
            // The map that is shown stays when only a new key is refused.
            problem = .service(trouble)
            return false
        }
        self.service?.close()
        (self.service, self.relay, shown, isOn, isDrawn, problem) = (service, relay, mine, true, false, nil)
        run += 1
        return true
    }

    /// The question that the map on the page began with.
    @ObservationIgnored private var shown = 0

    private nonisolated static func ask(_ relay: MapRelay) async -> MapTilerProblem? {
        do throws(MapTilerProblem) { _ = try await relay.piece(.style) } catch { return error }
        return nil
    }

    /// The map cannot go on, so the page shows the offline one.
    public func end(_ problem: OnlineMapProblem) { if isOn { stop(problem) } }

    private func end(_ problem: OnlineMapProblem, of question: Int) { if question == shown { end(problem) } }

    private func stop(_ problem: OnlineMapProblem?) {
        attempt += 1
        service?.close()
        (service, relay) = (nil, nil)
        (isOn, isDrawn, isTrying, self.problem, lastTry) = (false, false, false, problem, .now)
        // What was said before is out of date.
        earlier = (false, nil)
    }

    // MARK: The map

    /// The page is gone. Whatever waits for the Keychain then asks for nothing.
    public func hide() { isSeen = false }
    private var isSeen = false

    /// Somebody looks at the map.
    public func look() async {
        isSeen = true
        guard !isOn, !settings.bool(forKey: Self.isOffline), !isTrying else { return }
        if problem == nil {
            await readKey()
            // Meanwhile somebody may have typed another key or left the page.
            if isReady, isSeen { await use() }
        } else if problem == .service(.away), let lastTry, lastTry.duration(to: .now) > Self.pause {
            await use()
        }
    }

    /// Whom the page of the map asks for its pieces.
    public var pieces: MapRelay? { relay }

    /// How many squares have come so far.
    func squares() async -> Int { await relay?.account.squares ?? 0 }

    /// Why nothing of the map has come, or nil if something has.
    func whyEmpty() async -> MapTilerProblem? {
        guard let account = await relay?.account else { return .away }
        return account.squares > 0 ? nil : account.trouble ?? .nothingThere
    }
}
