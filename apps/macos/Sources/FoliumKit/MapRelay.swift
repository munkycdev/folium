import FoliumMapTiler
import Foundation

/// Who gives the pieces of the map. In checks somebody else than MapTiler does.
public protocol MapPieces: Sendable {
    func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data
    func close()
}

extension MapTiler: MapPieces {}

/// Stands between the page that draws the map and the part that goes online. Every piece counts at MapTiler, so each is asked
/// for once and kept in memory, and one that the map only flies over is not asked for at all.
public actor MapRelay {
    /// What came and what did not, for whoever decides whether the map stays.
    public struct Account: Equatable, Sendable {
        /// Squares that arrived.
        public var squares = 0
        /// Why the last piece did not come, if it is not just missing.
        public var trouble: MapTilerProblem?
        /// How many in a row did not come because nobody answered.
        var away = 0
    }

    private struct Limits { let atOnce, waiting, bytes: Int }
    private static let most = Limits(atOnce: 8, waiting: 600, bytes: 150_000_000)

    private let service: any MapPieces
    private let pause: Duration
    /// Hears of trouble that ends the map.
    private let end: @Sendable (MapTilerProblem) -> Void

    private var stored: [MapPiece: Data] = [:]
    private var order: [MapPiece] = []
    private var bytes = 0
    /// What MapTiler does not have.
    private var absent: [MapPiece: MapTilerProblem] = [:]
    private var asking: [MapPiece: Task<Result<Data, MapTilerProblem>, Never>] = [:]
    private var running = 0
    private var turns: [CheckedContinuation<Void, Never>] = []
    private var open = 0
    public private(set) var account = Account()

    public init(_ service: any MapPieces, pause: Duration = .milliseconds(150), end: @escaping @Sendable (MapTilerProblem) -> Void) {
        (self.service, self.pause, self.end) = (service, pause, end)
    }

    /// Whoever is cancelled while waiting gets `away`, and nothing is asked for on their account.
    public func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data {
        if let known = stored[piece] { return known }
        guard open < Self.most.waiting else { throw .away }
        open += 1
        defer { open -= 1 }
        // The map passes through many steps on its way, and the page drops what it has passed.
        if case .square = piece, asking[piece] == nil { try? await Task.sleep(for: pause) }
        while running >= Self.most.atOnce, stored[piece] == nil, absent[piece] == nil, asking[piece] == nil, !Task.isCancelled {
            await withCheckedContinuation { turns.append($0) }
        }
        // Whoever was called and needs no turn hands it to the next one.
        if stored[piece] != nil || absent[piece] != nil || asking[piece] != nil || Task.isCancelled { next() }
        if let known = stored[piece] { return known }
        if let problem = absent[piece] { throw problem }
        if let question = asking[piece] { return try await question.value.get() }
        guard !Task.isCancelled else { throw .away }
        running += 1
        let question = Task { await Self.ask(service, piece) }
        asking[piece] = question
        let answer = await question.value
        (running, asking[piece]) = (running - 1, nil)
        take(answer, for: piece)
        next()
        return try answer.get()
    }

    private static func ask(_ service: any MapPieces, _ piece: MapPiece) async -> Result<Data, MapTilerProblem> {
        do throws(MapTilerProblem) { return .success(try await service.piece(piece)) } catch { return .failure(error) }
    }

    private func next() { if !turns.isEmpty { turns.removeFirst().resume() } }

    private func take(_ answer: Result<Data, MapTilerProblem>, for piece: MapPiece) {
        switch answer {
        case .success(let data):
            account.away = 0
            if case .square = piece { account.squares += 1 }
            store(data, piece)
        case .failure(let problem):
            switch problem {
            // A map can do without one of its parts. That it has none at all is seen when it is drawn.
            case .nothingThere, .unreadable, .notAllowed:
                absent[piece] = problem
                if problem != .nothingThere { account.trouble = problem }
            case .away:
                (account.trouble, account.away) = (.away, account.away + 1)
                // One lost piece is no reason to leave.
                if account.away == 6 { end(.away) }
            case .refused, .limited, .tooMany:
                account.trouble = problem
                end(problem)
            }
        }
    }

    private func store(_ data: Data, _ piece: MapPiece) {
        guard stored.updateValue(data, forKey: piece) == nil else { return }
        order.append(piece)
        bytes += data.count
        while bytes > Self.most.bytes, order.count > 1 { bytes -= stored.removeValue(forKey: order.removeFirst())?.count ?? 0 }
    }
}
