import FoliumBindings
import Foundation
import Observation

/// The state of the Mac, as far as looking at thousands of pictures depends on it.
public struct MacState: Equatable, Sendable {
    public var isPluggedIn: Bool
    public var savesPower: Bool
    public var isHot: Bool

    public init(isPluggedIn: Bool = true, savesPower: Bool = false, isHot: Bool = false) {
        (self.isPluggedIn, self.savesPower, self.isHot) = (isPluggedIn, savesPower, isHot)
    }
}

/// Lets a model look at one photo after the other, and shows what it suggests.
@MainActor
@Observable
public final class TaggingModel {
    public enum State: Equatable, Sendable {
        case off
        case cannot(TaggingObstacle)
        case unplugged, savingPower, hot
        /// The model failed. Folium tries again after a while.
        case troubled
        case looking
        /// All photos that have a picture were looked at.
        case finished
    }

    public private(set) var isOn: Bool
    public private(set) var state = State.off
    public private(set) var progress: TaggingProgress?
    /// How many pictures were looked at since the start.
    public private(set) var looks = 0
    /// What is suggested for the photos in `suggestedFor`.
    public private(set) var suggestions: [TagSuggestion] = []
    public private(set) var suggestedFor: Set<Int64> = []

    public static let setting = "suggestsTags"

    private let library: LibraryModel
    private let tagger: any Tagger
    private let settings: UserDefaults
    /// Nothing is looked at or suggested without this, whatever the setting says.
    private let isAllowed: Bool
    private let mac: @MainActor () -> MacState
    private var folium: Folium { library.folium }
    /// Whether the library has the switch as it is.
    private var isShown: Bool?
    /// Words that the window was not told of.
    private var hasNews = false
    private var told = ContinuousClock.now
    /// What the library was when nothing was left.
    private var finished: (revision: UInt64, pictures: Int, at: ContinuousClock.Instant)?
    /// How often the model failed at a picture, and how often one after the other.
    private var failures: [Int64: Int] = [:]
    private var failedInARow = 0
    /// How often suggestions were asked for.
    private var reads = 0
    /// The wait for the next step. Somebody who uses the switch does not wait for it.
    private var rest: Task<Void, any Error>?

    /// Each time the window reads its numbers again, so this is rare.
    private static let tellsEvery = Duration.seconds(60)
    private static let asksAgainAfter = Duration.seconds(30)
    private static let asksAnywayAfter = Duration.seconds(3600)
    private static let tries = 3
    /// Until a picture has another turn, in minutes: one that the model cannot do, and one where it may have been busy.
    private static let pauses: (failed: UInt32, later: UInt32) = (24 * 60, 60)

    /// `isOnAtFirst` holds until somebody uses the switch.
    public init(library: LibraryModel, tagger: any Tagger, settings: UserDefaults, isOnAtFirst: Bool = true, isAllowed: Bool = true,
                mac: @escaping @MainActor () -> MacState) {
        (self.library, self.tagger, self.settings, self.isAllowed, self.mac) = (library, tagger, settings, isAllowed, mac)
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
        // The next window starts with what this one has found.
        if hasNews { folium.tellOfTags() }
    }

    /// Turns suggestions on or off. The words are kept.
    public func turn(on: Bool) async {
        guard isAllowed else { return }
        settings.set(on, forKey: Self.setting)
        isOn = on
        (finished, failedInARow) = (nil, 0)
        state = on ? .looking : .off
        await show()
        await readSuggestions()
        rest?.cancel()
    }

    /// Lets the library show suggestions, or not. Reading them takes a moment with many photos.
    private func show() async {
        guard isShown != isOn else { return }
        let (folium, on) = (folium, isOn)
        let done: Void? = await Task.detached { try? folium.showSuggestedTags(on: on) }.value
        // If the library could not do it, the next step asks again.
        guard done != nil else { return }
        isShown = on
        // The library is the same, but a search finds something else in it.
        if !library.view.search.isEmpty { await library.searchAnew() }
        await readProgress()
    }

    /// Looks at one picture, if that is possible now. Returns how long to wait before the next.
    func step() async -> Duration {
        await show()
        guard isOn else {
            state = .off
            return .seconds(1)
        }
        if let obstacle = tagger.obstacle() {
            state = .cannot(obstacle)
            return .seconds(10)
        }
        let mac = mac()
        if let reason: State = !mac.isPluggedIn ? .unplugged : mac.savesPower ? .savingPower : mac.isHot ? .hot : nil {
            state = reason
            return .seconds(5)
        }
        let (revision, pictures) = (folium.libraryRevision(), library.picturesMade)
        if let finished {
            let (isSame, since) = ((finished.revision, finished.pictures) == (revision, pictures), finished.at.duration(to: .now))
            // Also with nothing new, because some pictures may have another turn.
            if since < (isSame ? Self.asksAnywayAfter : Self.asksAgainAfter) { return .seconds(2) }
        }
        let folium = folium
        let visible = library.selection.map { [$0] + library.visibleCaptures } ?? library.visibleCaptures
        let next = await Task.detached { Result { try folium.nextToTag(visible: visible) } }.value
        guard case .success(let picture) = next else { return wait() }
        guard let picture else {
            (state, finished) = (.finished, (revision, pictures, .now))
            await tell(now: true)
            // Also without news: a new picture that the model cannot do is none.
            await readProgress()
            return .seconds(2)
        }
        (state, finished) = (.looking, nil)
        let (sight, side) = await tagger.look(at: picture.jpeg)
        let words: [String]?
        switch sight {
        case .failed:
            try? folium.putOffTagging(asset: picture.asset, minutes: Self.pauses.failed)
            return .zero
        case .later:
            failures[picture.asset, default: 0] += 1
            // It may be this picture, and the others should not wait for it.
            if failures[picture.asset, default: 0] >= Self.tries {
                try? folium.putOffTagging(asset: picture.asset, minutes: Self.pauses.later)
                let pause = wait()
                failedInARow = 0
                return pause
            }
            return wait()
        case .words(let said): words = said
        case .refused: words = nil
        }
        failedInARow = 0
        let name = tagger.name
        let stored: Void? = await Task.detached {
            try? folium.storeTags(asset: picture.asset, model: name, side: UInt32(side), words: words)
        }.value
        guard stored != nil else { return wait() }
        looks += 1
        hasNews = true
        if let now = progress, now.waiting > 0 { progress = TaggingProgress(seen: now.seen + 1, waiting: now.waiting - 1) }
        return .zero
    }

    /// Each failure makes the next wait longer, up to ten minutes.
    private func wait() -> Duration {
        failedInARow += 1
        state = .troubled
        return .seconds(min(600, 5 << min(failedInARow - 1, 7)))
    }

    private func tell(now: Bool) async {
        guard hasNews, now || told.duration(to: .now) > Self.tellsEvery else { return }
        (hasNews, told) = (false, .now)
        folium.tellOfTags()
        await readProgress()
    }

    private func readProgress() async {
        let folium = folium
        progress = await Task.detached { try? folium.taggingProgress() }.value
    }

    /// Reads what is suggested for the selected photos.
    public func readSuggestions() async {
        reads += 1
        let (folium, photos, mine) = (folium, library.selected, reads)
        let found = await Task.detached { (try? folium.suggestedTags(captures: photos.sorted())) ?? [] }.value
        // One that began later knows better, for instance that the switch is off.
        guard mine == reads, photos == library.selected else { return }
        (suggestions, suggestedFor) = (found, photos)
    }

    /// What is suggested for the selected photos, as far as it is known.
    public var shown: [TagSuggestion] { suggestedFor == library.selected ? suggestions : [] }

    /// How many photos a search may miss because nobody has looked at them yet. Nil if suggestions are not searched.
    public var unseen: Int? {
        guard isOn, let waiting = progress?.waiting, waiting > 0 else { return nil }
        if case .cannot = state { return nil }
        return Int(waiting)
    }
}
