import AppKit

/// Stands in for Folium: it may read what somebody picks, and write nowhere.
@MainActor final class Main: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 700, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    var line: NSXPCConnection?

    func applicationDidFinishLaunching(_ note: Notification) {
        window.title = "Trial"
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        let (way, folder) = (CommandLine.arguments[1], CommandLine.arguments[2])
        let line = NSXPCConnection(serviceName: "me.folium.trial.save.service")
        line.remoteObjectInterface = NSXPCInterface(with: SaveService.self)
        line.interruptionHandler = { print("SERVICE ENDED"); fflush(stdout); exit(2) }
        line.resume()
        self.line = line
        let end: @Sendable (String) -> Void = { text in
            print("WAY \(way)\n\(text)")
            let file = text.split(separator: "\n").first { $0.hasPrefix("picked ") }.map { String($0.dropFirst(7)) } ?? "/nowhere"
            let made = way == "folder" ? file + "/Photo Version 1.jpg" : file
            print("THE APP ITSELF\n" + said("open the new file for writing") { probe(made, O_WRONLY) })
            print(said("make a file there") { probe((made as NSString).deletingLastPathComponent + "/app.txt", O_WRONLY | O_CREAT | O_EXCL) })
            let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
            print("home says \(NSHomeDirectory()), the real one \(home)")
            for place in [home, home + "/Library", home + "/Library/Mobile Documents", home + "/Downloads", home + "/Pictures", "/Volumes", (made as NSString).deletingLastPathComponent] {
                print(said("look at the number of \(place)") { var it = stat(); return lstat(place, &it) })
                print(said("resolve \(place)") { realpath(place, nil).map { free($0); return 0 } ?? -1 })
            }
            print("END"); fflush(stdout)
            exit(0)
        }
        let service = line.remoteObjectProxyWithErrorHandler { end("error \($0.localizedDescription)") } as! SaveService
        // So that the service's window may take the keys.
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: "me.folium.trial.save.service")
        service.save(Data((0..<3_000_000).map { UInt8($0 % 251) }), called: "Photo Version 1.jpg", in: folder, way: way, reply: end)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let main = Main()
    app.delegate = main
    withExtendedLifetime(main) { app.run() }
}
