import FoliumLink
import FoliumMapTiler
import Foundation
import Synchronization

/// The map of MapTiler in the installed app. It cannot go online itself, and has the service in its bundle ask (ADR 028).
public final class MapLink: MapPictures {
    /// How a question to the service ends.
    enum Reply: Sendable {
        case answered(Data?, Int)
        /// macOS has stopped the service, and starts it again for the next question.
        case interrupted
        /// The connection is closed, or nobody answered.
        case gone
    }
    typealias Question = @Sendable (MapTile, @escaping @Sendable (Reply) -> Void) -> Void

    private let ask: Question
    private let end: @Sendable () -> Void
    private let patience: Duration

    /// `patience` is longer than the service gives MapTiler for the style and a square, half a minute each, so it only
    /// counts when the service itself is stuck.
    init(patience: Duration = .seconds(70), ask: @escaping Question, end: @escaping @Sendable () -> Void) {
        (self.patience, self.ask, self.end) = (patience, ask, end)
    }

    public func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data {
        var reply = await once(tile)
        if case .interrupted = reply { reply = await once(tile) }
        guard case .answered(let picture, let number) = reply else { throw .away }
        guard number == 0 else { throw MapTilerProblem(rawValue: number) ?? .away }
        guard let picture, Self.isSquare(picture) else { throw .away }
        return picture
    }

    public func close() { end() }

    private func once(_ tile: MapTile) async -> Reply {
        await withCheckedContinuation { waiting in
            let turn = Turn(waiting)
            ask(tile) { turn.end($0) }
            Task { [patience] in
                try? await Task.sleep(for: patience)
                turn.end(.gone)
            }
        }
    }

    /// Whether this is a PNG of 512 by 512, looked at before anything draws it. What comes from outside is not
    /// trusted because the service has looked at it too.
    static func isSquare(_ data: Data) -> Bool {
        let head: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 2, 0, 0, 0, 2, 0]
        return data.count <= 2_000_000 && data.starts(with: head)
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
            self.init(ask: { tile, reply in line.ask(tile, key, reply) }, end: { line.connection.invalidate() })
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

        func ask(_ tile: MapTile, _ key: String, _ reply: @escaping @Sendable (MapLink.Reply) -> Void) {
            let service = connection.remoteObjectProxyWithErrorHandler { error in
                reply((error as? CocoaError)?.code == .xpcConnectionInterrupted ? .interrupted : .gone)
            }
            guard let service = service as? any MapService else { return reply(.gone) }
            service.picture(zoom: tile.zoom, column: tile.column, row: tile.row, key: key) { reply(.answered($0, $1)) }
        }
    }
#endif
