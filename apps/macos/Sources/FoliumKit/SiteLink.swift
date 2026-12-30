import FoliumBindings
import FoliumLink
import Foundation
import Synchronization

/// The key of this Mac, as the site has to know it.
public enum SiteKey: Equatable, Sendable {
    case key(String)
    /// This Mac has no security chip.
    case noChip
    /// The key that is there can't be used, such as after a move to another Mac.
    case unusable
    /// The part of Folium that sends does not answer.
    case unknown
}

/// Takes questions to the site. In checks somebody else than the service in the bundle does.
public protocol SiteLine: Sendable {
    /// Nil if nobody knows whether it arrived.
    func ask(_ question: SiteQuestion) async -> SiteReply?
    /// Something more important waits, so a picture that is on its way is let go.
    func dropPicture()
    func key() async -> SiteKey
}

/// The answer to one question, given once however many come.
final class Once<Answer: Sendable>: Sendable {
    private let waiting: Mutex<CheckedContinuation<Answer, Never>?>

    init(_ waiting: CheckedContinuation<Answer, Never>) { self.waiting = Mutex(waiting) }

    func end(_ answer: Answer) {
        let waiting = waiting.withLock { now in
            defer { now = nil }
            return now
        }
        waiting?.resume(returning: answer)
    }
}

#if canImport(ObjectiveC)
    /// The site by way of the service in the bundle, because Folium itself can't go online (ADR 030).
    public final class SiteLink: SiteLine, @unchecked Sendable {
        // macOS allows the use of a connection from any thread.
        private let connection: NSXPCConnection
        /// Longer than the service gives the site, so it only counts when the service itself is stuck.
        private static let patience = Duration.seconds(660)

        public init(service: String) {
            connection = NSXPCConnection(serviceName: service)
            connection.remoteObjectInterface = NSXPCInterface(with: SiteService.self)
            connection.resume()
        }

        deinit { connection.invalidate() }

        public func ask(_ question: SiteQuestion) async -> SiteReply? {
            await once(nil) { service, end in
                let reply: @Sendable (Int, Data?) -> Void = { status, body in
                    end(UInt16(exactly: status).flatMap { $0 == 0 ? nil : SiteReply(status: $0, body: body ?? Data()) })
                }
                switch question {
                case .look: service.look(reply)
                case .read(let number): service.read(number, reply)
                case .addEntry(let number, let text): service.addEntry(number, text: text, reply)
                case .getPicture(let name): service.getPicture(name, reply)
                case .addPicture(let name, let picture): service.addPicture(name, picture, reply)
                }
            }
        }

        public func dropPicture() { (connection.remoteObjectProxyWithErrorHandler { _ in } as? any SiteService)?.dropPicture() }

        public func key() async -> SiteKey {
            await once(.unknown) { service, end in
                service.key { key, fault in
                    end(key.map(SiteKey.key) ?? (fault == SiteKeyFault.noChip.rawValue ? .noChip : .unusable))
                }
            }
        }

        /// An error of the connection says as little about what arrived as silence does.
        private func once<Answer: Sendable>(_ silence: Answer, _ ask: (any SiteService, @escaping @Sendable (Answer) -> Void) -> Void) async -> Answer {
            await withCheckedContinuation { waiting in
                let once = Once(waiting)
                let service = connection.remoteObjectProxyWithErrorHandler { _ in once.end(silence) } as? any SiteService
                guard let service else { return once.end(silence) }
                ask(service) { once.end($0) }
                Task {
                    try? await Task.sleep(for: Self.patience)
                    once.end(silence)
                }
            }
        }
    }
#endif
