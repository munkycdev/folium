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
    /// Where it was when Folium last saw it.
    var path: String?
    /// What it was before somebody said that it is at a new place. That can have been a mistake.
    var former: [Former]?
    /// The place of the folder that this one is not, as somebody said.
    var isNot: String?

    struct Former: Codable, Equatable, Sendable {
        let identity: String
        let name: String
        let bookmark: Data
    }

    func was(_ folder: FoundFolder) -> Bool { former?.contains { $0.identity == folder.identity } == true }
}

/// macOS did not show its dialog, so nobody answered.
public struct NoDialog: Error { public init() {} }

/// What Folium needs from macOS and from the engine to open such a folder. Checks have their own.
public struct FolderSystem: Sendable {
    /// Lets the person pick a folder. Nil if they did not. It throws if macOS never asked them.
    var pick: @MainActor @Sendable () async throws -> FoundFolder?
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

    public init(pick: @escaping @MainActor @Sendable () async throws -> FoundFolder?, find: @escaping @Sendable (Data) -> FoundFolder?,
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
    /// Whether the folder is there and Folium cannot open it, as `remark` says.
    public private(set) var isClosed = false
    /// The folder that is shown when Folium starts again.
    public private(set) var next: String?
    public private(set) var isBusy = false
    /// What is to be done once there may be something new in the folder.
    @ObservationIgnored public var onChange: @MainActor () -> Void = {}

    private var known: [KnownFolder] = []
    private var current: KnownFolder?
    private var asked: (known: KnownFolder, picked: FoundFolder, name: String)?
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

    /// Where the folders with photos are that Folium was ever given, and where each was before, in case macOS can't say it now.
    public var photoFolders: [String] {
        known.flatMap { folder in [folder.path] + ([folder.bookmark] + (folder.former ?? []).map(\.bookmark)).map { system.find($0)?.path } }.compactMap(\.self)
    }

    /// Whether this copy of Folium must not open any folder.
    public private(set) var isRefused = false

    /// Whether another Folium has the catalog. Another folder is no help then.
    public var isSecond: Bool {
        guard case .refused(let why) = page else { return false }
        return why.hasPrefix("Folium is open already")
    }

    public var name: String { current?.name ?? "" }
    public var question: Question? { asked.map { Question(known: $0.name, picked: $0.picked.name) } }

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
        let answer: FoundFolder?
        do { answer = try await system.pick() } catch { return remark = "macOS did not show its window for picking a folder. Try again." }
        guard let picked = answer else { return }
        (remark, asked) = (nil, nil)
        let system = system
        // Before anything is kept about it, and before it takes the place of one that works.
        if let why = await Task.detached(operation: { system.refusal(picked.path) }).value { return remark = why }
        if var same = known.first(where: { $0.identity == picked.identity }) {
            // Whoever picks it once more after an answer may have found out that it was a mistake.
            if let was = same.former?.last { return asked = (same, picked, was.name) }
            if let other = known.first(where: { $0.place == same.isNot && !$0.identity.isEmpty }), await !isThere(other) {
                return asked = (other, picked, other.name)
            }
            (same.bookmark, same.name) = (picked.bookmark, picked.name)
            return await take(same)
        }
        if let folder = known.first(where: { $0.was(picked) && !$0.identity.isEmpty }) { return asked = (folder, picked, folder.name) }
        for folder in known where !folder.identity.isEmpty {
            if await !isThere(folder) { return asked = (folder, picked, folder.name) }
        }
        await take(new(picked))
    }

    /// Whether the picked folder is the known one at a new place.
    public func answer(isSame: Bool) async {
        guard let (folder, picked, _) = asked, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        asked = nil
        let taken = known.firstIndex { $0.identity == picked.identity && $0.place != folder.place }
        if isSame {
            var same = folder
            if folder.identity != picked.identity {
                // One that has a catalog already gives up its name and keeps the catalog, for the case that this is a mistake.
                if let taken {
                    known[taken].former = [.init(identity: picked.identity, name: known[taken].name, bookmark: known[taken].bookmark)]
                    known[taken].identity = ""
                }
                same.former = (folder.former ?? []).filter { $0.identity != picked.identity }
                    + [.init(identity: folder.identity, name: folder.name, bookmark: folder.bookmark)]
            } else {
                // Said twice, so nobody asks a third time.
                same.former = nil
            }
            (same.identity, same.bookmark, same.name) = (picked.identity, picked.bookmark, picked.name)
            return await take(same)
        }
        if folder.identity == picked.identity { takeBack(folder) }
        let own = known.firstIndex { $0.identity == picked.identity } ?? known.firstIndex { $0.identity.isEmpty && $0.was(picked) }
        var other = own.map { known[$0] } ?? new(picked)
        (other.identity, other.bookmark, other.name) = (picked.identity, picked.bookmark, picked.name)
        (other.former, other.isNot) = (nil, folder.place)
        await take(other)
    }

    /// This folder is not at the place where somebody said it was. It is where it was before.
    private func takeBack(_ folder: KnownFolder) {
        guard var former = folder.former, let was = former.popLast() else { return }
        var back = folder
        (back.identity, back.name, back.bookmark, back.former) = (was.identity, was.name, was.bookmark, former.isEmpty ? nil : former)
        known = known.map { $0.place == back.place ? back : $0 }
        guard current?.place == back.place else { return }
        current = back
        // What is open now belongs to the other one.
        if page == .open {
            folium?.letGoOfFolder()
            leave()
        }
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
        return KnownFolder(place: place, name: picked.name, identity: picked.identity, bookmark: picked.bookmark, hasCatalog: false, path: picked.path)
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
        if let found, path != nil { (folder.bookmark, folder.name, folder.path) = (found.bookmark, found.name, found.path) }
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
            let (place, shared) = (system.place(current.place), system.place(SharesSystem.name))
            // If there is no room for a copy, the catalog itself is still there.
            _ = await Task.detached(priority: .utility) {
                let space = LibraryModel.freeSpace(), free = space == 0 ? nil : space
                _ = try? folium.saveSharedAlbums(place: shared, free: free)
                return try? folium.saveWork(place: place, free: free)
            }.value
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
        guard let found else { return (seat, isClosed) = (.away, false) }
        guard found.identity == current.identity else {
            system.leave()
            return seat = .other
        }
        do {
            try await Task.detached { try folium.folderIsAt(path: found.path) }.value
        } catch {
            system.leave()
            (seat, remark, isClosed) = (.away, error.sentence, true)
            return
        }
        if current.bookmark != found.bookmark {
            current.bookmark = found.bookmark
            // The one that comes next stays first.
            known = known.map { $0.place == current.place ? current : $0 }
            self.current = current
            system.save(known)
        }
        (seat, path, remark, isClosed) = (.here, found.path, nil, false)
        look()
    }
}
