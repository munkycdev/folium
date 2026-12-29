import FoliumLink
import Foundation
import Synchronization

#if canImport(ObjectiveC)
    extension Worker {
        /// Lets the service in the bundle start it (ADR 028). Nil if that does not work.
        init?(service: String) {
            let link = Link(service)
            guard let (asks, answers) = link.start() else {
                link.end()
                return nil
            }
            self.init(asks: asks, answers: answers, stop: { link.end() }, process: nil)
        }
    }

    /// One connection, which is one running program. macOS allows its use from any thread.
    private final class Link: @unchecked Sendable {
        private let connection: NSXPCConnection

        init(_ service: String) {
            connection = NSXPCConnection(serviceName: service)
            connection.remoteObjectInterface = NSXPCInterface(with: DevelopService.self)
            connection.resume()
        }

        func start() -> (FileHandle, FileHandle)? {
            let got = Mutex<(FileHandle, FileHandle)?>(nil)
            let now = connection.synchronousRemoteObjectProxyWithErrorHandler { _ in } as? any DevelopService
            now?.start { asks, answers in
                if let asks, let answers { got.withLock { $0 = (asks, answers) } }
            }
            // As long as this has no answer, macOS leaves the service alone.
            (connection.remoteObjectProxyWithErrorHandler { _ in } as? any DevelopService)?.wait {}
            return got.withLock { $0 }
        }

        func end() { connection.invalidate() }
    }
#endif
