import AppKit

/// The real pointer of a test runner, which tools/look.py moves and presses. Events that an app posts to
/// itself hold no button, so macOS can end a drag before the drop, and they move no pointer, so now and
/// then SwiftUI ignores the click after a menu. On a Mac that somebody works at there is no hand.
@MainActor
enum Hand {
    private static let answers: URL? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--hand"), flag + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[flag + 1])
    }()
    private static var asked = 0

    static var isLent: Bool { answers != nil }

    /// Does one thing at a point of the screen, and waits until it is done. The second click of two has the count 2.
    static func perform(_ kind: NSEvent.EventType, at point: NSPoint, count: Int = 1) async {
        guard let answers, let main = NSScreen.screens.first else { return }
        asked += 1
        print("FOLIUM-HAND \(kind.rawValue) \(point.x) \(main.frame.height - point.y) \(count)")
        fflush(stdout)
        // A Mac of GitHub can stand still for seconds. Whoever goes on without the hand looks before it has clicked.
        let limit = ContinuousClock.now + .seconds(30)
        while ((try? Data(contentsOf: answers).count) ?? 0) < asked {
            guard ContinuousClock.now < limit else { return print("FOLIUM-PROBLEM the pointer has not answered") }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Presses or lets go of the button, and waits until Folium has it. On a slow Mac an event is on its way
    /// for longer than a window needs to come to rest, which then only looks as if it had. A menu and
    /// some controls of macOS keep the event for themselves, so nobody waits for ever.
    static func press(_ kind: NSEvent.EventType, at point: NSPoint, count: Int, until isKept: () -> Bool) async {
        var hasCome = false
        let watch = NSEvent.addLocalMonitorForEvents(matching: NSEvent.EventTypeMask(type: kind)) { event in
            hasCome = true
            return event
        }
        defer { if let watch { NSEvent.removeMonitor(watch) } }
        await perform(kind, at: point, count: count)
        let limit = ContinuousClock.now + (kind == .leftMouseDown ? .seconds(5) : .seconds(2))
        while !hasCome, !isKept(), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Goes to a point as a person does, and not in one jump.
    static func go(to point: NSPoint) async {
        let start = NSEvent.mouseLocation
        for step in 1...6 {
            let share = Double(step) / 6
            await perform(.mouseMoved, at: NSPoint(x: start.x + (point.x - start.x) * share,
                                                   y: start.y + (point.y - start.y) * share))
            try? await Task.sleep(for: .milliseconds(15))
        }
    }
}
