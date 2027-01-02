import AppKit
import CryptoKit
import FoliumLink
import UniformTypeIdentifiers

/// Makes one new file where somebody has just picked a place in the window of macOS, and ends (ADR 039, part two).
///
/// NEVER delete photos. macOS lets this program reach what is named in that window, also if that is an old photo. So it
/// refuses each name that is taken, and it has nothing that opens a file for changing, shortens, renames or removes one. The
/// guard keeps this file by its checksum.
@MainActor
final class Saver: NSObject, NSOpenSavePanelDelegate {
    private var picture = Data()
    private var checksum = ""
    /// What was picked. It is used once.
    private var place: String?
    private var isUsed = false

    func pick(_ picture: Data, _ checksum: String, _ name: String, _ start: String) -> (String?, SaveFault) {
        guard !isUsed else { return (nil, .other) }
        isUsed = true
        guard Self.sum(picture) == checksum else { return (nil, .damaged) }
        (self.picture, self.checksum) = (picture, checksum)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        app.activate()
        let panel = NSSavePanel()
        (panel.title, panel.prompt, panel.message) = ("Export", "Export", "Folium makes a new file here and replaces nothing.")
        (panel.allowedContentTypes, panel.nameFieldStringValue, panel.directoryURL) = ([.jpeg], name, URL(filePath: start))
        // Folium sets no tags, and the whole name is there to see.
        (panel.showsTagField, panel.isExtensionHidden, panel.canSelectHiddenExtension) = (false, false, false)
        panel.delegate = self
        // Without this menu nobody could paste a name, because the keys for that belong to a menu.
        let (bar, editing, edit) = (NSMenu(), NSMenuItem(), NSMenu(title: "Edit"))
        for (title, act, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                                  ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: act, keyEquivalent: key)
        }
        editing.submenu = edit
        bar.addItem(editing)
        app.mainMenu = bar
        let answer = panel.runModal()
        panel.orderOut(nil)
        if let folium = Bundle.main.bundleIdentifier.map({ String($0.dropLast(".save".count)) }) {
            app.yieldActivation(toApplicationWithBundleIdentifier: folium)
        }
        guard answer == .OK else { return (nil, answer == .cancel ? .cancelled : .noWindow) }
        guard let picked = panel.url?.path(percentEncoded: false) else { return (nil, .noWindow) }
        place = picked
        return (picked, .none)
    }

    /// Before macOS can ask whether to replace something. Whoever says yes there changes the old file, even if nobody writes.
    func panel(_ sender: Any, userEnteredFilename typed: String, confirmed: Bool) -> String? {
        guard confirmed else { return typed }
        // macOS would add `.jpeg` to a name without an ending, and everything else of Folium says `.jpg`.
        let name = [".jpg", ".jpeg"].contains { typed.lowercased().hasSuffix($0) } ? typed : typed + ".jpg"
        guard let panel = sender as? NSSavePanel, let folder = panel.directoryURL?.path(percentEncoded: false) else { return nil }
        let refused: String? = if name.contains("/") || name.contains(":") {
            "Please leave out / and : in the name."
        } else if !(Self.mayBe(typed) + Self.mayBe(name)).allSatisfy({ Self.isFree(folder + "/" + $0) }) {
            "There is something of that name already. Folium never replaces anything."
        } else {
            nil
        }
        guard let refused else { return name }
        panel.message = refused
        NSSound.beep()
        return nil
    }

    /// Every name that macOS may make of what was typed.
    private static func mayBe(_ name: String) -> [String] {
        let stem = name.lastIndex(of: ".").map { String(name[..<$0]) } ?? name
        return [name] + [name, stem].flatMap { [$0 + ".jpg", $0 + ".jpeg"] }
    }

    /// Only if macOS says that nothing is there. Any other answer counts as taken.
    private static func isFree(_ path: String) -> Bool {
        var about = stat()
        return lstat(path, &about) != 0 && errno == ENOENT
    }

    func write(_ disk: UInt64, _ folder: UInt64) -> SaveFault {
        guard let file = place, let slash = file.lastIndex(of: "/") else { return .other }
        place = nil
        let around = slash == file.startIndex ? "/" : String(file[..<slash])
        func isSame() -> Bool {
            var about = stat()
            return lstat(around, &about) == 0 && about.st_mode & S_IFMT == S_IFDIR && Self.disk(about) == disk && about.st_ino == folder
        }
        var itself = stat()
        if lstat(around, &itself) == 0, itself.st_mode & S_IFMT == S_IFLNK { return .link }
        guard isSame() else { return .moved }
        // Only if nothing has that name, and through no link.
        let new = open(file, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o644)
        guard new >= 0 else {
            return switch errno {
            case EEXIST: .taken
            case ELOOP: .link
            case ENOSPC, EDQUOT: .full
            case EPERM, EACCES, EROFS: .refused
            case ENOENT, ENOTDIR: .moved
            default: .other
            }
        }
        defer { close(new) }
        // From here on there is a file, and it stays whatever happens.
        var made = stat()
        guard fstat(new, &made) == 0, Self.disk(made) == disk, isSame(), Self.fill(new, picture), fcntl(new, F_FULLFSYNC) == 0,
              // On some disks a file only has its number once there is something in it.
              fstat(new, &made) == 0, Self.disk(made) == disk else { return .broken }
        let back = open(file, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard back >= 0 else { return .broken }
        defer { close(back) }
        var again = stat()
        guard fstat(back, &again) == 0, again.st_ino == made.st_ino, again.st_dev == made.st_dev, Self.sum(back) == checksum, isSame() else { return .broken }
        return .none
    }

    private static func disk(_ about: stat) -> UInt64 { UInt64(bitPattern: Int64(about.st_dev)) }

    private static func fill(_ file: Int32, _ bytes: Data) -> Bool {
        bytes.withUnsafeBytes { all in
            var done = 0
            while done < all.count {
                let count = Darwin.write(file, all.baseAddress! + done, min(all.count - done, 1 << 20))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            return true
        }
    }

    private static func sum(_ file: Int32) -> String? {
        var (hash, part) = (SHA256(), [UInt8](repeating: 0, count: 1 << 20))
        while true {
            let count = read(file, &part, part.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            if count == 0 { return text(hash.finalize()) }
            hash.update(data: part[..<count])
        }
    }

    private static func sum(_ bytes: Data) -> String { text(SHA256.hash(data: bytes)) }
    private static func text(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}

/// One connection, which is one export. macOS calls it from threads of its own.
final class Door: NSObject, NSXPCListenerDelegate, SaveService, @unchecked Sendable {
    @MainActor private static let saver = Saver()
    /// Held while a file is being made, so that nothing ends this program in the middle of it.
    private let writing = NSLock()
    private let connection: NSXPCConnection?

    init(_ connection: NSXPCConnection? = nil) { self.connection = connection }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let door = Door(connection)
        connection.exportedInterface = NSXPCInterface(with: SaveService.self)
        connection.exportedObject = door
        // Folium is gone or wants nothing any more. The window goes with this program.
        connection.invalidationHandler = { door.end() }
        connection.interruptionHandler = { door.end() }
        connection.resume()
        return true
    }

    private func end() {
        writing.lock()
        exit(0)
    }

    /// After the last answer is on its way.
    private func endSoon() { connection?.scheduleSendBarrierBlock { self.end() } }

    func pick(_ picture: Data, checksum: String, name: String, start: String, _ reply: @escaping @Sendable (String?, SaveFault.RawValue) -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let (place, fault) = Self.saver.pick(picture, checksum, name, start)
                reply(place, fault.rawValue)
                if place == nil { self.endSoon() }
            }
        }
    }

    func write(disk: UInt64, folder: UInt64, _ reply: @escaping @Sendable (SaveFault.RawValue) -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.writing.lock()
                let fault = Self.saver.write(disk, folder)
                self.writing.unlock()
                reply(fault.rawValue)
                self.endSoon()
            }
        }
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
