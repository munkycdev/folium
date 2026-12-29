import FoliumBindings
import Foundation
import Observation

/// A folder that somebody picked, as macOS tells about it.
public struct FoundFolder: Equatable, Sendable {
    public let path: String
    public let name: String
    /// The same whenever its disk comes back, and another one for every other folder.
    public let identity: String
    /// With this macOS opens the folder again, for reading only.
    public let bookmark: Data

    public init(path: String, name: String, identity: String, bookmark: Data) {
        (self.path, self.name, self.identity, self.bookmark) = (path, name, identity, bookmark)
    }
}

/// What makes a folder this folder. Its path does not, because a disk can come back under another one.
public struct FolderFacts: Sendable {
    /// The number of the disk, if its format has one.
    let volume: String?
    let volumeName: String
    let volumeSize: Int
    /// The number of the folder on its disk. Nil where that can change.
    let number: UInt64?
    /// Where the folder is on its disk. Empty for all of it.
    let below: String

    public init(volume: String?, volumeName: String, volumeSize: Int, number: UInt64?, below: String) {
        (self.volume, self.volumeName, self.volumeSize, self.number, self.below) = (volume, volumeName, volumeSize, number, below)
    }

    public var identity: String {
        let disk = volume.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" } }
            ?? "disk-" + Self.sum("\(volumeName)\n\(volumeSize)")
        if below.isEmpty { return disk }
        return disk + "." + (number.map { "n\($0)" } ?? Self.sum(below))
    }

    /// Short, and the same on every Mac and in every version (FNV-1a).
    private static func sum(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16)
    }
}

/// A folder that Folium has a catalog for.
public struct KnownFolder: Codable, Equatable, Sendable {
    /// Where Folium keeps the catalog, among its own files.
    let place: String
    public internal(set) var name: String
    var identity: String
    var bookmark: Data
    /// Whether it was open once, so that its catalog has to be there.
    var hasCatalog: Bool
    /// What it was before somebody said that it is at a new place. That can have been a mistake.
    var former: [String]?
    /// The place of the folder that this one is not, as somebody said.
    var isNot: String?
}

/// What Folium needs from macOS and from the engine to open such a folder. Checks have their own.
public struct FolderSystem: Sendable {
    /// Lets the person pick a folder. Nil if they did not.
    var pick: @MainActor @Sendable () async -> FoundFolder?
    /// The folder behind a bookmark as it is now, which stays closed. Nil while it is not there.
    var find: @Sendable (Data) -> FoundFolder?
    /// The same, and macOS lets Folium read it until `leave`.
    var enter: @Sendable (Data) -> FoundFolder?
    var leave: @Sendable () -> Void
    var load: @MainActor @Sendable () -> [KnownFolder]
    var save: @MainActor @Sendable ([KnownFolder]) -> Void
    /// Folium's own place for this name.
    var place: @Sendable (String) -> String
    var kept: @Sendable (String) -> KeptWork = { keptWork(place: $0) }
    /// What is left if the catalog there cannot be used.
    var copy: @Sendable (String) -> KeptWork = { keptCopy(place: $0) }
    var renew: @Sendable (String) throws -> Void = { try beginAnew(place: $0) }
    /// Why Folium does not read the folder at this path, if so.
    var refusal: @Sendable (String) -> String? = { folderRefusal(path: $0) }
    var restore: @Sendable (_ copy: String, _ place: String) throws -> Void = { try restoreWork(copy: $0, place: $1) }
    var open: @Sendable (_ place: String, _ name: String, _ path: String?) throws -> Folium = {
        try Folium.ownPhotos(place: $0, name: $1, folder: $2)
    }

    public init(pick: @escaping @MainActor @Sendable () async -> FoundFolder?, find: @escaping @Sendable (Data) -> FoundFolder?,
                enter: @escaping @Sendable (Data) -> FoundFolder?, leave: @escaping @Sendable () -> Void,
                load: @escaping @MainActor @Sendable () -> [KnownFolder], save: @escaping @MainActor @Sendable ([KnownFolder]) -> Void,
                place: @escaping @Sendable (String) -> String) {
        (self.pick, self.find, self.enter, self.leave, self.load, self.save, self.place) = (pick, find, enter, leave, load, save, place)
    }
}

/// The folder of somebody's own photos: which one it is, whether it is there, and what is to be asked about it (ADR 028).
/// Folium guesses nothing here. A folder that is not surely the known one is asked about.
@MainActor
@Observable
public final class OwnFolder {
    public enum Page: Equatable, Sendable {
        /// Nothing was decided yet, for a moment.
        case starting
        /// No folder was ever picked.
        case welcome
        /// The catalog is gone, and there is a copy of it from this time.
        case restore(taken: Date)
        /// The catalog is gone, and so is every copy.
        case lost
        /// Why nothing was opened.
        case refused(String)
        case open
    }

    public enum Seat: Equatable, Sendable {
        case here, away
        /// Something else is where the folder was.
        case other
    }

    /// What Folium does with the folder at the moment.
    public enum Work: Sendable { case nothing, reading, listing }

    /// A picked folder that could be a known one at a new place.
    public struct Question: Equatable, Sendable {
        public let known: String
        public let picked: String
    }

    public private(set) var page = Page.starting
    public private(set) var seat = Seat.away
    public private(set) var folium: Folium?
    /// Why the last folder that was picked is not open.
    public private(set) var remark: String?
    /// The folder that is shown when Folium starts again.
    public private(set) var next: String?
    public private(set) var isBusy = false
    /// What is to be done once there may be something new in the folder.
    @ObservationIgnored public var onChange: @MainActor () -> Void = {}

    private var known: [KnownFolder] = []
    private var current: KnownFolder?
    private var asked: (known: KnownFolder, picked: FoundFolder)?
    private var copy: String?
    private var looked = ContinuousClock.now
    private var saved: ContinuousClock.Instant?
    private var opened = ContinuousClock.now
    /// Not before this. macOS is ejecting the disk.
    private var rests = ContinuousClock.now
    private let system: FolderSystem

    /// Somebody may have changed the folder meanwhile.
    static let often = Duration.seconds(60), seldom = Duration.seconds(600), betweenCopies = Duration.seconds(3600)

    public init(system: FolderSystem) { self.system = system }

    /// One that opens nothing, and says why.
    public init(refusing why: String) {
        system = FolderSystem(pick: { nil }, find: { _ in nil }, enter: { _ in nil }, leave: {}, load: { [] }, save: { _ in }, place: { $0 })
        (page, isRefused) = (.refused(why), true)
    }

    /// Whether this copy of Folium must not open any folder.
    public private(set) var isRefused = false

    public var name: String { current?.name ?? "" }
    public var question: Question? { asked.map { Question(known: $0.known.name, picked: $0.picked.name) } }

    // MARK: Opening

    /// Opens the folder that was open last.
    public func start() async {
        guard !isRefused, folium == nil, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        known = system.load()
        guard let last = known.first else { return page = .welcome }
        await open(last)
    }

    /// Lets the person pick a folder.
    public func choose() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        guard let picked = await system.pick() else { return }
        (remark, asked) = (nil, nil)
        let system = system
        // Before anything is kept about it, and before it takes the place of one that works.
        if let why = await Task.detached(operation: { system.refusal(picked.path) }).value { return remark = why }
        if var same = known.first(where: { $0.identity == picked.identity }) {
            // Whoever picks it once more after a no may have found out that it was a mistake.
            if let other = known.first(where: { $0.place == same.isNot }), await !isThere(other) { return asked = (other, picked) }
            (same.bookmark, same.name) = (picked.bookmark, picked.name)
            return await take(same)
        }
        if let folder = known.first(where: { $0.former?.contains(picked.identity) == true }) { return asked = (folder, picked) }
        for folder in known where await !isThere(folder) { return asked = (folder, picked) }
        await take(new(picked))
    }

    /// Whether the picked folder is the known one at a new place.
    public func answer(isSame: Bool) async {
        guard let (folder, picked) = asked, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        asked = nil
        let taken = known.firstIndex { $0.identity == picked.identity }
        guard isSame else {
            var other = taken.map { known[$0] } ?? new(picked)
            (other.bookmark, other.name, other.isNot) = (picked.bookmark, picked.name, folder.place)
            return await take(other)
        }
        // What was begun for it by mistake stays, and is no folder any more.
        if let taken, known[taken].place != folder.place { known[taken].identity = "" }
        var same = folder
        same.former = (folder.former ?? []).filter { $0 != picked.identity } + [folder.identity]
        (same.identity, same.bookmark, same.name) = (picked.identity, picked.bookmark, picked.name)
        await take(same)
    }

    /// Goes on with the newest copy of the catalog. The copy stays.
    public func restore() async {
        guard let current, let copy, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let (system, place) = (system, system.place(current.place))
        do {
            try await Task.detached { try system.restore(copy, place) }.value
            await open(current)
        } catch {
            page = .refused(error.sentence)
        }
    }

    /// Begins an empty catalog for a folder whose own is lost. What is left of that stays.
    public func startAnew() async {
        guard page == .lost, var current, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let (system, place) = (system, system.place(current.place))
        do {
            try await Task.detached { try system.renew(place) }.value
            current.hasCatalog = true
            await open(current)
        } catch {
            page = .refused(error.sentence)
        }
    }

    private func new(_ picked: FoundFolder) -> KnownFolder {
        // A folder that has moved keeps its place, so another one may have taken this name.
        let taken = Set(known.map(\.place))
        let place = taken.contains(picked.identity)
            ? (2...).lazy.map { "\(picked.identity)-\($0)" }.first { !taken.contains($0) }! : picked.identity
        return KnownFolder(place: place, name: picked.name, identity: picked.identity, bookmark: picked.bookmark, hasCatalog: false)
    }

    private func isThere(_ folder: KnownFolder) async -> Bool {
        let system = system
        return await Task.detached { system.find(folder.bookmark)?.identity == folder.identity }.value
    }

    private func take(_ folder: KnownFolder) async {
        guard page == .open else { return await open(folder) }
        if folder.place == current?.place {
            remember(folder)
            next = nil
            return await sit()
        }
        // Two folders at once would need two of everything.
        remember(folder)
        next = folder.name
    }

    /// Puts it first in the list, which is where the next start looks.
    private func remember(_ folder: KnownFolder) {
        if page != .open || folder.place == current?.place { current = folder }
        known = [folder] + known.filter { $0.place != folder.place }
        system.save(known)
    }

    private func open(_ folder: KnownFolder) async {
        let (system, place) = (system, system.place(folder.place))
        let (kept, found) = await Task.detached { (system.kept(place), system.enter(folder.bookmark)) }.value
        var folder = folder
        let path = found?.identity == folder.identity ? found?.path : nil
        if path == nil { system.leave() }
        if let found, path != nil { (folder.bookmark, folder.name) = (found.bookmark, found.name) }
        let isFirst = !folder.hasCatalog
        current = folder
        if kept == .nothing, !isFirst { return page = .lost }
        if isLost(kept) { return }
        do {
            let name = folder.name
            folium = try await Task.detached { try system.open(place, name, path) }.value
            folder.hasCatalog = true
            remember(folder)
            seat = path != nil ? .here : found == nil ? .away : .other
            (looked, opened, page, self.path) = (.now, .now, .open, path)
        } catch {
            system.leave()
            if case .Damaged? = error as? FoliumError, isLost(await Task.detached { system.copy(place) }.value) { return }
            guard isFirst else { return page = .refused(error.sentence) }
            // A folder that was never open leaves nothing to come back to. The one before it does.
            known.removeAll { $0.place == folder.place }
            system.save(known)
            page = .welcome
            if let other = known.first { await open(other) }
            remark = error.sentence
        }
    }

    /// Shows what is left of a catalog that cannot be used.
    private func isLost(_ kept: KeptWork) -> Bool {
        switch kept {
        case .nothing, .catalog: return false
        case .onlyCopy(let path, let taken): (copy, page) = (path, .restore(taken: Date(timeIntervalSince1970: TimeInterval(taken))))
        case .damaged: page = .lost
        }
        return true
    }

    // MARK: While it is open

    /// Sees whether the folder is there, and looks through it now and then. Call it every few seconds.
    public func tend(_ work: Work, now: ContinuousClock.Instant = .now) async {
        guard page == .open, let folium, !isBusy else { return }
        if seat != .here {
            if now >= rests { await sit() }
        } else if await !Task.detached(operation: { folium.isFolderHere() }).value {
            leave()
        } else if work == .nothing, now - looked >= Self.seldom {
            // A look ends what is being listed or read, and a long video would begin again and again.
            look(now)
        }
        // The first copy waits until there is something in the catalog. Reading can take a day, and stars are given meanwhile.
        if work != .listing, let current, saved.map({ now - $0 >= Self.betweenCopies }) ?? (work == .nothing || now - opened >= Self.betweenCopies) {
            saved = now
            let place = system.place(current.place)
            // If there is no room for a copy, the catalog itself is still there.
            _ = await Task.detached(priority: .utility) { try? folium.saveWork(place: place) }.value
        }
    }

    /// Somebody comes back to Folium, maybe from another program that changed something.
    public func cameToFront(_ work: Work, now: ContinuousClock.Instant = .now) {
        if page == .open, seat == .here, work == .nothing, now - looked >= Self.often { look(now) }
    }

    /// Looks through the folder because the person wants it.
    public func look(_ now: ContinuousClock.Instant = .now) {
        looked = now
        folium?.lookAgain()
        onChange()
    }

    /// Lets go of a disk that is being ejected, which would fail otherwise.
    public func willUnmount(_ volume: String) {
        guard let place = path, place == volume || place.hasPrefix(volume.hasSuffix("/") ? volume : volume + "/") else { return }
        folium?.letGoOfFolder()
        rests = .now + .seconds(10)
        leave()
    }

    private var path: String?

    private func leave() {
        system.leave()
        (seat, path) = (.away, nil)
        onChange()
    }

    /// Goes back to the folder if it is there again.
    private func sit() async {
        guard let folium, var current else { return }
        let (system, bookmark) = (system, current.bookmark)
        let found = await Task.detached { system.enter(bookmark) }.value
        guard let found else { return seat = .away }
        guard found.identity == current.identity else {
            system.leave()
            return seat = .other
        }
        do {
            try await Task.detached { try folium.folderIsAt(path: found.path) }.value
        } catch {
            system.leave()
            (seat, remark) = (.away, error.sentence)
            return
        }
        if current.bookmark != found.bookmark {
            current.bookmark = found.bookmark
            // The one that comes next stays first.
            known = known.map { $0.place == current.place ? current : $0 }
            self.current = current
            system.save(known)
        }
        (seat, path, remark) = (.here, found.path, nil)
        look()
    }
}
