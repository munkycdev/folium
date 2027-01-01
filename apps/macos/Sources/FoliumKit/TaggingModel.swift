import FoliumBindings
import Foundation
import Observation

/// What a model made of a picture.
public enum Sight: Equatable, Sendable {
    /// These words, perhaps none.
    case words([String])
    /// It does not talk about what is in the picture.
    case refused
    /// It was busy, loading or failed. That says nothing about the picture.
    case later
}

/// Why this Mac has no model that could look at pictures.
public enum TaggingObstacle: Equatable, Sendable {
    /// Folium was built for, or runs on, a macOS whose model cannot see.
    case oldSystem
    case unsuitableMac
    case switchedOff
    /// macOS is still getting it.
    case notReady
    case unknown
}

/// Looks at pictures (ADR 034). It gets nothing else of a photo, so that another model can take its place.
public protocol Tagger: Sendable {
    /// Which model, system and instructions. It is kept with the words, so that they can be compared later.
    var name: String { get }
    /// Why it cannot look at anything now.
    func obstacle() -> TaggingObstacle?
    /// What it sees in a JPEG, and the longer side of the picture that it saw.
    func look(at jpeg: Data) async -> (sight: Sight, side: Int)
}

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

    /// Each time the window reads its numbers again, so this is rare.
    private static let tellsEvery = Duration.seconds(60)
    private static let asksAgainAfter = Duration.seconds(30)
    private static let tries = 3

    /// `isOnAtFirst` holds until somebody uses the switch.
    public init(library: LibraryModel, tagger: any Tagger, settings: UserDefaults, isOnAtFirst: Bool = true,
                mac: @escaping @MainActor () -> MacState) {
        (self.library, self.tagger, self.settings, self.mac) = (library, tagger, settings, mac)
        isOn = settings.object(forKey: Self.setting) as? Bool ?? isOnAtFirst
    }

    /// Looks at pictures until the task is cancelled.
    public func run() async {
        while !Task.isCancelled {
            let pause = await step()
            await tell(now: pause > .seconds(1))
            if pause > .zero { try? await Task.sleep(for: pause) }
        }
        // The next window starts with what this one has found.
        if hasNews { folium.tellOfTags() }
    }

    /// Turns suggestions on or off. The words are kept.
    public func turn(on: Bool) async {
        settings.set(on, forKey: Self.setting)
        isOn = on
        finished = nil
        if !on { state = .off }
        await show()
        await readSuggestions()
    }

    /// Lets the library show suggestions, or not. Reading them takes a moment with many photos.
    private func show() async {
        guard isShown != isOn else { return }
        let (folium, on) = (folium, isOn)
        isShown = on
        await Task.detached { try? folium.showSuggestedTags(on: on) }.value
        // The library is the same, but a search finds something else in it.
        if !library.view.search.isEmpty { await library.reload() }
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
        if let finished, (finished.revision, finished.pictures) == (revision, pictures) || finished.at.duration(to: .now) < Self.asksAgainAfter {
            return .seconds(2)
        }
        let folium = folium
        let visible = library.selection.map { [$0] + library.visibleCaptures } ?? library.visibleCaptures
        let next = await Task.detached { Result { try folium.nextToTag(visible: visible) } }.value
        guard case .success(let picture) = next else { return wait() }
        guard let picture else {
            (state, finished) = (.finished, (revision, pictures, .now))
            await tell(now: true)
            return .seconds(2)
        }
        (state, finished) = (.looking, nil)
        let (sight, side) = await tagger.look(at: picture.jpeg)
        let words: [String]?
        switch sight {
        case .later:
            failures[picture.asset, default: 0] += 1
            // It may be this picture, and the others should not wait for it.
            if failures[picture.asset] == Self.tries { try? folium.putOffTagging(asset: picture.asset) }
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
        let (folium, photos) = (folium, library.selected)
        let found = await Task.detached { (try? folium.suggestedTags(captures: photos.sorted())) ?? [] }.value
        guard photos == library.selected else { return }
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
