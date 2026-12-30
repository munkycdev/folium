import FoliumLink
import FoliumMapTiler
import Foundation
import Synchronization

/// Where the key is. A rehearsal has a name of its own, and so has a Folium that was started from its source.
let keychain = MapKeychain(service: Bundle.main.bundleIdentifier == "me.folium.app.map" ? "Folium app MapTiler key"
                           : "MapTiler key for \(Bundle.main.bundleIdentifier ?? "nobody")")

/// Asks MapTiler for one connection, and ends what is under way when Folium lets go of it.
final class Map: NSObject, MapService, Sendable {
    private enum State { case new, asking(MapTiler, key: String), over }
    private let state = Mutex(State.new)

    func piece(_ name: String, key: String, _ reply: @escaping @Sendable (Data?, Int) -> Void) {
        // A name that stands for nothing is not asked for.
        guard let piece = MapPiece(name) else { return reply(nil, MapTilerProblem.nothingThere.rawValue) }
        guard let tiler = tiler(for: key) else { return reply(nil, MapTilerProblem.away.rawValue) }
        Task {
            do throws(MapTilerProblem) { reply(try await tiler.piece(piece), 0) } catch { reply(nil, error.rawValue) }
        }
    }

    func readKey(_ reply: @escaping @Sendable (String?, Bool) -> Void) {
        do { reply(try keychain.read(), true) } catch { reply(nil, false) }
    }

    func keepKey(_ key: String, _ reply: @escaping @Sendable (Bool) -> Void) { reply((try? keychain.keep(key)) != nil) }

    func forgetKey(_ reply: @escaping @Sendable (Bool) -> Void) { reply((try? keychain.forget()) != nil) }

    private func tiler(for key: String) -> MapTiler? {
        state.withLock { state in
            switch state {
            case .asking(let tiler, key): return tiler
            case .new:
                guard let tiler = MapTiler(key: key) else { return nil }
                state = .asking(tiler, key: key)
                return tiler
            case .asking, .over: return nil
            }
        }
    }

    func stop() {
        state.withLock { state in
            if case .asking(let tiler, _) = state { tiler.close() }
            state = .over
        }
    }
}

final class Door: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let map = Map()
        connection.exportedInterface = NSXPCInterface(with: MapService.self)
        connection.exportedObject = map
        connection.invalidationHandler = { map.stop() }
        connection.resume()
        return true
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
