import FoliumBindings
import Foundation
import Synchronization

/// A Mac with folders that exist only here, for checks. Each can move, go away and make room for another.
public final class PretendFolders: Sendable {
    struct Inside {
        var folders: [Data: FoundFolder] = [:]
        var picks: [FoundFolder?] = []
        var known: [KnownFolder] = []
        var kept: [String: KeptWork] = [:]
        var opened: [String] = []
        var restored: [String] = []
        var copies: [String: KeptWork] = [:]
        var isDamaged = false
        var hasDialog = true
        var refusal: String?
        /// Whether macOS lets Folium read something at the moment.
        var isIn = false
    }

    private let inside = Mutex(Inside())
    private let make: @Sendable () throws -> Folium

    /// `make` gives what an opened folder shows.
    public init(make: @escaping @Sendable () throws -> Folium) { self.make = make }

    static func folder(_ name: String, _ identity: String? = nil, at path: String? = nil) -> FoundFolder {
        FoundFolder(path: path ?? "/Volumes/\(name)", name: name, identity: identity ?? name.lowercased(), bookmark: Data(name.utf8))
    }

    func change<T: Sendable>(_ change: @Sendable (inout Inside) -> sending T) -> T { inside.withLock { change(&$0) } }
    func pick(_ folder: FoundFolder?) {
        change { $0.picks.append(folder); if let folder { $0.folders[folder.bookmark] = folder } }
    }

    public var system: FolderSystem {
        var system = FolderSystem(
            pick: {
                guard self.change({ $0.hasDialog }) else { throw NoDialog() }
                return self.change { $0.picks.isEmpty ? nil : $0.picks.removeFirst() }
            },
            find: { bookmark in self.change { $0.folders[bookmark] } },
            enter: { bookmark in self.change { $0.isIn = $0.folders[bookmark] != nil; return $0.folders[bookmark] } },
            leave: { self.change { $0.isIn = false } },
            load: { self.change { $0.known } }, save: { known in self.change { $0.known = known } }, place: { "/own/" + $0 })
        system.kept = { place in self.change { $0.kept[place] ?? .nothing } }
        system.copy = { place in self.change { $0.copies[place] ?? .damaged } }
        system.renew = { place in self.change { $0.kept[place] = .catalog } }
        system.refusal = { _ in self.change { $0.refusal } }
        system.restore = { copy, place in self.change { $0.restored.append(copy); $0.kept[place] = .catalog } }
        system.open = { place, name, path in
            if let refusal = self.change({ $0.refusal }) { throw FoliumError.Refused(message: refusal) }
            if self.change({ $0.isDamaged }) { throw FoliumError.Damaged(message: "Your catalog is damaged. Nothing was changed.") }
            self.change { $0.opened.append("\(place) \(name) \(path ?? "-")"); $0.kept[place] = .catalog }
            return try self.make()
        }
        return system
    }

    var opened: [String] { change { $0.opened } }

    // MARK: For the window

    /// The folder that the window starts with, as if it had been open before.
    public func rememberOne() {
        change {
            let photos = Self.folder("Photos")
            $0.folders[photos.bookmark] = photos
            $0.known = [KnownFolder(place: "photos", name: "Photos", identity: "photos", bookmark: photos.bookmark, hasCatalog: true)]
            $0.kept["/own/photos"] = .catalog
        }
    }

    /// What the next dialog gives back.
    public func willPick(_ what: String) {
        switch what {
        case "folder": pick(Self.folder("Photos"))
        case "another": pick(Self.folder("Lakes"))
        case "moved": pick(Self.folder("Travels"))
        case "network":
            pick(Self.folder("Server"))
            change { $0.refusal = "This folder is on another computer. Folium reads folders on this Mac and on its disks." }
        default: pick(nil)
        }
        if what != "network" { change { $0.refusal = nil } }
    }

    /// The folder leaves, comes back, or finds another one in its place.
    public func move(_ what: String) {
        let photos = Self.folder("Photos")
        change {
            switch what {
            case "away": $0.folders[photos.bookmark] = nil
            case "other": $0.folders[photos.bookmark] = Self.folder("Photos", "another")
            default: $0.folders[photos.bookmark] = photos
            }
        }
    }

    /// What Folium finds of its own work when it starts.
    public func willStart(_ how: String) {
        rememberOne()
        change {
            switch how {
            case "restore": $0.kept["/own/photos"] = .onlyCopy(path: "/copy", taken: 1_798_000_000)
            case "lost": $0.kept["/own/photos"] = .damaged
            default: $0.refusal = "Folium is open already, and only one can keep your work."
            }
        }
    }
}
