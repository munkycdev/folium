import FoliumBindings
import FoliumLink
import Foundation

/// What became of the window for a new file.
public enum SavePick: Equatable, Sendable {
    /// The whole path of a file that is not there yet.
    case place(String)
    case cancelled
    /// Nothing was made, and why.
    case failed(String)
}

/// How making the file ended.
public enum SaveEnd: Equatable, Sendable {
    /// It is there, was read back and compared.
    case done
    /// Something has that name now. It was left alone.
    case taken
    /// The disk has too little room.
    case full
    /// The folder is not there any more, or is another one.
    case moved
    /// Nothing was made, and why.
    case failed(String)
    /// A file was begun and is not good.
    case broken
    /// Whoever makes it does not answer any more.
    case unknown
}

/// Makes one new file where somebody picks a place. Each one is used once. In checks somebody else than the service in the
/// bundle does it.
public protocol SaveLine: Sendable {
    func pick(_ picture: Data, checksum: String, name: String, start: String) async -> SavePick
    func write(disk: UInt64, folder: UInt64) async -> SaveEnd
    /// Nothing more is wanted. A window that is open closes, and a file that is being made is finished.
    func end()
}

/// What the installed app needs to save an export (ADR 039, part two).
public struct SaveDesk: Sendable {
    public var line: @MainActor @Sendable () -> any SaveLine
    /// The folder of the person. In the installed app the usual question gives its own container.
    public var home: String
    /// The folders with photos that Folium was ever given. Nothing is saved there.
    public var photos: @MainActor @Sendable () -> [String]
    /// Lets the window of the other program have the keys.
    public var handOver: @MainActor @Sendable () -> Void

    public init(line: @escaping @MainActor @Sendable () -> any SaveLine, home: String, photos: @escaping @MainActor @Sendable () -> [String],
                handOver: @escaping @MainActor @Sendable () -> Void = {}) {
        (self.line, self.home, self.photos, self.handOver) = (line, home, photos, handOver)
    }
}

#if canImport(ObjectiveC)
    /// The service in the bundle, which alone may make a file, and only where somebody picks a place.
    public final class SaveLink: SaveLine, @unchecked Sendable {
        // macOS allows the use of a connection from any thread.
        private let connection: NSXPCConnection
        /// Making a file takes a second. A disk that sleeps or is slow takes longer.
        private static let patience = Duration.seconds(120)

        public init(service: String) {
            connection = NSXPCConnection(serviceName: service)
            connection.remoteObjectInterface = NSXPCInterface(with: SaveService.self)
            connection.resume()
        }

        deinit { connection.invalidate() }

        public func end() { connection.invalidate() }

        public func pick(_ picture: Data, checksum: String, name: String, start: String) async -> SavePick {
            let silence = SavePick.failed("the part of Folium that saves does not answer")
            return await once(silence) { service, end in
                service.pick(picture, checksum: checksum, name: name, start: start) { place, fault in
                    switch SaveFault(rawValue: fault) {
                    case .cancelled: end(.cancelled)
                    case .damaged: end(.failed("the picture did not arrive whole"))
                    case .noWindow: end(.failed("macOS did not open its window for saving"))
                    default: end(place.map(SavePick.place) ?? silence)
                    }
                }
            }
        }

        public func write(disk: UInt64, folder: UInt64) async -> SaveEnd {
            await once(.unknown, within: Self.patience) { service, end in
                service.write(disk: disk, folder: folder) { fault in
                    switch SaveFault(rawValue: fault) {
                    case .some(.none): end(.done)
                    case .taken: end(.taken)
                    case .full: end(.full)
                    case .moved: end(.moved)
                    case .link: end(.failed("the way there leads through a link, so choose the folder itself"))
                    case .refused: end(.failed("macOS does not let Folium write there"))
                    case .broken: end(.broken)
                    case .cancelled, .damaged, .noWindow, .other: end(.failed("macOS gave no reason"))
                    case nil: end(.unknown)
                    }
                }
            }
        }

        private func once<Answer: Sendable>(_ silence: Answer, within patience: Duration? = nil,
                                            _ ask: (any SaveService, @escaping @Sendable (Answer) -> Void) -> Void) async -> Answer {
            await withCheckedContinuation { waiting in
                let once = Once(waiting)
                let service = connection.remoteObjectProxyWithErrorHandler { _ in once.end(silence) } as? any SaveService
                guard let service else { return once.end(silence) }
                ask(service) { once.end($0) }
                // Whoever looks for a folder may take as long as they like.
                guard let patience else { return }
                Task {
                    try? await Task.sleep(for: patience)
                    once.end(silence)
                }
            }
        }
    }
#endif
