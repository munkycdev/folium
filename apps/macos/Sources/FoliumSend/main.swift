import FoliumLink
import FoliumSite
import Foundation
import Synchronization

/// The key of this Mac, and the site. The wrapped key is in the settings of this service, which macOS keeps apart from
/// those of Folium. A key is never replaced, so one that the chip does not take stays there.
final class Sender: NSObject, SiteService, Sendable {
    private static let place = "publisher key"
    static let isRehearsal = Bundle.main.bundleIdentifier?.hasPrefix("me.folium.rehearsal.") == true
    private let ready = Mutex<(key: PublisherKey, site: Site)?>(nil)

    private func open() throws(PublisherKey.Fault) -> (key: PublisherKey, site: Site) {
        try ready.withLock { ready throws(PublisherKey.Fault) in
            if let ready { return ready }
            let settings = UserDefaults.standard
            let key = try PublisherKey.ofThisMac(settings.data(forKey: Self.place), isRehearsal: Self.isRehearsal) {
                settings.set($0, forKey: Self.place)
                // The site is told about this key once, so it has to be there after a crash too, and also if the disk was full.
                if settings.synchronize() { return true }
                // Nobody has seen it, and otherwise the next question would find it here and take it for one that is safe.
                settings.removeObject(forKey: Self.place)
                return false
            }
            let new = (key, Site(key))
            ready = new
            return new
        }
    }

    private func ask(_ request: SiteRequest, _ reply: @escaping @Sendable (Int, Data?) -> Void) {
        guard let site = try? open().site else { return reply(0, nil) }
        Task {
            let answer = await site.ask(request)
            reply(answer?.status ?? 0, answer?.body)
        }
    }

    func look(_ reply: @escaping @Sendable (Int, Data?) -> Void) { ask(.look, reply) }
    func read(_ number: UInt64, _ reply: @escaping @Sendable (Int, Data?) -> Void) { ask(.read(number), reply) }
    func addEntry(_ number: UInt64, text: String, _ reply: @escaping @Sendable (Int, Data?) -> Void) { ask(.addEntry(number, text), reply) }
    func getPicture(_ name: String, _ reply: @escaping @Sendable (Int, Data?) -> Void) { ask(.getPicture(name), reply) }
    func addPicture(_ name: String, _ picture: Data, _ reply: @escaping @Sendable (Int, Data?) -> Void) { ask(.addPicture(name, picture), reply) }
    func dropPicture() { ready.withLock { $0?.site }?.dropPicture() }

    func key(_ reply: @escaping @Sendable (String?, Int) -> Void) {
        do {
            reply(try open().key.publicHalf.base64EncodedString(), SiteKeyFault.none.rawValue)
        } catch {
            reply(nil, (error == .noChip ? SiteKeyFault.noChip : .unusable).rawValue)
        }
    }
}

/// One for all connections, so that there is one key.
let sender = Sender()

final class Door: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SiteService.self)
        connection.exportedObject = sender
        connection.resume()
        return true
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
