import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// A model that says what the test wants.
private final class Stand: Tagger {
    struct Said { var sights: [Sight] = [], trouble: TaggingObstacle?, seen = 0 }
    let said = Mutex(Said())
    let name = "stand-in"

    func obstacle() -> TaggingObstacle? { said.withLock(\.trouble) }
    func look(at jpeg: Data) async -> (sight: Sight, side: Int) {
        said.withLock {
            $0.seen += 1
            return ($0.sights.isEmpty ? .words(["sea", "Dogs", "blue", "old woman"]) : $0.sights.removeFirst(), 480)
        }
    }
    var seen: Int { said.withLock(\.seen) }
}

@MainActor
struct TaggingModelTests {
    private final class Mac { var state = MacState() }
    private let settings = UserDefaults(suiteName: "folium-tags-\(UUID().uuidString)")!

    private func made(on: Bool = true) async throws -> (TaggingModel, LibraryModel, Stand, Mac) {
        let library = try await LibraryModelTests().library()
        let (stand, mac) = (Stand(), Mac())
        return (TaggingModel(library: library, tagger: stand, settings: settings, isOnAtFirst: on) { mac.state }, library, stand, mac)
    }

    private func lookAtAll(_ model: TaggingModel) async {
        while await model.step() == .zero {}
    }

    @Test func everyPhotoIsLookedAtOnceAndASearchFindsIt() async throws {
        let (model, library, stand, _) = try await made()
        library.select(3)
        await lookAtAll(model)
        #expect(model.state == .finished && model.progress?.waiting == 0 && stand.seen == model.looks)
        #expect(Int(model.progress?.seen ?? 0) == stand.seen && stand.seen > 80)
        #expect(model.unseen == nil)
        await model.readSuggestions()
        #expect(model.shown.map(\.tag) == ["Sea", "Dogs", "Person"])
        library.select(4)
        #expect(model.shown.isEmpty)
        // Nothing new, so nobody is asked again.
        #expect(await model.step() == .seconds(2) && stand.seen == model.looks)
        await library.find("dog")
        #expect(library.total == stand.seen)
        #expect(await library.onlySuggested()?.photos == UInt32(stand.seen))
        await model.turn(on: false)
        #expect(library.total == 0 && model.state == .off)
        #expect(!settings.bool(forKey: TaggingModel.setting))
        await model.turn(on: true)
        #expect(library.total == stand.seen)
    }

    @Test func itWaitsForTheMac() async throws {
        let (model, _, stand, mac) = try await made()
        for (state, expected) in [(MacState(isPluggedIn: false), TaggingModel.State.unplugged), (MacState(savesPower: true), .savingPower),
                                  (MacState(isHot: true), .hot)] {
            mac.state = state
            #expect(await model.step() == .seconds(5) && model.state == expected)
        }
        #expect((model.unseen ?? 0) > 80)
        stand.said.withLock { $0.trouble = .switchedOff }
        mac.state = MacState()
        #expect(await model.step() == .seconds(10) && model.state == .cannot(.switchedOff) && model.unseen == nil)
        #expect(stand.seen == 0)
        stand.said.withLock { $0.trouble = nil }
        #expect(await model.step() == .zero && model.state == .looking)
    }

    @Test func itIsOffUntilSomebodyTurnsItOn() async throws {
        let (model, _, stand, _) = try await made(on: false)
        #expect(await model.step() == .seconds(1) && model.state == .off && stand.seen == 0)
        await model.turn(on: true)
        #expect(await model.step() == .zero && stand.seen == 1)
    }

    @Test func aFailureIsNoAnswerAndOnePictureDoesNotHoldUpTheOthers() async throws {
        let (model, library, stand, _) = try await made()
        library.select(0)
        let first = try #require(library.selection)
        stand.said.withLock { $0.sights = [.later, .later, .later, .refused, .failed, .words([])] }
        #expect(await model.step() == .seconds(5) && model.state == .troubled)
        #expect(await model.step() == .seconds(10))
        #expect(await model.step() == .seconds(20) && model.looks == 0)
        // The next one is another photo.
        #expect(await model.step() == .zero && model.looks == 1)
        // One that the model cannot do costs no wait.
        #expect(await model.step() == .zero && model.looks == 1)
        stand.said.withLock { $0.sights.append(.later) }
        #expect(await model.step() == .zero)
        #expect(await model.step() == .seconds(5))
        await lookAtAll(model)
        #expect(model.state == .finished && model.progress?.waiting == 2)
        #expect(try library.folium.suggestedTags(captures: [first]).isEmpty)
    }

    @Test func picturesThatFailOneAfterTheOtherDoNotMakeTheWaitsLonger() async throws {
        let (model, _, stand, _) = try await made()
        stand.said.withLock { $0.sights = Array(repeating: .later, count: 4) + [.failed] }
        var waits: [Duration] = []
        for _ in 0..<4 { waits.append(await model.step()) }
        #expect(waits == [.seconds(5), .seconds(10), .seconds(20), .seconds(5)])
    }

    @Test func aSuggestionIsKeptRefusedAndTakenBack() async throws {
        let (model, library, _, _) = try await made()
        await lookAtAll(model)
        library.select(3)
        func shown() async -> [String] {
            await model.readSuggestions()
            return model.shown.map(\.tag)
        }
        await library.keepSuggestedTags(["Sea"])
        #expect(library.details?.keywords == ["Sea"] && library.notice?.text == "Tagged 1 item")
        #expect(await shown() == ["Dogs", "Person"])
        await library.refuseSuggestedTag("Dogs")
        #expect(await shown() == ["Person"])
        await library.undoLast()
        #expect(await shown() == ["Dogs", "Person"])
        // A keyword that is taken off does not come back from below.
        await library.takeOffKeyword("Sea")
        #expect(library.details?.keywords == [])
        #expect(await shown() == ["Dogs", "Person"])
        await library.undoLast()
        #expect(library.details?.keywords == ["Sea"])
        await library.undoLast()
        #expect(library.details?.keywords == [])
        #expect(await shown() == ["Sea", "Dogs", "Person"])
    }

    @Test func whatASearchFoundIsKeptBeforeAnAlbumIsMade() async throws {
        let (model, library, stand, _) = try await made()
        await lookAtAll(model)
        await library.find("dog")
        await library.keepFoundTags()
        #expect(library.notice?.text == "Tagged \(stand.seen) items")
        #expect(await library.onlySuggested()?.photos == 0 && library.total == stand.seen)
        await library.undoLast()
        #expect(await library.onlySuggested()?.photos == UInt32(stand.seen))
    }

    @Test func aReadingFromBeforeTheSwitchShowsNothingAfterIt() async throws {
        let (model, library, _, _) = try await made()
        await lookAtAll(model)
        library.select(3)
        for _ in 0..<20 {
            await model.turn(on: true)
            #expect(!model.shown.isEmpty)
            let early = (0..<4).map { _ in Task { await model.readSuggestions() } }
            await Task.yield()
            await model.turn(on: false)
            for one in early { await one.value }
            #expect(model.shown.isEmpty)
        }
    }

    @Test func theSwitchEndsALongWait() async throws {
        let (model, _, stand, _) = try await made()
        stand.said.withLock { $0.sights = Array(repeating: .later, count: 2) }
        let running = Task { await model.run() }
        while model.state != .troubled { try await Task.sleep(for: .milliseconds(5)) }
        let start = ContinuousClock.now
        await model.turn(on: false)
        await model.turn(on: true)
        while stand.seen < 2 { try await Task.sleep(for: .milliseconds(5)) }
        // The wait after a failure is five seconds.
        #expect(start.duration(to: .now) < .seconds(4))
        running.cancel()
        await running.value
    }

    @Test func aFirstLookSuggestsNothingWhateverTheSettingSays() async throws {
        settings.set(true, forKey: TaggingModel.setting)
        let library = try await LibraryModelTests().library()
        let (stand, mac) = (Stand(), Mac())
        let model = TaggingModel(library: library, tagger: stand, settings: settings, isAllowed: false) { mac.state }
        await model.run()
        await model.turn(on: true)
        #expect(!model.isOn && stand.seen == 0)
    }
}
