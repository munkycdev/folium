import FoliumLink
import FoliumMapTiler
import Foundation
import Synchronization

/// The map of MapTiler in the installed app. It cannot go online itself, and has the service in its bundle ask (ADR 028).
public final class MapLink: MapPieces {
    /// How a question to the service ends.
    enum Reply: Sendable {
        case answered(Data?, Int)
        /// macOS has stopped the service, and starts it again for the next question.
        case interrupted
        /// The connection is closed, or nobody answered.
        case gone
    }
    typealias Question = @Sendable (MapPiece, @escaping @Sendable (Reply) -> Void) -> Void

    private let ask: Question
    private let end: @Sendable () -> Void
    private let patience: Duration

    /// `patience` is longer than the half minute that the service gives MapTiler, so it only counts when the service itself
    /// is stuck.
    init(patience: Duration = .seconds(40), ask: @escaping Question, end: @escaping @Sendable () -> Void) {
        (self.patience, self.ask, self.end) = (patience, ask, end)
    }

    public func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data {
        var reply = await once(piece)
        if case .interrupted = reply { reply = await once(piece) }
        guard case .answered(let data, let number) = reply else { throw .away }
        guard number == 0 else { throw MapTilerProblem(rawValue: number) ?? .away }
        guard let data, data.count <= Self.largest else { throw .unreadable }
        return data
    }

    /// Folium hands on what comes without looking at what it is. The page of the map reads it.
    private static let largest = 8_000_000

    public func close() { end() }

    private func once(_ piece: MapPiece) async -> Reply {
        await withCheckedContinuation { waiting in
            let turn = Turn(waiting)
            ask(piece) { turn.end($0) }
            Task { [patience] in
                try? await Task.sleep(for: patience)
                turn.end(.gone)
            }
        }
    }
}

/// The answer to one question, given once however many come.
private final class Turn: Sendable {
    private let waiting: Mutex<CheckedContinuation<MapLink.Reply, Never>?>

    init(_ waiting: CheckedContinuation<MapLink.Reply, Never>) { self.waiting = Mutex(waiting) }

    func end(_ reply: MapLink.Reply) {
        let waiting = waiting.withLock { now in
            defer { now = nil }
            return now
        }
        waiting?.resume(returning: reply)
    }
}

#if canImport(ObjectiveC)
    extension MapLink {
        /// Nil if this cannot be a key. Then the service hears nothing of it.
        public convenience init?(service: String, key: String) {
            guard MapTiler.isKey(key) else { return nil }
            let line = Line(service)
            self.init(ask: { piece, reply in line.ask(piece, key, reply) }, end: { line.connection.invalidate() })
        }
    }

    /// The key for the map of the installed app. Its service keeps it in the Keychain.
    public struct MapKeyLink: MapKeyPlace {
        /// macOS did not let the service do it, or there is no service.
        struct Refusal: Error {}

        private let service: String
        public init(service: String) { self.service = service }

        public func read() throws -> String? {
            try ask { service, answer in service.readKey { answer($1 ? .some($0) : nil) } }
        }

        public func keep(_ key: String) throws {
            try ask { service, answer in service.keepKey(key) { answer($0 ? () : nil) } }
        }

        public func forget() throws {
            try ask { service, answer in service.forgetKey { answer($0 ? () : nil) } }
        }

        /// Waits for the answer, as the Keychain itself does.
        private func ask<Answer: Sendable>(_ question: (any MapService, @escaping @Sendable (Answer?) -> Void) -> Void) throws -> Answer {
            let line = Line(service)
            defer { line.connection.invalidate() }
            let got = Mutex<Answer?>(nil)
            guard let service = line.connection.synchronousRemoteObjectProxyWithErrorHandler({ _ in }) as? any MapService else { throw Refusal() }
            question(service) { answer in got.withLock { $0 = answer } }
            guard let answer = got.withLock({ $0 }) else { throw Refusal() }
            return answer
        }
    }

    /// One connection. macOS allows its use from any thread.
    private final class Line: @unchecked Sendable {
        let connection: NSXPCConnection

        init(_ service: String) {
            connection = NSXPCConnection(serviceName: service)
            connection.remoteObjectInterface = NSXPCInterface(with: MapService.self)
            connection.resume()
        }

        func ask(_ piece: MapPiece, _ key: String, _ reply: @escaping @Sendable (MapLink.Reply) -> Void) {
            let service = connection.remoteObjectProxyWithErrorHandler { error in
                reply((error as? CocoaError)?.code == .xpcConnectionInterrupted ? .interrupted : .gone)
            }
            guard let service = service as? any MapService else { return reply(.gone) }
            service.piece(piece.name, key: key) { reply(.answered($0, $1)) }
        }
    }
#endif
