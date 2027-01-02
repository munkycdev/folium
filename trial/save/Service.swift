import AppKit
import UniformTypeIdentifiers

final class Saver: NSObject, SaveService, @unchecked Sendable {
    func save(_ picture: Data, called name: String, in folder: String, way: String, reply: @escaping @Sendable (String) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { Self.ask(picture, name, folder, way, reply) } }
    }

    @MainActor static func ask(_ picture: Data, _ name: String, _ folder: String, _ way: String, _ reply: @escaping @Sendable (String) -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        app.activate()
        let start = URL(filePath: folder)
        let panel: NSSavePanel
        if way == "folder" {
            let open = NSOpenPanel()
            (open.canChooseDirectories, open.canChooseFiles) = (true, false)
            panel = open
        } else {
            panel = NSSavePanel()
            panel.nameFieldStringValue = name
        }
        panel.directoryURL = start
        panel.allowedContentTypes = [.jpeg]
        panel.showsTagField = false
        let asks = Asks()
        if way == "taken-refused" { panel.delegate = asks }
        print("SERVICE panel \(type(of: panel))"); fflush(stdout)
        let answer = panel.runModal()
        NSLog("FOLIUM-TRIAL asked: %@", asks.said.joined(separator: " | "))
        guard answer == .OK, let url = panel.url else { return reply("no answer: \(answer.rawValue)") }
        let file = way == "folder" ? url.appending(path: name).path : url.path
        let beside = (file as NSString).deletingLastPathComponent
        var lines = ["picked \(url.path)", "the delegate was asked: \(asks.said.joined(separator: " | "))"]
        // As folium-export does: make it only if nothing is there.
        let made = open(file, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        lines.append("make new: \(made >= 0 ? "ALLOWED" : String(cString: strerror(errno)))")
        if made >= 0 {
            let count = picture.withUnsafeBytes { write(made, $0.baseAddress, $0.count) }
            lines.append("written \(count), fsync \(fsync(made))")
            close(made)
            lines.append("read back is equal: \((try? Data(contentsOf: URL(filePath: file))) == picture)")
        }
        if way.hasPrefix("taken") { lines.append("before anything opens it: \(about(file))") }
        lines.append(said("make it once more, only if new") { probe(file, O_WRONLY | O_CREAT | O_EXCL) })
        lines.append(said("read a neighbour") { probe(beside + "/neighbour.txt", O_RDONLY) })
        lines.append(said("open a neighbour for writing") { probe(beside + "/neighbour.txt", O_WRONLY) })
        lines.append(said("make another new file beside it") { probe(beside + "/another.txt", O_WRONLY | O_CREAT | O_EXCL) })
        lines.append(said("list the folder") { opendir(beside).map { closedir($0); return 0 } ?? -1 })
        lines.append(said("open the folder itself, to sync it") { probe(beside, O_RDONLY) })
        lines.append(said("read the folder's number (lstat)") { var about = stat(); return lstat(beside, &about) })
        lines.append(said("make a file in another folder") { probe("/Users/Shared/folium-other.txt", O_WRONLY | O_CREAT | O_EXCL) })
        do {
            let kept = try url.bookmarkData(options: .withSecurityScope)
            lines.append("a bookmark for later: ALLOWED, \(kept.count) bytes")
        } catch { lines.append("a bookmark for later: \(error.localizedDescription)") }
        reply(lines.joined(separator: "\n"))
    }
}

/// Says no to a name that is taken before macOS asks about it.
final class Asks: NSObject, NSOpenSavePanelDelegate {
    var said: [String] = []
    func panel(_ sender: Any, userEnteredFilename name: String, confirmed: Bool) -> String? {
        let place = (sender as? NSSavePanel)?.directoryURL?.appending(path: name).path ?? "?"
        var about = stat()
        let is_taken = lstat(place, &about) == 0 || lstat(place + ".jpg", &about) == 0
        said.append("\(name) confirmed \(confirmed) taken \(is_taken) at \(place)")
        if is_taken, let panel = sender as? NSSavePanel { panel.nameFieldStringValue = "Photo Version 2"; panel.message = "There is a file of that name already. Folium never replaces one." ; return nil }
        return name
    }
}

final class Door: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SaveService.self)
        connection.exportedObject = Saver()
        connection.resume()
        return true
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
