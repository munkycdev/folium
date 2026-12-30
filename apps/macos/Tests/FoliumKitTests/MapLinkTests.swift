import FoliumMapTiler
import Foundation
import Synchronization
import Testing

@testable import FoliumKit

/// What Folium makes of the answers of its service for the map, which are not to be trusted (ADR 028).
struct MapLinkTests {
    static let tile = MapTile(zoom: 3, column: 1, row: 2)
    static let picture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 2, 0, 0, 0, 2, 0, 8, 6])

    /// Asks a service that gives these answers, one list for each question.
    func ask(_ answers: [[MapLink.Reply]], patience: Duration = .seconds(20)) async -> (Result<Data, MapTilerProblem>, asked: Int) {
        let left = Mutex(answers)
        let link = MapLink(patience: patience, ask: { _, reply in
            for answer in left.withLock({ $0.isEmpty ? [] : $0.removeFirst() }) { reply(answer) }
        }, end: {})
        let result: Result<Data, MapTilerProblem>
        do { result = .success(try await link.picture(of: Self.tile)) } catch { result = .failure(error) }
        return (result, answers.count - left.withLock(\.count))
    }

    @Test func aPictureOfTheRightSizeIsHandedOn() async {
        #expect(await ask([[.answered(Self.picture, 0)]]).0 == .success(Self.picture))
    }

    @Test func nothingElseIsHandedOnToBeDrawn() async {
        var wide = Self.picture
        wide[18] = 0x40
        for data in [nil, Data(), Data("<html>".utf8), wide, Self.picture + Data(count: 2_000_000)] {
            #expect(await ask([[.answered(data, 0)]]).0 == .failure(.away), "\(data?.count ?? -1)")
        }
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
