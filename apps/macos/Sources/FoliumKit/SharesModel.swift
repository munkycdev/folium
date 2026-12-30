import FoliumBindings
import Foundation
import Observation

/// An album that somebody is about to share (ADR 030). Until it is approved it is nowhere but here.
public struct ShareDraft: Sendable {
    public struct Item: Identifiable, Sendable {
        public enum Picture: Equatable, Sendable {
            case waiting
            case made(MadeForGuests)
            /// The original is needed, and its drive is away. That can change.
            case away
            case impossible
        }

        /// The photo in the library.
        public let id: Int64
        /// Whether guests should get it.
        public internal(set) var isIn: Bool
        public internal(set) var picture = Picture.waiting
    }

    public var title: String
    public var introduction = ""
    public internal(set) var items: [Item]
    /// The album or Smart Album that it is made from, if it is one.
    public let album: Int64?
    /// How many videos were left out.
    public internal(set) var videos = 0
    /// Somebody's choice for the top. Without one it is the first photo.
    var chosenCover: Int64?

    public var approved: [Item] { items.filter(\.isIn) }
    /// The photo at the top of the album.
    public var cover: Int64? { approved.contains { $0.id == chosenCover } ? chosenCover : approved.first?.id }
    /// How many pictures of the chosen photos guests could get now.
    public var ready: Int { approved.count { if case .made = $0.picture { true } else { false } } }

    /// What still keeps it from being looked at as a whole.
    public var obstacle: String? {
        let some = approved
        if items.isEmpty { return "Albums for guests show photos only. There is none here." }
        if some.isEmpty { return "Choose at least one photo." }
        if some.count > SharesModel.most { return "An album holds at most \(SharesModel.most.formatted()) photos." }
        let away = some.count { $0.picture == .away }
        if away > 0 { return "\(counted(away, "photo")) can't be read while the drive is away. Connect it, or leave \(away == 1 ? "it" : "them") out." }
        if some.contains(where: { $0.picture == .impossible }) { return "The marked photos can't be read. Leave them out." }
        if ready < some.count { return "Making pictures: \(ready.formatted()) of \(some.count.formatted())" }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "The album needs a title." }
        return nil
    }

    /// As guests would see it.
    public var guestAlbum: GuestAlbum {
        let some = approved
        return GuestAlbum(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                          introduction: introduction.trimmingCharacters(in: .whitespacesAndNewlines),
                          cover: some.firstIndex { $0.id == cover } ?? 0,
                          photos: some.compactMap { if case .made(let made) = $0.picture { made.photo } else { nil } })
    }
}

/// What guests see of an album, before or after it was approved.
public struct GuestAlbum: Equatable, Sendable {
    public let title: String
    public let introduction: String
    public let cover: Int
    public let photos: [GuestPhoto]

    public var top: GuestPhoto? { photos.indices.contains(cover) ? photos[cover] : photos.first }
}

/// The two pictures that the app draws of a photo for guests, as JPEG in sRGB.
public struct GuestDrawing: Sendable {
    let small, large: Data
    public init(small: Data, large: Data) { (self.small, self.large) = (small, large) }
}

/// Drives the page of the shared albums: what guests can see, and what is on its way there.
@MainActor
@Observable
public final class SharesModel {
    /// An album holds no more photos.
    public nonisolated static let most = 1000

    /// Whether this Folium has shared albums at all.
    public let canShare: Bool
    public private(set) var albums: [SharedAlbumInfo] = []
    /// Why nothing is sent although something waits.
    public private(set) var trouble: SendingTrouble?
    /// The album on the page. Nil for the newest.
    public var chosen: Int64?
    public var draft: ShareDraft?
    public private(set) var notice: Notice?
    /// Something asked for is being done or sent.
    public private(set) var isBusy = false
    public private(set) var isMaking = false
    /// Guests can still get in although that was taken back, and somebody wants to quit.
    public var asksBeforeQuit = false
    /// Somebody has read that and quits all the same.
    public var quitsAnyway = false

    public let folium: Folium
    private let draw: @Sendable (_ image: Data, _ isInside: Bool) -> GuestDrawing?
    private let now: @Sendable () -> Int64
    private var nap: Task<Void, Never>?
    private var asked = 0

    public init(folium: Folium, now: @escaping @Sendable () -> Int64 = { Int64(Date.now.timeIntervalSince1970) },
                draw: @escaping @Sendable (_ image: Data, _ isInside: Bool) -> GuestDrawing?) {
        (self.folium, self.now, self.draw) = (folium, now, draw)
        canShare = folium.canShare()
    }

    public var shown: SharedAlbumInfo? { album(chosen) ?? albums.first }
    public func album(_ id: Int64?) -> SharedAlbumInfo? { albums.first { $0.id == id } }

    // MARK: Choosing

    /// Begins with the selected photos. In an album it begins with all of it, unless several are selected.
    /// Returns whether there is something to share.
    public func begin(from library: LibraryModel, named name: String?) async -> Bool {
        let (folium, view, selected) = (folium, library.view, library.selected)
        var album: Int64?
        if case .album(let id, undecided: false) = view.scope { album = id }
        guard album != nil || !selected.isEmpty else {
            notice = Notice("Select the photos that you want to share, or open an album.")
            return false
        }
        let offers = album != nil
        let found = await Task.detached {
            Result {
                offers ? try folium.libraryCaptures(filter: view.filter, order: view.order, skip: 0, limit: UInt32(Self.most + 1))
                    : try folium.libraryArranged(filter: view.filter, order: view.order, captures: Array(selected))
            }
        }.value
        switch found {
        case .failure(let error):
            notice = Notice(error.sentence, isTrouble: true)
            return false
        case .success(let photos):
            guard !photos.isEmpty else {
                notice = Notice("There is no photo here to share.")
                return false
            }
            let isPart = offers && selected.count > 1
            draft = ShareDraft(title: name ?? "", items: photos.map { .init(id: $0, isIn: !isPart || selected.contains($0)) }, album: album)
            return true
        }
    }

    public func toggle(_ photo: Int64) {
        guard let index = draft?.items.firstIndex(where: { $0.id == photo }) else { return }
        draft?.items[index].isIn.toggle()
        nap?.cancel()
    }

    public func chooseAll(_ areIn: Bool) {
        for index in draft?.items.indices ?? 0..<0 { draft?.items[index].isIn = areIn }
        nap?.cancel()
    }

    /// Puts a photo at the top. It is then in the album as well.
    public func makeCover(_ photo: Int64) {
        guard let index = draft?.items.firstIndex(where: { $0.id == photo }) else { return }
        draft?.items[index].isIn = true
        draft?.chosenCover = photo
    }

    // MARK: Pictures

    /// Makes the pictures of the chosen photos, one after the other, until the task is cancelled. What needs a drive that is
    /// away is tried again.
    public func makePictures() async {
        defer { isMaking = false }
        var tries = 0
        while !Task.isCancelled, let draft {
            guard let next = draft.approved.first(where: { $0.picture == .waiting }) else {
                isMaking = false
                try? await Task.sleep(for: .milliseconds(200))
                tries += 1
                // The drive may be back.
                if tries % 10 == 0, let items = self.draft?.items.indices {
                    for index in items where self.draft?.items[index].picture == .away { self.draft?.items[index].picture = .waiting }
                }
                continue
            }
            isMaking = true
            let (folium, draw, photo) = (folium, draw, next.id)
            let made = await Task.detached { Self.make(photo, folium, draw) }.value
            guard let index = self.draft?.items.firstIndex(where: { $0.id == photo }) else { continue }
            if let made { self.draft?.items[index].picture = made } else {
                self.draft?.items.remove(at: index)
                self.draft?.videos += 1
            }
        }
    }

    /// Nil for a video.
    private nonisolated static func make(_ photo: Int64, _ folium: Folium,
                                         _ draw: (Data, Bool) -> GuestDrawing?) -> ShareDraft.Item.Picture? {
        do {
            switch try folium.guestSource(capture: photo) {
            case .made(let made): return .made(made)
            case .image(let source, let image, let isInside):
                guard let drawn = draw(image, isInside) else { return .impossible }
                return .made(try folium.keepForGuests(source: source, small: drawn.small, large: drawn.large))
            case .noDrive: return .away
            case .video: return nil
            case .unreadable: return .impossible
            }
        } catch { return .impossible }
    }

    /// A picture exactly as guests get it.
    public nonisolated func guestPicture(_ name: String) async -> Data? {
        let folium = folium
        return await Task.detached { (try? folium.guestPicture(name: name)) ?? nil }.value
    }

    // MARK: Approving and taking back

    /// Approves exactly what is in the draft, and makes a code for it.
    public func publish() async {
        guard let draft, draft.obstacle == nil else { return }
        let photos = draft.approved.compactMap { item -> ApprovedPhoto? in
            if case .made(let made) = item.picture { ApprovedPhoto(capture: item.id, made: made.id) } else { nil }
        }
        let cover = draft.approved.firstIndex { $0.id == draft.cover } ?? 0
        let album = ApprovedAlbum(title: draft.title, introduction: draft.introduction, photos: photos, cover: UInt32(cover), album: draft.album)
        if let id = await ask({ folium in
            let id = try folium.approveAlbum(shared: nil, album: album)
            _ = try folium.inviteGuests(shared: id, chance: Self.chance())
            return id
        }) {
            (chosen, self.draft) = (id, nil)
        }
    }

    /// Approves once more what a closed album showed, with a new code.
    public func publishAgain(_ album: Int64) async {
        await ask { folium in
            try folium.approveAlbumAgain(shared: album)
            _ = try folium.inviteGuests(shared: album, chance: Self.chance())
        }
    }

    public func makeCode(_ album: Int64) async { await ask { _ = try $0.inviteGuests(shared: album, chance: Self.chance()) } }
    public func revoke(_ code: Int64) async { await ask { try $0.revokeCode(code: code) } }
    public func close(_ album: Int64) async { await ask { try $0.closeSharedAlbum(shared: album) } }

    /// Holds back what guests have not seen yet.
    public func stop(_ album: Int64) async {
        if await ask({ try $0.stopSharing(shared: album) }) == false {
            notice = Notice("It was too late to stop it. You can close the album.", isTrouble: true)
        }
    }

    /// Erases the title and the introduction on this Mac. No picture goes with them.
    public func eraseWords(_ album: Int64) async {
        let now = now()
        if await ask({ try $0.eraseWords(shared: album, now: now) }) != nil {
            notice = Notice("The title and the introduction are erased on this Mac.")
        }
    }

    public func tryAgain() async { await ask { $0.lookAtSiteAgain() } }

    /// Says that a code or its link can be pasted now.
    public func saysCopied(_ what: String) { notice = Notice("\(what) copied.") }

    /// Nobody may foresee a code. The generator of the system is made for that.
    private nonisolated static func chance() -> Data {
        var system = SystemRandomNumberGenerator()
        return Data((0..<64).map { _ in UInt8.random(in: .min ... .max, using: &system) })
    }

    /// Does something away from the window, and then lets the sending go on at once.
    @discardableResult
    private func ask<Answer: Sendable>(_ run: @escaping @Sendable (Folium) throws -> Answer) async -> Answer? {
        asked += 1
        isBusy = true
        let folium = folium
        let result = await Task.detached { Result { try run(folium) } }.value
        await refresh()
        nap?.cancel()
        switch result {
        case .success(let answer): return answer
        case .failure(let error):
            notice = Notice(error.sentence, isTrouble: true)
            return nil
        }
    }

    // MARK: Sending

    public func refresh() async {
        guard canShare else { return }
        let (folium, now) = (folium, now())
        let (found, trouble) = await Task.detached { (Result { try folium.sharedAlbums(now: now) }, folium.sendingTrouble()) }.value
        switch found {
        case .success(let albums): if albums != self.albums { self.albums = albums }
        case .failure(let error): notice = Notice(error.sentence, isTrouble: true)
        }
        if trouble != self.trouble { self.trouble = trouble }
    }

    /// Sends what waits, as long as the window is there.
    public func keepSending() async {
        guard canShare else { return }
        while !Task.isCancelled {
            let (mine, folium) = (asked, folium)
            let sent = await Task.detached { Result { try folium.sendShared() } }.value
            await refresh()
            if case .success(.goesOn) = sent { continue }
            // Something may have been asked for meanwhile.
            guard mine == asked else { continue }
            isBusy = false
            let isWaiting = if case .success(.nothing) = sent { false } else { true }
            await rest(isWaiting ? .seconds(5) : isChanging ? .seconds(1) : .seconds(60))
        }
    }

    private func rest(_ time: Duration) async {
        let nap = Task { _ = try? await Task.sleep(for: time) }
        self.nap = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
    }

    /// The site has confirmed something, and it takes some seconds until that is true everywhere.
    private var isChanging: Bool {
        albums.contains { $0.state == .closing || $0.state == .stopping || $0.codes.contains { $0.state == .takingBack } }
    }

    /// Whether Folium can quit without leaving guests in. If not, it says so first.
    public func mayQuit() -> Bool {
        guard canShare, !quitsAnyway, (try? folium.canGuestsStillGetIn(now: now())) == true else { return true }
        asksBeforeQuit = true
        return false
    }
}
