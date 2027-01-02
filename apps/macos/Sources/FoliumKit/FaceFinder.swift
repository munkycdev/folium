import FoliumBindings
import FoliumLink
import Foundation

/// What came of asking for the collection of faces.
public enum FaceStart: Equatable, Sendable {
    /// It is called this.
    case ready(String)
    /// This macOS cannot do it.
    case oldSystem
    case later
}

/// What came of looking at a picture.
public enum FaceSight: Equatable, Sendable {
    case faces(SightedFaces)
    /// It can do nothing with this one. Another picture may go well.
    case failed
    /// It was busy or failed. That says nothing about the picture.
    case later
}

/// Looks for faces and puts those of one person together (ADR 045). In checks somebody else than the service in the bundle does it.
public protocol FaceFinder: Sendable {
    func begin() async -> FaceStart
    func look(at jpeg: Data, name: String) async -> FaceSight
    /// Each face with its group. Nothing if it went wrong.
    func group() async -> [GroupedFace]?
    /// Empties the collection for good.
    func forget() async -> Bool
}

#if canImport(ObjectiveC)
    /// The service in the bundle, which alone may use what macOS has for faces.
    public final class FaceLink: FaceFinder, @unchecked Sendable {
        // macOS allows the use of a connection from any thread. It starts the service again if that has ended.
        private let connection: NSXPCConnection
        private static let (patience, longPatience) = (Duration.seconds(60), Duration.seconds(1800))

        public init(service: String) {
            connection = NSXPCConnection(serviceName: service)
            connection.remoteObjectInterface = NSXPCInterface(with: FaceService.self)
            connection.resume()
        }

        deinit { connection.invalidate() }

        public func begin() async -> FaceStart {
            await once(.later, within: Self.patience) { service, end in
                service.begin { name, fault in end(name.map(FaceStart.ready) ?? (fault == FaceFault.oldSystem.rawValue ? .oldSystem : .later)) }
            }
        }

        public func look(at jpeg: Data, name: String) async -> FaceSight {
            await once(.later, within: Self.patience) { service, end in
                service.look(jpeg, name: name) { found, fault in
                    let faces = found.flatMap { try? JSONDecoder().decode(SightedFaces.self, from: $0) }
                    end(faces.map(FaceSight.faces) ?? (fault == FaceFault.picture.rawValue ? .failed : .later))
                }
            }
        }

        public func group() async -> [GroupedFace]? {
            await once(nil, within: Self.longPatience) { service, end in
                service.group { groups, _ in end(groups.flatMap { try? JSONDecoder().decode([GroupedFace].self, from: $0) }) }
            }
        }

        public func forget() async -> Bool {
            await once(false, within: Self.patience) { service, end in
                service.forget { end($0 == FaceFault.none.rawValue) }
            }
        }

        private func once<Answer: Sendable>(_ silence: Answer, within patience: Duration,
                                            _ ask: (any FaceService, @escaping @Sendable (Answer) -> Void) -> Void) async -> Answer {
            await withCheckedContinuation { waiting in
                let once = Once(waiting)
                let service = connection.remoteObjectProxyWithErrorHandler { _ in once.end(silence) } as? any FaceService
                guard let service else { return once.end(silence) }
                ask(service) { once.end($0) }
                Task {
                    try? await Task.sleep(for: patience)
                    once.end(silence)
                }
            }
        }
    }
#endif
