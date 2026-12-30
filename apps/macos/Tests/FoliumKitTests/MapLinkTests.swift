import FoliumMapTiler
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// What Folium makes of the answers of its service for the map, which are not to be trusted (ADR 028).
struct MapLinkTests {
    static let piece = MapPiece.squares(set: "v4")
    static let picture = Data("a piece".utf8)

    /// Asks a service that gives these answers, one list for each question.
    func ask(_ answers: [[MapLink.Reply]], patience: Duration = .seconds(20)) async -> (Result<Data, MapTilerProblem>, asked: Int) {
        let left = Mutex(answers)
        let link = MapLink(patience: patience, ask: { _, reply in
            for answer in left.withLock({ $0.isEmpty ? [] : $0.removeFirst() }) { reply(answer) }
        }, end: {})
        let result: Result<Data, MapTilerProblem>
        do { result = .success(try await link.piece(Self.piece)) } catch { result = .failure(error) }
        return (result, answers.count - left.withLock(\.count))
    }

    @Test func aPieceIsHandedOnAsItIsAndAnEmptyOneToo() async {
        for data in [Self.picture, Data()] { #expect(await ask([[.answered(data, 0)]]).0 == .success(data)) }
    }

    @Test func nothingAndTooMuchAreNotHandedOn() async {
        for data in [nil, Data(count: 8_000_001)] { #expect(await ask([[.answered(data, 0)]]).0 == .failure(.unreadable), "\(data?.count ?? -1)") }
    }

    @Test func eachProblemKeepsItsName() async {
        for problem in [MapTilerProblem.refused, .tooMany, .nothingThere, .away, .limited, .unreadable, .notAllowed] {
            #expect(await ask([[.answered(nil, problem.rawValue)]]).0 == .failure(problem))
        }
        #expect(await ask([[.answered(Self.picture, 99)]]).0 == .failure(.away))
    }

    @Test func aServiceThatWasStoppedIsAskedOnceMore() async {
        var answer = await ask([[.interrupted], [.answered(Self.picture, 0)]])
        #expect(answer == (.success(Self.picture), 2))
        answer = await ask([[.interrupted], [.interrupted], [.answered(Self.picture, 0)]])
        #expect(answer == (.failure(.away), 2))
        answer = await ask([[.gone], [.answered(Self.picture, 0)]])
        #expect(answer == (.failure(.away), 1))
    }

    @Test func theFirstOfSeveralAnswersCountsAndNoAnswerEndsToo() async {
        #expect(await ask([[.answered(Self.picture, 0), .gone, .interrupted]]).0 == .success(Self.picture))
        #expect(await ask([[]], patience: .milliseconds(20)).0 == .failure(.away))
    }
}
