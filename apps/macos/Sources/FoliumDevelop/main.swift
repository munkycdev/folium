import FoliumLink
import Foundation

/// Runs the program that develops photos for one connection, and ends it with that. This service never sees what goes
/// through the pipes between that program and Folium.
final class Helper: NSObject, DevelopService, @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var waiting: [@Sendable () -> Void] = []

    func start(_ reply: @escaping @Sendable (FileHandle?, FileHandle?) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard process == nil else { return reply(nil, nil) }
        let new = Process()
        let (asks, answers) = (Pipe(), Pipe())
        new.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/folium-develop")
        // It learns nothing about the person or the photo.
        new.environment = [:]
        new.currentDirectoryURL = URL(filePath: "/")
        (new.standardInput, new.standardOutput, new.standardError) = (asks, answers, FileHandle.nullDevice)
        new.terminationHandler = { [weak self] _ in self?.hasEnded() }
        do { try new.run() } catch { return reply(nil, nil) }
        process = new
        reply(asks.fileHandleForWriting, answers.fileHandleForReading)
        // Each side has its own now, so that it notices when the other one ends.
        for end in [asks.fileHandleForReading, asks.fileHandleForWriting, answers.fileHandleForReading, answers.fileHandleForWriting] {
            try? end.close()
        }
    }

    func wait(_ reply: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        if process?.isRunning == true { waiting.append(reply) } else { reply() }
    }

    /// Folium let go of it. It has nothing that could be lost.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private func hasEnded() {
        lock.lock()
        defer { lock.unlock() }
        for reply in waiting { reply() }
        waiting = []
    }
}

final class Door: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let helper = Helper()
        connection.exportedInterface = NSXPCInterface(with: DevelopService.self)
        connection.exportedObject = helper
        connection.invalidationHandler = { helper.stop() }
        connection.resume()
        return true
    }
}

let door = Door()
let listener = NSXPCListener.service()
listener.delegate = door
listener.resume()
