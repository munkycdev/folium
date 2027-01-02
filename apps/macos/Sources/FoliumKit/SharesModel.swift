import FoliumBindings
import Foundation
import Observation

/// An album that somebody is about to share (ADR 030). Until it is approved it is nowhere but here.
public struct ShareDraft: Sendable {
    let id = UUID()
    public struct Item: Identifiable, Sendable {
        public enum Picture: Equatable, Sendable {
            case waiting
            case made(MadeForGuests)
            /// The original is needed, and its drive is away. That can change.
            case away
            /// The version that was chosen for it has no picture and gets none now, and the original would show what was
            /// edited away. It says why.
            case undeveloped(String)
            /// It could not be kept, such as on a full disk. It says why.
            case failed(String)
            case impossible

            /// Whether that can change by itself.
            var canChange: Bool {
                switch self {
                case .away, .undeveloped, .failed: true
                case .waiting, .made, .impossible: false
                }
            }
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
    /// How many photos there are in all, if they are more than an album holds. Only the first are offered then.
    public internal(set) var all: Int?
    /// What it began with. Whoever comes back to the same photos finds the choices again.
    var offer = Offer(photos: [], chosen: [], album: nil)

    struct Offer: Equatable, Sendable {
        let photos: [Int64]
        let chosen: Set<Int64>
        let album: Int64?
    }
    /// Somebody's choice for the top. Without one it is the first photo.
    var chosenCover: Int64?
    /// How many photos an album holds.
    var most = SharesModel.most

    public var approved: [Item] { items.filter(\.isIn) }
    /// The photo at the top of the album.
    public var cover: Int64? { approved.contains { $0.id == chosenCover } ? chosenCover : approved.first?.id }
    /// How many pictures of the chosen photos guests could get now.
    public var ready: Int { approved.count { if case .made = $0.picture { true } else { false } } }

    /// What still keeps it from being looked at as a whole.
    public var obstacle: String? {
        let some = approved
        let isNamed = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isNamed, let why = whyNotTheseWords(title: title, introduction: introduction) { return why }
        if items.isEmpty { return "Albums for guests show photos only. There is none here." }
        if some.isEmpty { return "Choose at least one photo." }
        if some.count > most { return "An album holds at most \(most.formatted()) photos." }
        let away = some.count { $0.picture == .away }
        if away > 0 { return "\(counted(away, "photo")) can't be read while the drive is away. Connect it, or leave \(away == 1 ? "it" : "them") out." }
        if some.contains(where: { $0.picture == .impossible }) { return "The marked photos can't be read. Leave them out." }
        for item in some {
            if case .undeveloped(let why) = item.picture { return "The marked photo has an edit without a picture. \(why) Leave it out, or choose another version." }
            if case .failed(let why) = item.picture { return "A picture for guests can't be kept. \(why)" }
        }
        if ready < some.count { return "Making pictures: \(ready.formatted()) of \(some.count.formatted())" }
        if !isNamed { return "The album needs a title." }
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

    /// Whether this Folium has shared albums that can be used now.
    public private(set) var canShare: Bool
    /// What there is of the shared albums of somebody's own. Nil in a synthetic library, and before Folium has looked.
    public private(set) var kept: SharesKept?
    /// The key that the site has to know. It is asked for when something is not sent.
    public private(set) var key: SiteKey?
    /// They were restored, and somebody should look through what guests can see.
    public private(set) var needsReview = false
    /// The site was not asked since they were restored or begun anew, so guests may see albums that are not here.
    public private(set) var isUnsure = false
    /// The site has something of another Mac, which can be neither shown nor closed here.
    public private(set) var hasOthers = false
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
    /// Develops a version that has no picture yet.
    private let edit: EditModel?
    private let most: Int
    private let draw: @Sendable (_ image: Data, _ isInside: Bool) -> GuestDrawing?
    private let now: @Sendable () -> Int64
    /// Where the albums of somebody's own are. Nil in a synthetic library.
    private let system: SharesSystem?
    /// How long it waits after something that did not work, and when it looks whether an entry has arrived after all.
    private let pauses: Pauses
    private var nap: Task<Void, Never>?
    private var asked = 0
    /// One code and one approval at a time, however often somebody clicks.
    private var isGiving = false
    /// The picture that is on its way to or from the site, by its turn.
    private var picture: Int?
    private var pictures = 0
    /// When the site is asked once more what it has, because an entry got no answer and can still arrive.
    private var looks: [ContinuousClock.Instant] = []
    /// How often in a row something was not sent.
    private var failures = 0

    public struct Pauses: Sendable {
        public init() {}

        var first = Duration.seconds(5), longest = Duration.seconds(60)
        var looks = [Duration.seconds(60), .seconds(600)], drop = Duration.milliseconds(300)
    }

    public init(folium: Folium, edit: EditModel? = nil, system: SharesSystem? = nil, pauses: Pauses = .init(), most: Int = SharesModel.most,
         now: @escaping @Sendable () -> Int64 = { Int64(Date.now.timeIntervalSince1970) },
         draw: @escaping @Sendable (_ image: Data, _ isInside: Bool) -> GuestDrawing?) {
        (self.folium, self.edit, self.system, self.pauses, self.most, self.now, self.draw) = (folium, edit, system, pauses, most, now, draw)
        canShare = folium.canShare()
    }

    // MARK: What is kept

    /// Opens the shared albums of somebody's own. Again, if that did not work.
    public func open() async { await keep { $0.open($1) } }
    /// Goes on from the newest copy of them.
    public func restore() async { await keep { $0.restore($1) } }
    /// Begins with what the site shows.
    public func beginAnew() async { await keep { $0.beginAnew($1) } }

    private func keep(_ run: @escaping @Sendable (SharesSystem, Folium) -> SharesKept) async {
        guard let system, !canShare, !isBusy else { return }
        isBusy = true
        let folium = folium
        let (found, known) = await Task.detached { (run(system, folium), system.known(folium)) }.value
        // First, so that the page never says that nothing is shared before that is known.
        isUnsure = known.isUnsure
        kept = found
        canShare = kept == .open
        await refresh()
        // What there is may have to be asked from the site first.
        if canShare { nap?.cancel() } else { isBusy = false }
    }

    /// Somebody has looked through the albums after a restore.
    public func reviewed() async {
        guard let system else { return }
        await ask { try system.reviewed($0) }
    }

    public var shown: SharedAlbumInfo? { album(chosen) ?? albums.first }
    public func album(_ id: Int64?) -> SharedAlbumInfo? { albums.first { $0.id == id } }

    // MARK: Choosing

    /// Begins with the selected photos. In an album it begins with all of it, unless several are selected or only the
    /// selection is asked for. Returns whether there is something to share.
    public func begin(from library: LibraryModel, named name: String?, onlySelection: Bool = false) async -> Bool {
        let (folium, view, selected, most) = (folium, library.view, library.selected, most)
        var album: Int64?
        if case .album(let id, undecided: false) = view.scope, !onlySelection { album = id }
        guard album != nil || !selected.isEmpty else {
            notice = Notice("Select the photos that you want to share, or open an album.")
            return false
        }
        let offers = album != nil
        let found = await Task.detached {
            Result {
                let all = offers ? try folium.libraryCaptures(filter: view.filter, order: view.order, skip: 0, limit: .max)
                    : try folium.libraryArranged(filter: view.filter, order: view.order, captures: Array(selected))
                return (all.count, try folium.stills(captures: all))
            }
        }.value
        switch found {
        case .failure(let error):
            notice = Notice(error.sentence, isTrouble: true)
            return false
        case .success(let (all, stills)):
            guard all > 0 else {
                notice = Notice("There is no photo here to share.")
                return false
            }
            let isPart = offers && selected.count > 1
            // Of an album that is too large the first are offered, and the chosen ones could be missing there.
            let fitting = isPart && stills.count > most ? stills.filter(selected.contains) : stills
            let photos = Array(fitting.prefix(most))
            let offer = ShareDraft.Offer(photos: photos, chosen: isPart ? selected : Set(photos), album: album)
            // Somebody left the dialog and is back. A photo can have another picture meanwhile.
            if draft?.offer == offer {
                for index in draft?.items.indices ?? 0..<0 { draft?.items[index].picture = .waiting }
                return true
            }
            // Guests get nobody's name by itself. Who wants it there can type it.
            let isSafe = name.map { (try? folium.namesSomebody(text: $0)) == false } ?? true
            var new = ShareDraft(title: onlySelection || !isSafe ? "" : name ?? "",
                                 items: photos.map { .init(id: $0, isIn: offer.chosen.contains($0)) }, album: album)
            (new.offer, new.most, new.videos) = (offer, most, all - stills.count)
            if fitting.count > most { new.all = fitting.count }
            draft = new
            return true
        }
    }

    public func toggle(_ photo: Int64) {
        guard let index = draft?.items.firstIndex(where: { $0.id == photo }) else { return }
        draft?.items[index].isIn.toggle()
    }

    public func chooseAll(_ areIn: Bool) {
        for index in draft?.items.indices ?? 0..<0 { draft?.items[index].isIn = areIn }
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
                // The drive may be back, or an edit developed. They take turns, and one tells it for all like it.
                let stuck = draft.approved.filter(\.picture.canChange)
                guard tries % 10 == 0, !stuck.isEmpty else { continue }
                let old = stuck[tries / 10 % stuck.count]
                let new = await Task.detached { [folium, draw] in Self.make(old.id, folium, draw) }.value
                guard let new, new != old.picture else { continue }
                // Without a picture it stays without one, and it has said why.
                if case .undeveloped = new, case .undeveloped = old.picture { continue }
                for index in self.draft?.items.indices ?? 0..<0 where self.draft?.items[index].picture == old.picture {
                    self.draft?.items[index].picture = .waiting
                }
                continue
            }
            isMaking = true
            let (folium, draw, photo) = (folium, draw, next.id)
            var made = await Task.detached { Self.make(photo, folium, draw) }.value
            if case .undeveloped = made, let edit, let version = try? folium.awaitedEdit(capture: photo) {
                switch await edit.finishNow(version) {
                case .done: made = await Task.detached { Self.make(photo, folium, draw) }.value
                case .away: made = .away
                case .failed(let why): if !why.isEmpty { made = .undeveloped(why) }
                }
                if Task.isCancelled { return }
            }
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
            case .unfinished: return .undeveloped("Folium could not develop it.")
            case .video: return nil
            case .unreadable: return .impossible
            }
        } catch { return .failed(error.sentence) }
    }

    /// A picture exactly as guests get it.
    public nonisolated func guestPicture(_ name: String) async -> Data? {
        let folium = folium
        return await Task.detached { (try? folium.guestPicture(name: name)) ?? nil }.value
    }

    // MARK: Approving and taking back

    /// Approves exactly what is in the draft, and makes a code for it. Returns whether that went well, and nothing if there
    /// was nothing to do, such as at a second click.
    @discardableResult
    public func publish() async -> Bool? {
        guard let draft, draft.obstacle == nil, !isGiving else { return nil }
        isGiving = true
        defer { isGiving = false }
        let photos = draft.approved.compactMap { item -> ApprovedPhoto? in
            if case .made(let made) = item.picture { ApprovedPhoto(capture: item.id, made: made.id) } else { nil }
        }
        let cover = draft.approved.firstIndex { $0.id == draft.cover } ?? 0
        let album = ApprovedAlbum(title: draft.title, introduction: draft.introduction, photos: photos, cover: UInt32(cover), album: draft.album)
        guard let id = await ask({ try $0.approveAlbum(shared: nil, album: album) }) else { return false }
        // It is approved now, whatever becomes of the code. The page offers to make one.
        chosen = id
        // Somebody may have begun another one meanwhile.
        if self.draft?.id == draft.id { self.draft = nil }
        await ask { _ = try $0.inviteGuests(shared: id, chance: Self.chance()) }
        return true
    }

    /// Approves once more what a closed album showed, with a new code.
    public func publishAgain(_ album: Int64) async {
        guard !isGiving else { return }
        isGiving = true
        defer { isGiving = false }
        await ask { folium in
            try folium.approveAlbumAgain(shared: album)
            _ = try folium.inviteGuests(shared: album, chance: Self.chance())
        }
    }

    public func makeCode(_ album: Int64) async {
        guard !isGiving, self.album(album)?.needsCode == true else { return }
        isGiving = true
        defer { isGiving = false }
        await ask { _ = try $0.inviteGuests(shared: album, chance: Self.chance()) }
    }
    public func revoke(_ code: Int64) async {
        await ask { try $0.revokeCode(code: code) }
        hurry()
    }
    public func close(_ album: Int64) async {
        await ask { try $0.closeSharedAlbum(shared: album) }
        hurry()
    }

    /// What was taken back does not wait for a picture that is on its way. That has its turn again after it.
    private func hurry() {
        guard let picture, let line = system?.line else { return }
        // It may have been taken up a moment ago. Then nobody waits after it as if the site had not answered.
        asked += 1
        Task {
            // It may still be on its way to the part that sends, or be signed there, and then there is nothing to drop yet.
            while self.picture == picture {
                line.dropPicture()
                try? await Task.sleep(for: pauses.drop)
            }
        }
    }

    /// Holds back what guests have not seen yet.
    public func stop(_ album: Int64) async {
        if await ask({ try $0.stopSharing(shared: album) }) == false {
            notice = Notice("It was too late to stop it. You can close the album.", isTrouble: true)
        }
        hurry()
    }

    /// Erases the title and the introduction on this Mac. No picture goes with them.
    public func eraseWords(_ album: Int64) async {
        let now = now()
        if await ask({ try $0.eraseWords(shared: album, now: now) }) != nil {
            notice = Notice("The title and the introduction are erased on this Mac.")
        }
    }

    public func tryAgain() async {
        failures = 0
        await ask { $0.lookAtSiteAgain() }
    }

    /// Why nothing is sent, and what helps.
    public var troubleSentence: String? {
        switch (trouble, key) {
        case (nil, _): nil
        case (_, .noChip): "This Mac has no security chip for the key that the site asks for, so it can't publish."
        case (_, .unusable):
            "Folium can't use its key on this Mac, such as after a move from another one. Until the site gets a new key, nothing changes for guests, not even what you take back. \(Self.shutsAll)"
        case (.notAllowed("unknown key"), .key):
            "The site does not know this Mac yet. It needs the key of this Mac, which is no secret. Until then nothing changes for guests, not even what you take back."
        case (.notAllowed("wrong time"), _):
            "The clock of this Mac is wrong by more than two minutes, so the site takes nothing from it. Set the clock, and try again."
        case (let trouble?, _): trouble.sentence
        }
    }

    /// The only way that needs nothing from this Mac.
    private static let shutsAll = "To shut all guests out now, run “web/infra/setup.ps1 -CloseGuests” of Folium's project."

    /// What the site has to get before it knows this Mac. Nil if that is not the trouble.
    public var keyToCopy: String? {
        if case (.notAllowed("unknown key"), .key(let key)) = (trouble, key) { key } else { nil }
    }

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
        let (folium, system, now) = (folium, system, now())
        let (found, trouble, known) = await Task.detached {
            (Result { try folium.sharedAlbums(now: now) }, folium.sendingTrouble(), system?.known(folium))
        }.value
        switch found {
        case .success(let albums): if albums != self.albums { self.albums = albums }
        case .failure(let error): notice = Notice(error.sentence, isTrouble: true)
        }
        if let known {
            if known.needsReview != needsReview { needsReview = known.needsReview }
            if known.isUnsure != isUnsure { isUnsure = known.isUnsure }
            if known.hasOthers != hasOthers { hasOthers = known.hasOthers }
        }
        if trouble != self.trouble {
            // Without a key the service sends nothing, and that looks as if the site did not answer.
            if let system, trouble != nil { key = await system.line.key() }
            self.trouble = trouble
        }
    }

    /// Sends what waits, as long as the window is there.
    public func keepSending() async {
        if system != nil, kept == nil { await open() }
        while !Task.isCancelled {
            guard canShare else {
                await rest(pauses.longest)
                // Such as another Folium that had them open. What was taken back may be waiting in there.
                if !Task.isCancelled, case .closed = kept { await open() }
                continue
            }
            let mine = asked
            if let look = looks.first, look <= .now {
                looks.removeFirst()
                folium.lookAtSiteAgain()
            }
            let sent = await sendNext()
            await refresh()
            if sent == .goesOn {
                failures = 0
                continue
            }
            // Something may have been asked for meanwhile.
            guard mine == asked else { continue }
            isBusy = false
            failures = sent == .waits ? failures + 1 : 0
            let pause: Duration = sent == .waits ? min(pauses.first * (1 << min(failures - 1, 10)), pauses.longest)
                : isChanging ? .seconds(1) : .seconds(60)
            await rest(looks.first.map { min(pause, max(ContinuousClock.now.duration(to: $0), .zero)) } ?? pause)
        }
    }

    /// One question to the site. The one that plays along is asked by the engine.
    private func sendNext() async -> Sending {
        let folium = folium
        guard let system, folium.hasRealSite() else { return await Task.detached { (try? folium.sendShared()) ?? .waits }.value }
        switch await Task.detached(operation: { (try? folium.nextForSite()) ?? .wait }).value {
        case .nothing: return .nothing
        case .wait: return .waits
        case .ask(let question):
            switch question {
            case .addPicture, .getPicture:
                pictures += 1
                picture = pictures
            default: break
            }
            let reply = await system.line.ask(question)
            picture = nil
            // Only these answers come from the site itself. Whatever stands before it can say anything else while the entry is still on its way.
            if case .addEntry = question, ![200, 201, 400, 401, 409, 413].contains(reply?.status) { looks = pauses.looks.map { .now + $0 } }
            return await Task.detached { (try? folium.siteReplied(reply: reply)) ?? .waits }.value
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
