import Foundation
@testable import FoliumKit
@testable import FoliumSite
import Synchronization
import Testing

/// Shared albums of somebody's own, kept in a folder and taken to a site that answers here (ADR 030).
@MainActor
struct OwnSharesTests {
    let place: String
    let site = PretendWeb()
    let picture: Data

    init() throws {
        place = FileManager.default.temporaryDirectory.appending(path: "folium-shares-\(UUID().uuidString)").path(percentEncoded: false)
        let root = URL(filePath: #filePath).appending(path: "../../../../../crates/folium-domain/src/fixtures/guests/guest.jpg").standardizedFileURL
        picture = try #require(FileManager.default.contents(atPath: root.path))
    }

    /// Folium as it starts, with a folder of photos.
    private func start(at place: String? = nil) async throws -> SharesModel {
        let folium = try Folium.syntheticOwn()
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        await LibraryModel(folium: folium, shrink: { $0 }).scanAndRead()
        var pauses = SharesModel.Pauses()
        (pauses.first, pauses.longest, pauses.looks) = (.milliseconds(20), .milliseconds(100), [.milliseconds(50), .milliseconds(100)])
        return SharesModel(folium: folium, system: SharesSystem(place: place ?? self.place, line: site), pauses: pauses) { [picture] _, _ in
            GuestDrawing(small: picture, large: picture)
        }
    }

    private func whileSending(_ shares: SharesModel, _ run: @MainActor () async throws -> Void) async throws {
        let work = Task { await shares.keepSending() }
        try await run()
        work.cancel()
        await work.value
    }

    private func wait(_ what: Comment, _ done: @MainActor () -> Bool) async throws {
        for _ in 0..<500 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record(what)
    }

    /// Approves an album with one photo, without the dialog.
    private func approve(_ shares: SharesModel, _ title: String, _ source: String = "a") async throws {
        let folium = shares.folium
        let photo = try #require(try folium.stills(captures: folium.libraryCaptures(filter: .init(), order: .newest, skip: 0, limit: 50)).first)
        // For another source its light is a little different.
        var large = picture
        if source != "a" { large[large.count / 2] = large[large.count / 2] == 1 ? 2 : 1 }
        let made = try folium.keepForGuests(source: String(repeating: source, count: 64), small: picture, large: large)
        shares.draft = ShareDraft(title: title, items: [.init(id: photo, isIn: true, picture: .made(made))], album: nil)
        #expect(await shares.publish() == true)
    }

    @Test func anAlbumGoesToTheSiteAndIsTakenBack() async throws {
        let shares = try await start()
        #expect(!shares.canShare)
        try await whileSending(shares) {
            try await wait("they open") { shares.canShare }
            #expect(shares.kept == .open && site.asked.isEmpty, "nothing was ever shared, so nobody is asked")
            try await approve(shares, "Coast")
            try await wait("it is live") { shares.shown?.standing == "Live" && !shares.isBusy }
            #expect(site.kinds == ["live", "invited"] && shares.trouble == nil && !shares.needsReview)
            await shares.close(shares.shown!.id)
            try await wait("it is closed") { site.kinds.last == "closed" }
        }
    }

    @Test func aMacThatTheSiteDoesNotKnowShowsItsKey() async throws {
        let shares = try await start()
        try await whileSending(shares) {
            try await wait("they open") { shares.canShare }
            for (refusal, key, words, isCopied) in [
                ("unknown key", SiteKey.key("abc"), "does not know this Mac yet", true), ("wrong time", .key("abc"), "clock of this Mac", false),
                (nil, .noChip, "no security chip", false), (nil, .unusable, "can't use its key", false), (nil, .key("abc"), "does not answer", false),
            ] as [(String?, SiteKey, String, Bool)] {
                site.state.withLock { ($0.refuses, $0.key, $0.isAway) = (refusal, key, refusal == nil) }
                if shares.albums.isEmpty { try await approve(shares, "Coast") } else { await shares.tryAgain() }
                try await wait("it says \(words)") { shares.troubleSentence?.contains(words) == true }
                #expect((shares.keyToCopy == "abc") == isCopied)
                // The next trouble is a new one.
                site.state.withLock { ($0.refuses, $0.key, $0.isAway) = ("something else", .key("abc"), false) }
                await shares.tryAgain()
                try await wait("it says something else") { shares.troubleSentence?.contains("something else") == true }
            }
            site.state.withLock { $0.refuses = nil }
            await shares.tryAgain()
            try await wait("it is live") { shares.shown?.standing == "Live" }
            #expect(shares.troubleSentence == nil && shares.keyToCopy == nil)
        }
    }

    @Test func whatIsTakenBackDoesNotWaitForAPicture() async throws {
        let shares = try await start()
        try await whileSending(shares) {
            try await wait("they open") { shares.canShare }
            try await approve(shares, "Coast")
            try await wait("it is live") { shares.shown?.standing == "Live" && !shares.isBusy }
            let id = shares.shown!.id
            site.state.withLock { ($0.holdsPictures, $0.missesDrops) = (true, 1) }
            try await approve(shares, "Woods", "b")
            try await wait("a picture is on its way") { site.state.withLock { $0.held != nil } }
            await shares.close(id)
            // On a slow Mac the other album is there as well before anybody looks.
            try await wait("it is closed") { site.kinds.contains("closed") }
            #expect(site.state.withLock { $0.dropped } >= 2, "the first one came too early")
            try await wait("the other goes on") { shares.album(shares.chosen)?.standing == "Live" }
            #expect(site.kinds == ["live", "invited", "closed", "live", "invited"], "what is taken back goes first")
        }
    }

    /// Something that stands before the site can answer in its place, and then nobody knows either.
    @Test(arguments: [nil, 504] as [UInt16?]) func anEntryThatWasCutOffIsLookedForLater(_ status: UInt16?) async throws {
        let shares = try await start()
        try await whileSending(shares) {
            try await wait("they open") { shares.canShare }
            // It arrives, and the answer is lost.
            site.state.withLock { ($0.losesAnswers, $0.instead) = (1, status) }
            try await approve(shares, "Coast")
            try await wait("it is live") { shares.shown?.standing == "Live" && !shares.isBusy }
            try await wait("the code works") { shares.shown?.mainCode?.state == .good }
            #expect(site.kinds == ["live", "invited"], "nothing goes twice")
            // At the start, for what became of the entry, and at least once later.
            try await wait("it looks once more later") { site.asked.filter { $0 == .look }.count >= 3 }
        }
    }

    @Test func withoutAListThePageKnowsNothingBeforeTheSiteAnswers() async throws {
        let first = try await start()
        try await whileSending(first) {
            try await wait("they open") { first.canShare }
            try await approve(first, "Coast")
            try await wait("it is live") { first.shown?.mainCode?.state == .good && !first.isBusy }
        }
        // Another Mac has shared this one, and before it the list of this Mac was lost.
        site.state.withLock { state in
            state.isAway = true
            let theirs = SiteForms(PretendPublisher("another")).form(of: .addEntry(3, "{}"), at: .now)
            state.journal.append(theirs?.body ?? Data())
        }
        let other = place + "-empty"
        // Folium's own folder is there. The one that begins them lets go of them at once.
        #expect(try Folium.syntheticOwn().openSharedAlbums(place: other + "/unused") == .open)
        #expect(try Folium.syntheticOwn().beginSharedAlbumsAnew(place: other) == .open)
        let second = try await start(at: other)
        try await whileSending(second) {
            try await wait("it says that the site is away") { second.troubleSentence != nil }
            #expect(second.albums.isEmpty && second.isUnsure && !second.hasOthers)
            site.state.withLock { $0.isAway = false }
            await second.tryAgain()
            try await wait("everything is read") { !second.isUnsure && second.needsReview && !second.isBusy }
            #expect(second.shown?.standing == "Live")
            #expect(second.hasOthers)
        }
    }

    @Test func afterALossTheyComeBackAndAreLookedThrough() async throws {
        let first = try await start()
        try await whileSending(first) {
            try await wait("they open") { first.canShare }
            try await approve(first, "Coast")
            try await wait("it is live") { first.shown?.standing == "Live" && !first.isBusy }
        }
        // In the place of the second there is a copy and nothing else.
        let other = place + "-other"
        #expect(try Folium.syntheticOwn().openSharedAlbums(place: other + "/unused") == .open)
        #expect(try first.folium.saveSharedAlbums(place: other, free: nil))
        let second = try await start(at: other)
        try await whileSending(second) {
            try await wait("the loss is said") { second.kept != nil }
            if case .lost(taken: _?) = second.kept {} else { Issue.record("\(String(describing: second.kept))") }
            #expect(!second.canShare && !second.isBusy)
            await second.restore()
            #expect(second.canShare)
            try await wait("somebody should look") { second.needsReview && !second.isBusy }
            #expect(second.shown?.standing == "Live")
            await second.reviewed()
            #expect(!second.needsReview)
        }
    }
}

#if canImport(ObjectiveC)
    /// macOS looks at what can be asked of a service only when something is asked.
    @Test func aServiceThatIsNotThereIsNoAnswer() async {
        let link = SiteLink(service: "me.folium.nobody")
        #expect(await link.key() == .unknown)
        let picture = Data("a picture".utf8)
        for question in [SiteQuestion.look, .read(number: 1), .addEntry(number: 1, text: "{}"), .getPicture(name: "a"), .addPicture(name: "a", picture: picture)] {
            #expect(await link.ask(question) == nil)
        }
        link.dropPicture()
    }
#endif

/// The site as this Mac sees it, with the forms of the real requests and without a network.
final class PretendWeb: SiteLine {
    struct State {
        var journal: [Data] = []
        var pictures: [String: Data] = [:]
        var asked: [SiteRequest] = []
        var refuses: String?
        var isAway = false
        var key = SiteKey.key("abc")
        var losesAnswers = 0
        var instead: UInt16?
        var holdsPictures = false
        var held: CheckedContinuation<SiteReply?, Never>?
        var dropped = 0, missesDrops = 0
    }
    let state = Mutex(State())
    private let forms = SiteForms(PretendPublisher())

    var asked: [SiteRequest] { state.withLock { $0.asked } }
    /// What kind each entry is.
    var kinds: [String] {
        state.withLock(\.journal).compactMap { seal in
            let text = String(decoding: seal, as: UTF8.self).split(separator: ".")[2]
            let entry = SiteForms.decoded(String(text)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return entry?["kind"] as? String
        }
    }

    func key() async -> SiteKey { state.withLock { $0.key } }

    func dropPicture() {
        state.withLock {
            $0.dropped += 1
            guard $0.dropped > $0.missesDrops else { return }
            $0.holdsPictures = false
            $0.held?.resume(returning: nil)
            $0.held = nil
        }
    }

    func ask(_ question: SiteQuestion) async -> SiteReply? {
        let request: SiteRequest = switch question {
        case .look: .look
        case .read(let number): .read(number)
        case .addEntry(let number, let text): .addEntry(number, text)
        case .getPicture(let name): .getPicture(name)
        case .addPicture(let name, let picture): .addPicture(name, picture)
        }
        if case .addPicture = request, state.withLock({ $0.holdsPictures }) {
            return await withCheckedContinuation { waiting in state.withLock { $0.held = waiting } }
        }
        guard let body = forms.form(of: request, at: .now)?.body ?? Optional(Data()) else { return nil }
        return state.withLock { state in
            state.asked.append(request)
            if state.isAway { return nil }
            if let why = state.refuses { return SiteReply(status: 401, body: Data(#"{"refused":"\#(why)"}"#.utf8)) }
            let next = UInt64(state.journal.count + 1)
            let says = { (status: UInt16, next: UInt64) in SiteReply(status: status, body: Data(#"{"refused":"no","next":\#(next)}"#.utf8)) }
            switch request {
            case .look: return says(200, next)
            case .read(let number):
                let answer = forms.checked(SiteAnswer(status: 200, body: state.journal[Int(number) - 1]), to: request)
                return SiteReply(status: 200, body: answer.body)
            case .addEntry(let number, _):
                guard number == next else { return says(409, next) }
                state.journal.append(body)
                if state.losesAnswers > 0 {
                    state.losesAnswers -= 1
                    return state.instead.map { SiteReply(status: $0, body: Data("<html>".utf8)) }
                }
                return says(201, next + 1)
            case .getPicture(let name): return state.pictures[name].map { SiteReply(status: 200, body: $0) } ?? says(404, next)
            case .addPicture(let name, _):
                state.pictures[name] = body
                return SiteReply(status: 201, body: Data())
            }
        }
    }
}
