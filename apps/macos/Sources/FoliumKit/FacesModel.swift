import FoliumBindings
import FoliumLink
import Foundation
import Observation

/// Looks for faces in one photo after the other, as `TaggingModel` does for tags, and has them grouped (ADR 045).
@MainActor
@Observable
public final class FacesModel {
    public enum State: Equatable, Sendable {
        case off
        /// This macOS has nothing for it.
        case oldSystem
        case unplugged, savingPower, hot
        /// It failed. Folium tries again after a while.
        case troubled
        case looking
        /// All photos that have a picture were looked at.
        case finished
    }

    public private(set) var isOn: Bool
    public private(set) var state = State.off
    public private(set) var progress: FacesProgress?
    /// What macOS keeps to compare faces was thrown away, and nothing was looked at since.
    public private(set) var isForgotten = false
    /// How many pictures were looked at since the start.
    public private(set) var looks = 0

    public static let setting = "looksForFaces"

    private let library: LibraryModel
    private let finder: any FaceFinder
    private let settings: UserDefaults
    /// Nothing is looked at or suggested without this, whatever the setting says.
    private let isAllowed: Bool
    private let mac: @MainActor () -> MacState
    private var folium: Folium { library.folium }
    /// Whether the library has the switch as it is.
    private var isShown: Bool?
    /// Whether the library knows the collection.
    private var isReady = false
    /// Faces that the window was not told of.
    private var hasNews = false
    private var told = ContinuousClock.now
    /// What the library was when nothing was left.
    private var finished: (revision: UInt64, pictures: Int, at: ContinuousClock.Instant)?
    private var patience = Patience()
    private var rest: Task<Void, any Error>?

    private static let tellsEvery = Duration.seconds(60)
    private static let asksAgainAfter = Duration.seconds(30)
    private static let asksAnywayAfter = Duration.seconds(3600)
    /// Until a picture has another turn, in minutes: one that macOS cannot do, and one where it may have been busy.
    private static let pauses: (failed: UInt32, later: UInt32) = (24 * 60, 60)

    /// `isOnAtFirst` holds until somebody uses the switch.
    public init(library: LibraryModel, finder: any FaceFinder, settings: UserDefaults, isOnAtFirst: Bool = true, isAllowed: Bool = true,
                mac: @escaping @MainActor () -> MacState) {
        (self.library, self.finder, self.settings, self.isAllowed, self.mac) = (library, finder, settings, isAllowed, mac)
        isOn = isAllowed && (settings.object(forKey: Self.setting) as? Bool ?? isOnAtFirst)
    }

    /// Looks at pictures until the task is cancelled.
    public func run() async {
        guard isAllowed else { return }
        while !Task.isCancelled {
            let pause = await step()
            await tell(now: pause > .seconds(1))
            guard pause > .zero, !Task.isCancelled else { continue }
            let rest = Task { try await Task.sleep(for: pause) }
            self.rest = rest
            await withTaskCancellationHandler { _ = try? await rest.value } onCancel: { rest.cancel() }
        }
        if hasNews { folium.tellOfTags() }
    }

    /// Turns looking and suggesting on or off. What was confirmed stays.
    public func turn(on: Bool) async {
        guard isAllowed else { return }
        settings.set(on, forKey: Self.setting)
        isOn = on
        finished = nil
        patience.worked()
        state = on ? .looking : .off
        await show()
        rest?.cancel()
    }

    /// Lets macOS throw away what it keeps to compare faces. What was confirmed stays. Only while nothing is looked at, because it
    /// would begin anew at once. Returns whether it is gone.
    public func forget() async -> Bool {
        guard !isOn else { return false }
        let done = await finder.forget()
        if done { (isReady, isForgotten) = (false, true) }
        library.say(done ? "macOS keeps nothing about faces for Folium now" : "macOS could not throw it away. Try again later.")
        return done
    }

    private func show() async {
        guard isShown != isOn else { return }
        folium.suggestPeople(on: isOn)
        isShown = isOn
        hasNews = true
        await tell(now: true)
    }

    /// Looks at one picture, if that is possible now. Returns how long to wait before the next.
    func step() async -> Duration {
        await show()
        guard isOn else {
            state = .off
            return .seconds(1)
        }
        let mac = mac()
        if let reason: State = !mac.isPluggedIn ? .unplugged : mac.savesPower ? .savingPower : mac.isHot ? .hot : nil {
            state = reason
            return .seconds(5)
        }
        let folium = folium
        if !isReady {
            switch await finder.begin() {
            case .oldSystem:
                state = .oldSystem
                return .seconds(600)
            case .later: return wait()
            case .ready(let mark):
                guard (try? folium.useFaceCollection(mark: mark)) != nil else { return wait() }
                isReady = true
                await readProgress()
            }
        }
        let (revision, pictures) = (folium.libraryRevision(), library.picturesMade)
        if let finished {
            let (isSame, since) = ((finished.revision, finished.pictures) == (revision, pictures), finished.at.duration(to: .now))
            // Also with nothing new, because some pictures may have another turn.
            if since < (isSame ? Self.asksAnywayAfter : Self.asksAgainAfter) { return .seconds(2) }
        }
        let visible = library.selection.map { [$0] + library.visibleCaptures } ?? library.visibleCaptures
        let next = await Task.detached { Result { try folium.nextForFaces(visible: visible) } }.value
        guard case .success(let picture) = next else { return wait() }
        (state, finished) = (.looking, nil)
        guard let picture else {
            guard await group(isLast: true) else { return wait() }
            (state, finished) = (.finished, (revision, pictures, .now))
            await tell(now: true)
            await readProgress()
            return .seconds(2)
        }
        let seen: SightedFaces
        switch await finder.look(at: picture.jpeg, name: picture.name) {
        case .failed:
            try? folium.putOffFaces(asset: picture.asset, minutes: Self.pauses.failed)
            return .zero
        case .later:
            // The service may have ended, and its collection may be another one when it starts again.
            (state, isReady) = (.troubled, false)
            let (pause, putsOff) = patience.failed(at: picture.asset)
            if putsOff { try? folium.putOffFaces(asset: picture.asset, minutes: Self.pauses.later) }
            return pause
        case .faces(let found): seen = found
        }
        let stored: Void? = await Task.detached {
            let faces = seen.faces.map { FaceFound(number: $0.number, spot: FaceSpot(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) }
            return try? folium.storeFaces(asset: picture.asset, isLarge: picture.isLarge, wide: seen.wide, high: seen.high, faces: faces)
        }.value
        guard stored != nil else { return wait() }
        looks += 1
        isForgotten = false
        hasNews = true
        if let now = progress, now.waiting > 0 { progress = FacesProgress(seen: now.seen + 1, waiting: now.waiting - 1) }
        guard await group(isLast: false) else { return wait() }
        patience.worked()
        return .zero
    }

    /// Has the faces grouped, if it is time for that. Returns false if it went wrong.
    private func group(isLast: Bool) async -> Bool {
        let folium = folium
        let should = await Task.detached { try? folium.shouldGroupFaces(isLast: isLast) }.value
        guard let should else { return false }
        guard should else { return true }
        guard let groups = await finder.group() else {
            isReady = false
            return false
        }
        let stored: Void? = await Task.detached {
            try? folium.storeFaceGroups(groups: groups.map { FaceOfGroup(number: $0.number, group: $0.group) })
        }.value
        hasNews = true
        return stored != nil
    }

    private func wait() -> Duration {
        state = .troubled
        return patience.failed()
    }

    private func tell(now: Bool) async {
        guard hasNews, now || told.duration(to: .now) > Self.tellsEvery else { return }
        (hasNews, told) = (false, .now)
        folium.tellOfTags()
        await readProgress()
    }

    private func readProgress() async {
        guard isReady else { return }
        let folium = folium
        progress = await Task.detached { try? folium.facesProgress() }.value
    }
}
