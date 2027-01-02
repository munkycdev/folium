import AppKit
import FoliumKit
import Security
import Synchronization

/// The app that somebody installs, which macOS lets read one picked folder and nothing else (ADR 028).
@MainActor
enum InstalledApp {
    private static let identifier = Bundle.main.bundleIdentifier ?? ""
    /// Everything it may do. `guard/boundaries.py` compares the same three with what the app is signed with.
    private static let rights: Set = ["com.apple.security.app-sandbox", "com.apple.security.files.user-selected.read-only",
                                      "com.apple.security.files.bookmarks.app-scope"]
    /// Folium started from its source has no bundle, and shows made up photos.
    static let isThis = identifier == "me.folium.app" || isRehearsal
    /// The same app under another name, which `tools/bundle.py` tries with made up photos.
    static let isRehearsal = identifier.hasPrefix("me.folium.rehearsal.")

    /// The part of it that may ask MapTiler for the map, and nothing else (ADR 028).
    static let mapService = identifier + ".map"
    /// The part that looks for faces in small pictures, and for that alone (ADR 045).
    static let facesService = identifier + ".faces"

    /// The part of it that sends shared albums to Folium's own site and holds the key for that (ADR 030).
    static let shares = SharesSystem(place: place(SharesSystem.name), line: SiteLink(service: identifier + ".send"))

    /// The part of it that saves an export where somebody picks a place (ADR 039). In this app the usual question for the home
    /// folder gives a place inside the container, so macOS's list of users is asked.
    static func desk(_ own: OwnFolder) -> SaveDesk {
        SaveDesk(line: { SaveLink(service: identifier + ".save") }, home: getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "/nowhere",
                 photos: { own.photoFolders }, handOver: { NSApp.yieldActivation(toApplicationWithBundleIdentifier: identifier + ".save") })
    }

    /// Why this app must not open anything. Nil if macOS holds it to these rights.
    static func refusal() -> String? {
        var code: SecCode?
        var still: SecStaticCode?
        var about: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &about) == errSecSuccess,
              let given = (about as? [CFString: Any])?[kSecCodeInfoEntitlementsDict] as? [String: Any],
              Set(given.keys) == rights, given.values.allSatisfy({ $0 as? Bool == true }),
              // Inside the sandbox this is a folder of its own.
              NSHomeDirectory().hasSuffix("/Library/Containers/\(identifier)/Data")
        else { return "macOS does not keep this copy of Folium from changing files, so it opens none. Install it again." }
        // A file that is only in a cloud stays there. Whoever reads it gets an error, and it is not fetched.
        guard setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
        else { return "macOS does not keep this copy of Folium from downloading files, so it opens none." }
        return nil
    }

    /// Everything that Folium keeps, for somebody who looks for it in a backup.
    static let container = "~/Library/Containers/\(identifier)"
    /// The part of that which `place` is in.
    static let keeps = container + "/Data/Library/Application Support/Folium"

    /// Folium's own place, which macOS keeps apart from everything else.
    nonisolated static func place(_ name: String) -> String {
        URL.applicationSupportDirectory.appending(path: "Folium").appending(path: name).path(percentEncoded: false)
    }
}

/// What somebody answered. If macOS drops its dialog without a word, Folium does not wait for ever.
@MainActor
private final class Answer {
    private var asked: CheckedContinuation<NSApplication.ModalResponse, Never>?

    init(_ asked: CheckedContinuation<NSApplication.ModalResponse, Never>) { self.asked = asked }

    func give(_ answer: NSApplication.ModalResponse) {
        asked?.resume(returning: answer)
        asked = nil
    }

    deinit { asked?.resume(returning: .abort) }
}

/// The dialog of macOS for picking a folder, and what macOS remembers about one. Nothing else gives Folium a folder.
final class FolderAccess: Sendable {
    private static let list = "folders"
    /// The folder that macOS lets Folium read now.
    private let open = Mutex<URL?>(nil)

    var system: FolderSystem {
        FolderSystem(
            pick: { try await Self.pick() },
            find: { self.look($0, stays: false) },
            enter: { self.look($0, stays: true) },
            leave: { self.leave() },
            load: { UserDefaults.standard.data(forKey: Self.list).flatMap { try? JSONDecoder().decode([KnownFolder].self, from: $0) } ?? [] },
            save: { UserDefaults.standard.set(try? JSONEncoder().encode($0), forKey: Self.list) },
            place: { InstalledApp.place($0) })
    }

    @MainActor private static func pick() async throws -> FoundFolder? {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection, panel.canCreateDirectories) = (true, false, false, false)
        panel.message = "Pick the folder or disk with your photos. Folium reads what is in it and below, and changes nothing."
        panel.prompt = "Show these photos"
        // A dialog belongs to a window that is on the screen.
        for _ in 0..<50 where NSApp.mainWindow?.isVisible != true { try? await Task.sleep(for: .milliseconds(100)) }
        let answer = await withCheckedContinuation { asked in
            let answer = Answer(asked)
            if let window = NSApp.mainWindow, window.isVisible {
                panel.beginSheetModal(for: window) { answer.give($0) }
            } else {
                panel.begin { answer.give($0) }
            }
        }
        guard answer != .abort else { throw NoDialog() }
        guard answer == .OK, let url = panel.url else { return nil }
        return about(url)
    }

    private func look(_ bookmark: Data, stays: Bool) -> FoundFolder? {
        var isStale = false
        // Nobody is asked for a password, and no disk is woken up for this.
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &isStale),
              url.startAccessingSecurityScopedResource() else { return nil }
        let found = Self.about(url, isStale ? nil : bookmark)
        guard stays, found != nil else {
            url.stopAccessingSecurityScopedResource()
            return found
        }
        let before = open.withLock { now in
            defer { now = url }
            return now
        }
        before?.stopAccessingSecurityScopedResource()
        return found
    }

    private func leave() {
        let before = open.withLock { now in
            defer { now = nil }
            return now
        }
        before?.stopAccessingSecurityScopedResource()
    }

    /// Which folder this is. `bookmark` is made anew where macOS says that it is out of date.
    private static func about(_ url: URL, _ bookmark: Data? = nil) -> FoundFolder? {
        let path = url.path(percentEncoded: false)
        var status = stat()
        guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
              let disk = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey, .volumeNameKey, .volumeTotalCapacityKey,
                                                           .volumeSupportsPersistentIDsKey, .localizedNameKey]),
              let top = disk.volume?.path(percentEncoded: false),
              let bookmark = bookmark ?? (try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]))
        else { return nil }
        let plain = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        let root = top.hasSuffix("/") ? top : top + "/"
        let below = plain + "/" == root || plain == top ? "" : plain.hasPrefix(root) ? String(plain.dropFirst(root.count)) : plain
        let facts = FolderFacts(volume: disk.volumeUUIDString, volumeName: disk.volumeName ?? "", volumeSize: disk.volumeTotalCapacity ?? 0,
                                number: disk.volumeSupportsPersistentIDs == true ? UInt64(status.st_ino) : nil, below: below)
        return FoundFolder(path: plain, name: disk.localizedName ?? url.lastPathComponent, identity: facts.identity, bookmark: bookmark)
    }

    /// Lets go of a disk before macOS ejects it.
    @MainActor static func watchDisks(for own: OwnFolder) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { note in
            guard let disk = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path(percentEncoded: false) else { return }
            MainActor.assumeIsolated { own.willUnmount(disk) }
        }
    }
}
