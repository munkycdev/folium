import FoliumMapTiler
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// What the page of the map gets, and what MapTiler is asked for on its account (ADR 032).
struct MapRelayTests {
    /// Gives made-up pieces and writes down what was asked.
    final class Maker: MapPieces {
        let asked = Mutex<[MapPiece]>([])
        let answer: @Sendable (Int, MapPiece) -> Result<Data, MapTilerProblem>
        let gate = Mutex(true)
        /// How many were asked for at the same time.
        let most = Mutex((now: 0, ever: 0))
        let isClosed = Mutex(false)

        init(_ answer: @escaping @Sendable (Int, MapPiece) -> Result<Data, MapTilerProblem> = { _, _ in .success(Data([1])) }) { self.answer = answer }

        func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data {
            let number = asked.withLock { $0.append(piece); return $0.count }
            most.withLock { $0 = ($0.now + 1, max($0.ever, $0.now + 1)) }
            while !gate.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(2)) }
            most.withLock { $0.now -= 1 }
            return try answer(number, piece).get()
        }
        func close() { isClosed.withLock { $0 = true } }
        var count: Int { asked.withLock(\.count) }
    }

    static func square(_ column: Int) -> MapPiece { .square(set: "v4", zoom: 10, column: column, row: 0, kind: nil) }

    static func ask(_ relay: MapRelay, _ piece: MapPiece) async -> Result<Data, MapTilerProblem> {
        do throws(MapTilerProblem) { return .success(try await relay.piece(piece)) } catch { return .failure(error) }
    }

    /// Asks for many at the same time.
    static func ask(_ relay: MapRelay, _ pieces: [MapPiece]) async -> [Result<Data, MapTilerProblem>] {
        await withTaskGroup { group in
            for piece in pieces { group.addTask { await ask(relay, piece) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    @Test func eachPieceIsAskedForOnceAndFewAtATime() async {
        let maker = Maker()
        let relay = MapRelay(maker, pause: .milliseconds(1)) { _ in }
        let pieces = (0..<40).map(Self.square)
        let found = await Self.ask(relay, pieces + pieces + [.style])
        #expect(found.allSatisfy { $0 == .success(Data([1])) } && maker.count == 41 && maker.most.withLock { $0.ever } <= 8)
        #expect(await Self.ask(relay, pieces).count == 40 && maker.count == 41)
        #expect(await relay.account == .init(squares: 40))
    }

    @Test func aSquareThatTheMapOnlyPassesIsNotAskedFor() async {
        let maker = Maker()
        let relay = MapRelay(maker, pause: .milliseconds(60)) { _ in }
        let passed = Task { await Self.ask(relay, Self.square(1)) }
        try? await Task.sleep(for: .milliseconds(5))
        passed.cancel()
        #expect(await passed.value == .failure(.away) && maker.count == 0)
        #expect(await relay.account == .init(), "nobody was asked, so nobody is away")
    }

    /// Those that nobody wants any more make room, and hold nobody up.
    @Test func whatWaitsForItsTurnAndIsDroppedIsNotAskedFor() async {
        let maker = Maker()
        maker.gate.withLock { $0 = false }
        let relay = MapRelay(maker, pause: .zero) { _ in }
        let first = Task { await Self.ask(relay, (0..<8).map(Self.square)) }
        while maker.count < 8 { await Task.yield() }
        let dropped = (10..<30).map { number in Task { await Self.ask(relay, Self.square(number)) } }
        let last = Task { await Self.ask(relay, Self.square(99)) }
        try? await Task.sleep(for: .milliseconds(30))
        dropped.forEach { $0.cancel() }
        maker.gate.withLock { $0 = true }
        #expect(await last.value == .success(Data([1])))
        _ = await first.value
        for task in dropped { #expect(await task.value == .failure(.away)) }
        #expect(maker.count == 9)
    }

    @Test func whatMapTilerDoesNotHaveIsAskedForOnceAndTheMapStays() async {
        for problem in [MapTilerProblem.nothingThere, .unreadable, .notAllowed] {
            let maker = Maker { _, piece in piece == Self.square(1) ? .failure(problem) : .success(Data()) }
            let ended = Mutex<[MapTilerProblem]>([])
            let relay = MapRelay(maker, pause: .zero) { problem in ended.withLock { $0.append(problem) } }
            for piece in [1, 1, 2, 1].map(Self.square) { _ = await Self.ask(relay, piece) }
            #expect(maker.count == 2 && ended.withLock { $0.isEmpty })
            #expect(await Self.ask(relay, Self.square(1)) == .failure(problem))
        }
    }

    @Test func aRefusalEndsTheMapAtOnceAndALostConnectionAfterSome() async {
        for problem in [MapTilerProblem.refused, .limited, .tooMany] {
            let ended = Mutex<[MapTilerProblem]>([])
            let relay = MapRelay(Maker { _, _ in .failure(problem) }, pause: .zero) { problem in ended.withLock { $0.append(problem) } }
            _ = await Self.ask(relay, Self.square(0))
            #expect(ended.withLock { $0 } == [problem])
        }
        let ended = Mutex<[MapTilerProblem]>([])
        let isBack = Mutex(false)
        let maker = Maker { _, _ in isBack.withLock { $0 } ? .success(Data()) : .failure(.away) }
        let relay = MapRelay(maker, pause: .zero) { problem in ended.withLock { $0.append(problem) } }
        for column in 0..<5 { _ = await Self.ask(relay, Self.square(column)) }
        isBack.withLock { $0 = true }
        // What was lost is asked for again.
        #expect(await Self.ask(relay, Self.square(0)) == .success(Data()))
        isBack.withLock { $0 = false }
        for column in 10..<15 { _ = await Self.ask(relay, Self.square(column)) }
        #expect(ended.withLock { $0.isEmpty })
        for column in 20..<25 { _ = await Self.ask(relay, Self.square(column)) }
        #expect(ended.withLock { $0 } == [.away])
    }

    @Test func aPageThatAsksForeverGetsNoMore() async {
        let maker = Maker()
        maker.gate.withLock { $0 = false }
        let relay = MapRelay(maker, pause: .zero) { _ in }
        let flood = Task { await Self.ask(relay, (0..<900).map(Self.square)) }
        try? await Task.sleep(for: .milliseconds(100))
        maker.gate.withLock { $0 = true }
        let found = await flood.value
        #expect(found.count { $0 == .failure(.away) } == 300 && maker.count == 600)
    }
}
