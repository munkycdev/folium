import FoliumBindings
import Foundation
import Observation

/// Drives the albums in the sidebar, Explore, and the editor of a Smart Album.
/// Everything here is about what is shown together. No file is involved.
@MainActor
@Observable
public final class AlbumsModel {
    /// The Smart Album that is being written.
    public struct Editing {
        /// Nil for a new one.
        public let album: Int64?
        public var name: String
        public var draft: RuleDraft
        /// The suggestion it came from.
        var discovery: String?
        /// What the draft finds now, or nil while that is unknown.
        public fileprivate(set) var count: PhotoCount?
        /// Why the draft cannot be used yet.
        public fileprivate(set) var problem: String?
    }

    public private(set) var albums: [AlbumInfo] = []
    public private(set) var putAway: [AlbumInfo] = []
    public private(set) var counts: [Int64: PhotoCount] = [:]
    /// The latest picture of each album.
    public private(set) var albumCovers: [Int64: Data] = [:]
    /// Nil until Explore was asked for the first time.
    public private(set) var discoveries: [DiscoveryInfo]?
    /// The first few pictures of each suggestion.
    public private(set) var covers: [String: [Data]] = [:]
    /// The photo of the first cover, for showing it large.
    public private(set) var firstCovers: [String: Int64] = [:]
    public private(set) var choices = RuleChoices(cameras: [], lenses: [], keywords: [], sources: [])
    /// What went wrong last. It stays until something works, or until it was read.
    public private(set) var message: String? {
        didSet { if let message { notice = Notice(message, isTrouble: true) } }
    }
    /// What was done last.
    public private(set) var notice: Notice?
    public var editing: Editing?

    public let folium: Folium
    /// The ways back, also from what was said about photos.
    public let changes: ChangeLog
    let today: () -> DayOfYear
    /// The state of the catalog that the albums were read from.
    public private(set) var revision: UInt64?
    private var explored: UInt64?

    public init(folium: Folium, today: @escaping () -> DayOfYear = AlbumsModel.thisDay,
                changes: ChangeLog? = nil) {
        self.changes = changes ?? ChangeLog()
        self.folium = folium
        self.today = today
    }

    public nonisolated static func thisDay() -> DayOfYear {
        let now = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: .now)
        return DayOfYear(month: UInt8(now.month ?? 1), day: UInt8(now.day ?? 1))
    }

    public func album(_ id: Int64) -> AlbumInfo? {
        (albums + putAway).first { $0.id == id }
    }

    public func dismissMessage() { message = nil }

    // MARK: Reading

    /// Reads the albums again if anything in the catalog has changed.
    public func refresh() async {
        let now = folium.libraryRevision()
        guard now != revision else { return }
        revision = now
        // A new camera or keyword can be chosen as soon as it is here.
        readChoices()
        let folium = folium
        let result = await Task.detached {
            Result {
                let albums = try folium.albums()
                var counts: [Int64: PhotoCount] = [:]
                // An album whose rule cannot be read has no count, and says why when opened.
                var covers: [Int64: Data] = [:]
                for album in albums where !album.putAway {
                    counts[album.id] = try? folium.albumCount(id: album.id)
                    let first = try? folium.libraryPageInOrder(filter: LibraryFilter(album: album.id),
                                                               order: .newest, skip: 0, limit: 1).first
                    covers[album.id] = first.flatMap { try? folium.thumbnail(capture: $0.capture) }
                }
                return (albums, counts, covers)
            }
        }.value
        // A later question may have been answered first.
        guard now == revision else { return }
        switch result {
        case .success((let all, let counts, let covers)):
            albumCovers = covers
            (albums, putAway) = (all.filter { !$0.putAway }, all.filter(\.putAway))
            self.counts = counts
        case .failure(let error): message = error.sentence
        }
    }

    /// Works out the suggestions again if anything has changed.
    public func explore() async {
        let now = folium.libraryRevision()
        guard discoveries == nil || now != explored else { return }
        explored = now
        readChoices()
        let (folium, day) = (folium, today())
        let result = await Task.detached {
            Result {
                let found = try folium.discoveries(today: day)
                var covers: [String: [Data]] = [:]
                var firsts: [String: Int64] = [:]
                for discovery in found {
                    let filter = LibraryFilter(rule: discovery.rule)
                    guard let first = try folium.libraryDays(filter: filter).first else { continue }
                    let photos = try folium.libraryPage(filter: filter, day: first.day, skip: 0, limit: 200)
                    // Spread over the photos, so that a series does not fill the cover.
                    let step = max(1, photos.count / 4)
                    let some = stride(from: 0, to: photos.count, by: step).prefix(4)
                    firsts[discovery.key] = photos.first?.capture
                    covers[discovery.key] = try some.compactMap {
                        try folium.thumbnail(capture: photos[$0].capture)
                    }
                }
                return (found, covers, firsts)
            }
        }.value
        guard now == explored else { return }
        switch result {
        case .success((let found, let covers, let firsts)):
            (discoveries, self.covers, firstCovers) = (found, covers, firsts)
        case .failure(let error): message = error.sentence
        }
    }

    /// Why a photo is in a Smart Album or not.
    public func belonging(of capture: Int64, in album: Int64) -> Belonging? {
        try? folium.belonging(id: album, capture: capture)
    }

    /// The rule of a Smart Album, and how many photos it finds without what was said by hand.
    public func rule(of album: AlbumInfo) async -> (SmartRule?, Int?) {
        guard album.smart else { return (nil, nil) }
        readChoices()
        let folium = folium
        return await Task.detached {
            guard let rule = try? folium.albumRule(id: album.id) else { return (nil, nil) }
            return (rule, (try? folium.ruleCount(rule: rule)).map { Int($0.photos) })
        }.value
    }

    // MARK: Albums

    /// Makes an album, and returns it.
    @discardableResult
    public func createAlbum(_ name: String, with captures: [Int64] = []) async -> Int64? {
        var made: Int64?
        await change("Album saved") {
            let id = try $0.createAlbum(name: name, captures: captures)
            made = id
            return Self.puttingAway(id, "Undo New Album")
        }
        return made
    }

    /// Makes a Smart Album that holds what a rule finds, and returns it.
    @discardableResult
    public func createSmartAlbum(_ name: String, rule: SmartRule) async -> Int64? {
        var made: Int64?
        await change("Smart Album saved") {
            let id = try $0.createSmartAlbum(name: name, rule: rule, discovery: nil)
            made = id
            return Self.puttingAway(id, "Undo New Smart Album")
        }
        return made
    }

    public func changeName(of album: AlbumInfo, to name: String) async {
        await change("Renamed to “\(name)”") {
            try $0.renameAlbum(id: album.id, name: name)
            return Change(title: "Undo Rename", isAboutAlbums: true) {
                try $0.renameAlbum(id: album.id, name: album.name)
            }
        }
    }

    /// The way back from a new album. It leaves the sidebar, and can still be brought back.
    private nonisolated static func puttingAway(_ id: Int64, _ title: String) -> Change {
        Change(title: title, isAboutAlbums: true) { try $0.putAlbumAway(id: id, away: true) }
    }

    /// Takes an album out of the sidebar. It stays as it is and can come back.
    public func putAway(_ album: AlbumInfo) async {
        await change("Put “\(album.name)” away. Its photos stay in the library.") {
            try $0.putAlbumAway(id: album.id, away: true)
            return Change(title: "Bring Back “\(album.name)”", isAboutAlbums: true) {
                try $0.putAlbumAway(id: album.id, away: false)
            }
        }
    }

    public func bringBack(_ album: AlbumInfo) async {
        await change("“\(album.name)” is back") {
            try $0.putAlbumAway(id: album.id, away: false)
            return Self.puttingAway(album.id, "Undo Bring Back")
        }
    }

    /// Says something about photos in an album. It can be undone.
    public func choose(_ choice: AlbumChoice, for captures: [Int64], in album: AlbumInfo) async {
        let choices = captures.map { PhotoChoice(capture: $0, choice: choice) }
        do {
            let before = try folium.chooseForAlbum(id: album.id, choices: choices)
            if choice == .include, before.allSatisfy({ $0.choice == .include }) {
                // Nothing has changed, so there is nothing to take back.
                message = nil
                notice = Notice("Already in \(album.name)")
                return
            }
            let title = switch (choice, album.smart) {
            case (.include, _): "Undo Add to “\(album.name)”"
            case (.unsaid, true): "Undo Follow Rule"
            default: "Undo Take Out of “\(album.name)”"
            }
            let change = Change(title: title, isAboutAlbums: true) {
                _ = try $0.chooseForAlbum(id: album.id, choices: before)
            }
            changes.add(change)
            message = nil
            notice = Notice(choice == .include ? "Added to \(album.name)"
                                : "Changed “\(album.name)”. The photos stay in the library.", change: change.id)
        } catch {
            message = error.sentence
        }
        await refresh()
    }

    /// Takes a change to an album back.
    func takeBack(_ change: Change) async {
        do {
            try change.run(folium)
            message = nil
            notice = Notice("Taken back")
        } catch {
            changes.putBack(change)
            message = error.sentence
        }
        await refresh()
    }

    private func change(_ text: String, _ command: (Folium) throws -> Change) async {
        do {
            let change = try command(folium)
            changes.add(change)
            message = nil
            notice = Notice(text, change: change.id)
        } catch {
            message = error.sentence
        }
        await refresh()
    }

    // MARK: Suggestions

    /// Keeps a suggestion as a Smart Album with exactly its rule.
    @discardableResult
    public func save(_ discovery: DiscoveryInfo) async -> Int64? {
        var made: Int64?
        await change("Smart Album saved") {
            let id = try $0.createSmartAlbum(name: discovery.title, rule: discovery.rule, discovery: discovery.key)
            made = id
            return Self.puttingAway(id, "Undo New Smart Album")
        }
        await explore()
        return made
    }

    public func dismiss(_ discovery: DiscoveryInfo) async {
        let (key, photos) = (discovery.key, discovery.photos)
        await change("Not suggested again") {
            try $0.dismissDiscovery(key: key, photos: photos, dismissed: true)
            return Change(title: "Undo Dismiss", isAboutAlbums: true) {
                try $0.dismissDiscovery(key: key, photos: photos, dismissed: false)
            }
        }
        await explore()
    }

    // MARK: Editor

    /// Opens the editor for a new Smart Album.
    public func startEditing() {
        readChoices()
        let first = RuleCriterion.starting(choices.cameras.isEmpty ? .kind : .camera, with: choices)
        editing = Editing(album: nil, name: "", draft: .group(.allOf, [.condition(first)]))
    }

    /// Opens the editor with a rule that was found another way, such as with filters.
    public func startEditing(rule: SmartRule, name: String) {
        readChoices()
        editing = Editing(album: nil, name: name, draft: RuleDraft(editing: rule))
    }

    /// Opens the editor for the rule of a Smart Album.
    public func startEditing(_ album: AlbumInfo) {
        readChoices()
        do {
            guard let rule = try folium.albumRule(id: album.id) else { return }
            editing = Editing(album: album.id, name: album.name, draft: RuleDraft(editing: rule))
        } catch {
            message = error.sentence
        }
    }

    /// Opens the editor with the rule of a suggestion.
    public func startEditing(_ discovery: DiscoveryInfo) {
        readChoices()
        let draft = RuleDraft(editing: discovery.rule)
        editing = Editing(album: nil, name: discovery.title, draft: draft, discovery: discovery.key)
    }

    private func readChoices() {
        if let known = try? folium.ruleChoices() { choices = known }
    }

    /// Finds out how many photos the draft would find.
    public func countDraft() async {
        guard let rule = editing?.draft.rule else { return }
        let folium = folium
        let result = await Task.detached { Result { try folium.ruleCount(rule: rule) } }.value
        guard editing?.draft.rule == rule else { return }
        switch result {
        case .success(let count):
            editing?.count = count
            editing?.problem = nil
        case .failure(let error):
            editing?.count = nil
            editing?.problem = error.sentence
        }
    }

    private func record(_ change: Change?) {
        changes.add(change)
        notice = Notice("Smart Album saved", change: change?.id)
    }

    /// Keeps what was written and closes the editor. If it cannot be kept, the
    /// editor stays open and says why.
    @discardableResult
    public func saveDraft() async -> Int64? {
        guard let draft = editing else { return nil }
        do {
            let rule = draft.draft.rule
            var album = draft.album
            if let id = album {
                let before = try folium.albumRule(id: id)
                let name = try folium.albums().first { $0.id == id }?.name ?? draft.name
                try folium.changeSmartAlbum(id: id, name: draft.name, rule: rule)
                record(before.map { before in
                    Change(title: "Undo Change to “\(name)”", isAboutAlbums: true) {
                        try $0.changeSmartAlbum(id: id, name: name, rule: before)
                    }
                })
            } else {
                let id = try folium.createSmartAlbum(name: draft.name, rule: rule, discovery: draft.discovery)
                album = id
                record(Self.puttingAway(id, "Undo New Smart Album"))
            }
            editing = nil
            await refresh()
            return album
        } catch {
            editing?.problem = error.sentence
            return nil
        }
    }
}
