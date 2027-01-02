import AppKit
import FoliumKit
import ImageIO
import SwiftUI

/// Where the named parts of the window are. `tools/look.py` compares them with
/// docs/acceptance. Without `--accept` nothing is collected.
@MainActor
enum Parts {
    static let areWatched = CommandLine.arguments.contains("--accept")
    /// While one screen replaces another, both may have a part of the same name.
    private static var owners: [String: [(owner: UUID, frame: CGRect)]] = [:]

    /// The part that came last is the one on the screen.
    static var frames: [String: CGRect] { owners.compactMapValues(\.last?.frame) }

    /// Work that starts after a pause, such as a search while somebody types. Until it is over, the
    /// window only looks as if it had come to rest.
    private(set) static var underway = 0

    /// What stays only for a moment can be gone before a slow Mac has looked. A check can keep it until its next `wait`.
    fileprivate(set) static var kept: Set<String> = []

    @MainActor static func whileUnderway(_ work: @MainActor () async -> Void) async {
        underway += 1
        defer { underway -= 1 }
        await work()
    }

    fileprivate static func place(_ name: String, _ owner: UUID, _ frame: CGRect) {
        if let index = owners[name]?.firstIndex(where: { $0.owner == owner }) {
            owners[name]?[index].frame = frame
        } else {
            owners[name, default: []].append((owner, frame))
        }
    }

    fileprivate static func remove(_ name: String, _ owner: UUID) { owners[name]?.removeAll { $0.owner == owner } }
}

private struct Part: ViewModifier {
    private struct Place: Equatable, Sendable {
        let name: String
        let frame: CGRect
    }

    let name: String
    @State private var owner = UUID()
    /// Where it was last. A list can take a part away and bring it back without moving it.
    @State private var last = Last()

    @MainActor private final class Last { var place: Place? }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Place.self) { [name] in
                Place(name: name, frame: $0.frame(in: .global))
            } action: { old, new in
                // A part can take another name and stay where it is.
                if old.name != new.name { Parts.remove(old.name, owner) }
                Parts.place(new.name, owner, new.frame)
                last.place = new
            }
            .onAppear {
                if let place = last.place, place.name == name { Parts.place(name, owner, place.frame) }
            }
            .onDisappear { Parts.remove(name, owner) }
    }
}

extension View {
    /// Names a part of the window for the acceptance checks.
    @ViewBuilder func part(_ name: String?) -> some View {
        if Parts.areWatched, let name { modifier(Part(name: name)) } else { self }
    }
}

/// Carries out the steps of an acceptance check with events posted to the app and reports what
/// is on the screen. It never says whether that is right.
@MainActor
struct Acceptance {
    let models: Models
    let window: NSWindow

    static var requested: [[Any]]? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--accept"), flag + 1 < arguments.count else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(arguments[flag + 1].utf8)) as? [[Any]]
    }

    /// Plays the steps in the main window, and quits.
    static func play(_ steps: [[Any]], on models: Models) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
            print("FOLIUM-PROBLEM there is no window")
            exit(1)
        }
        window.acceptsMouseMovedEvents = true
        // Where the check before left the pointer must not matter. In the menu bar no window gets it.
        if CommandLine.arguments.contains("--pointer") { CGWarpMouseCursorPosition(CGPoint(x: 600, y: 2)) }
        window.makeKeyAndOrderFront(nil)
        // tools/look.py starts it as a bundle where it should come to the front.
        for _ in 0..<50 where Bundle.main.bundleIdentifier != nil && !(NSApp.isActive && window.isKeyWindow) {
            // An app that is in front can still have no window that takes the keys.
            if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // So that nothing that belongs to coming to the front happens during the first step.
        try? await Task.sleep(for: .milliseconds(200))
        watchMenus()
        await Acceptance(models: models, window: window).play(steps)
        // Without this line the app stopped on the way.
        print("FOLIUM-DONE all steps")
        exit(0)
    }

    private func play(_ steps: [[Any]]) async {
        models.library.markLasts = .seconds(5)
        await settle()
        // Whether nothing was done since the window came to rest.
        var isAtRest = true
        var clicked: String?
        var typesIntoMenu: String?
        for step in steps {
            guard let name = step.first as? String else { continue }
            // If macOS ends the app, the last of these lines says where. So none may wait in a buffer.
            print("FOLIUM-STEP", step.prefix(2).map { "\($0)" }.joined(separator: " "))
            fflush(stdout)
            let wasAtRest = isAtRest
            isAtRest = ["report", "wait", "wait-for-edits", "wait-for-drive", "catch"].contains(name)
            let words = step.dropFirst().compactMap { $0 as? String }
            let numbers = step.compactMap { $0 is String ? nil : ($0 as? NSNumber)?.doubleValue }
            switch name {
            case "report":
                if !wasAtRest { await settle() }
                report()
            case "picture": Snapshot.draw(window)
            // What another program draws in the window is in no picture that Folium makes. macOS makes this one, for
            // whoever listens.
            case "look":
                print("FOLIUM-LOOK \(window.windowNumber)")
                fflush(stdout)
                try? await Task.sleep(for: .seconds(3))
            case "wait":
                Parts.kept = []
                await settle()
            case "keep": Parts.kept.insert(words[0])
            // Somebody else answers the window for saving, which belongs to another program.
            case "save":
                print("FOLIUM-SAVES")
                fflush(stdout)
                for _ in 0..<600 where models.export.isPlacing || models.export.isWriting || models.export.state == .writing {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            // Somebody else looks at the running programs meanwhile.
            case "stay": try? await Task.sleep(for: .seconds(numbers[0]))
            case "wait-for-mark":
                for _ in 0..<100 where models.library.landed != nil { try? await Task.sleep(for: .milliseconds(100)) }
            // What comes by itself can take longer than anything that somebody clicks for.
            case "wait-for":
                for _ in 0..<200 where Parts.frames[words[0]] == nil { try? await Task.sleep(for: .milliseconds(100)) }
            // What stays only for a moment. The next step finds the window as it is then.
            case "catch":
                for _ in 0..<1000 where Parts.frames[words[0]] == nil { try? await Task.sleep(for: .milliseconds(20)) }
                if Parts.frames[words[0]] == nil { problem("\(words[0]) never came") }
            // A video has come to its end, or the motion of a Live Photo.
            case "wait-for-still":
                for _ in 0..<100 where models.player.state != .ready { try? await Task.sleep(for: .milliseconds(100)) }
            // A slow Mac needs a moment from the start of a video to its second picture.
            case "wait-for-motion":
                for _ in 0..<100 where models.player.seconds < 0.2 { try? await Task.sleep(for: .milliseconds(100)) }
            // Nobody types into a menu before it is there. On a slow Mac that takes a moment, and what
            // is typed too early goes to the window.
            case "wait-for-menu":
                for _ in 0..<50 where !Self.isMenuOpen && !Self.wasClosedByOthers { try? await Task.sleep(for: .milliseconds(100)) }
                if let clicked { await openAgain(clicked) }
                if !Self.isMenuOpen { problem(Self.menu == nil ? "no menu has opened" : "the menu has closed again") }
                typesIntoMenu = clicked
                try? await Task.sleep(for: .milliseconds(200))
            case "wait-for-drive":
                let (importer, library) = (models.importer, models.library)
                repeat {
                    await importer.settleDrive()
                    try? await Task.sleep(for: .milliseconds(300))
                } while library.isScanning || importer.isWorking || importer.isReadingDrive
                    || ((try? library.folium.archiveReport())?.scan?.unread ?? 0) > 0
                // The window has to notice by itself what is new.
                for _ in 0..<100 where library.revision != library.folium.libraryRevision() {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                await settle()
            case "click":
                (clicked, typesIntoMenu) = (words[0], nil)
                await click(words[0], words.dropFirst().first)
            case "double-click":
                await click(words[0], nil, count: 2)
            case "key":
                let choosesInMenu = Self.isMenuOpen
                typesIntoMenu = nil
                await press(words[0], words.dropFirst().first)
                if choosesInMenu, ["return", "escape"].contains(words[0]) { await menuEnds() }
            // As if somebody had saved so many presets, each with two more of contrast than the one before.
            case "presets":
                for number in 1...max(1, Int(numbers[0])) { models.edit.pretendPreset("Preset \(number)", contrast: number * 2) }
                models.edit.readAgain()
            // For what lasts as long as a key is down.
            case "key-down", "key-up":
                post(words[0], nil, name == "key-down" ? .keyDown : .keyUp)
                try? await Task.sleep(for: .milliseconds(80))
            // As if the finger stayed on it.
            case "hold": await press(words[0], nil, times: 6)
            // Faster than any window can answer: Command and a key, or a slash, and then text.
            case "at-once":
                post(words[0], words[0] == "/" ? nil : "command", .keyDown)
                for character in words[1] {
                    post(String(character), nil, .keyDown)
                    post(String(character), nil, .keyUp)
                }
                try? await Task.sleep(for: .milliseconds(300))
            // Into the menu that `wait-for-menu` has waited for. No text field gets a cursor there.
            case "type" where typesIntoMenu != nil:
                if let part = typesIntoMenu { await openAgain(part) }
                typesIntoMenu = nil
                for character in words[0] { await press(String(character), nil) }
                // On a Mac that is overloaded a menu can take a letter later, or not at all. Somebody types it again then.
                for _ in 0..<20 where Self.isMenuOpen && Self.menu?.highlightedItem == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if Self.isMenuOpen, Self.menu?.highlightedItem == nil {
                    print("FOLIUM-NOTE \(words[0]) has chosen nothing in the menu, so it is typed once more")
                    for character in words[0] { await press(String(character), nil) }
                }
                // The check then fails by itself. This says why.
                if !Self.isMenuOpen { print("FOLIUM-NOTE the menu was closed after \(words[0]), with event \(Self.closing)") }
                else if Self.menu?.highlightedItem == nil { print("FOLIUM-NOTE \(words[0]) has chosen nothing in the menu") }
            case "type":
                // Nobody types before the field has the cursor. `at-once` is for what comes sooner.
                for _ in 0..<40 where !(NSApp.keyWindow?.firstResponder is NSText) {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                for character in words[0] { await press(String(character), nil) }
            case "leave-and-return": await leaveAndReturn()
            case "drag": await drag(words[0], (0.5, numbers[0]), (0.5, numbers[1]))
            case "draw": await drag(words[0], (numbers[0], numbers[1]), (numbers[2], numbers[3]))
            // With the real pointer, where one is lent. Only that can move a window.
            case "hand-drag": await drag(words[0], (0.5, numbers[0]), (0.5, numbers[1]), byHand: true)
            case "wheel": await wheel(words[0], Int(numbers[0]), numbers[1], numbers[2])
            case "scroll-to": await scroll(to: words[0])
            case "drag-across": await drag(words[0], (numbers[0], 0.5), (numbers[1], 0.5))
            case "drag-hold": await drag(words[0], (0.5, numbers[0]), (0.5, numbers[1]), letsGo: false)
            case "turn": await turn(words[0], numbers[0], numbers[1])
            case "drag-by":
                let width = Parts.frames[words[0]]?.width ?? 1
                await drag(words[0], (0.5, 0.5), (0.5 + numbers[0] / width, 0.5))
            case "let-go": if let place = await point(words[0], 0.5, numbers[0]) { await mouse(.leftMouseUp, place) }
            case "hover": await hover(words[0], numbers[0], until: words.dropFirst().first)
            case "choose": await choose(words[1], from: words[0], .control)
            case "right-choose": await choose(words[1], from: words[0], byRightClick: true)
            case "pick": await choose(words[1], from: words[0])
            // No click asks for an album that is not there.
            case "album-error":
                await models.albums.putAway(AlbumInfo(id: -1, name: "Nowhere", smart: false, putAway: false))
            case "drag-to": await drag(words[0], to: words[1])
            // Nobody clicks for that. A card can come while anything is on the screen.
            case "card":
                switch words[0] {
                case "in": models.importer.simulateCardInserted()
                case "emptied": models.importer.simulateEmptiedCardInserted()
                default: models.importer.simulateCardRemoved()
                }
            // The page has closed, and what was chosen gets its picture and then its tile.
            case "wait-for-edits":
                let (edit, library) = (models.edit, models.library)
                await settle()
                for _ in 0..<600 where edit.isFinishing || edit.hasUnfinished { try? await Task.sleep(for: .milliseconds(100)) }
                for _ in 0..<100 where library.revision != library.folium.libraryRevision() { try? await Task.sleep(for: .milliseconds(100)) }
                // The small picture is made with the others, once a second.
                try? await Task.sleep(for: .seconds(2.5))
                await models.export.rest()
                await settle()
            case "helper":
                guard let fault = EditModel.HelperFault(rawValue: words[0]) else { problem("no fault \(words[0])"); continue }
                await models.edit.simulate(fault)
            // The site that plays along answers, is offline, or lets nobody publish.
            case "site":
                let site: SimulatedSite = switch words[0] { case "offline": .offline; case "refuses": .refuses; case "refuses-entries": .refusesEntries; default: .answers }
                models.library.folium.simulateSite(site: site)
            // What Folium finds of the shared albums of somebody's own.
            case "shares": OwnShowcase.shares.become(words[0])
            // The folder for exports is gone or full, or works again.
            case "export-folder":
                let fault: SimulatedFault? = switch words[0] { case "gone": .gone; case "full": .full; case "other-disk": .otherDisk; default: nil }
                models.library.folium.simulateExportFolder(path: ExportFolder.simulated, fault: fault)
            // What the folder dialog gives back, what Folium finds when it starts, and what happens to the folder.
            case "will-save": OwnShowcase.saver.will(PretendSaver.Answer(rawValue: words[0]) ?? .picks)
            case "will-pick": OwnShowcase.mac.willPick(words[0])
            case "start-with":
                OwnShowcase.mac.willStart(words[0])
                await OwnShowcase.own?.start()
            case "folder": await OwnShowcase.change(words[0], models)
            // The archive drive comes or goes while something is on the screen.
            case "drive":
                models.importer.simulateArchive(words[0] == "in" ? "field" : nil)
                await models.importer.settle()
                await models.library.reload()
            // The photo on the page rests until it can be edited without the drive, or the one that is selected gets there by itself.
            case "wait-for-small", "small-copies":
                Models.makesSmallOriginals = name == "small-copies"
                let (folium, asset) = (models.library.folium, models.edit.state == .closed ? nil : models.edit.file?.asset)
                let photo = models.library.selection
                var isReady = false
                for _ in 0..<600 where !isReady {
                    try? await Task.sleep(for: .milliseconds(100))
                    let ready = photo.flatMap { try? folium.smallOriginals(capture: $0, release: Darkroom.release) } ?? []
                    isReady = asset.map(ready.contains) ?? !ready.isEmpty
                }
                Models.makesSmallOriginals = false
                if !isReady { problem("there is no smaller copy") }
            // The model that plays along looks at photos, or the Mac lets it wait.
            case "tagger":
                PretendTagger.shared.become(words[0])
                let isOn = words[0] != "off"
                if models.tagging.isOn != isOn { await models.tagging.turn(on: isOn) }
            case "wait-for-tags":
                for _ in 0..<600 where models.tagging.state != .finished { try? await Task.sleep(for: .milliseconds(100)) }
                if models.tagging.state != .finished { problem("not all photos were looked at") }
            // What macOS has for finding faces, played along.
            case "finder":
                PretendFinder.shared.become(words[0])
                if models.faces.isOn != (words[0] != "off") { await models.faces.turn(on: words[0] != "off") }
            case "wait-for-faces":
                for _ in 0..<600 where models.faces.state != .finished { try? await Task.sleep(for: .milliseconds(100)) }
                if models.faces.state != .finished { problem("not all photos were looked at for faces") }
                // Until the page has read them.
                try? await Task.sleep(for: .milliseconds(1500))
            // A source has a photo again that was deleted there, or everything.
            case "source":
                models.library.folium.simulateBackAtSource(all: words[0] == "all")
                await models.sources.check()
                await models.library.reload()
            default: problem("unknown step \(name)")
            }
        }
    }

    private func problem(_ text: String) { print("FOLIUM-PROBLEM " + text) }

    /// Waits until the library has answered and the window has been drawn.
    private func settle() async {
        var before: [String: CGRect]
        var wasWorking: Bool
        var looks = 0
        repeat {
            (before, wasWorking) = (Parts.frames, isWorking)
            try? await Task.sleep(for: .milliseconds(300))
            // A slow Mac can have the answer and still be placing the parts. What never comes to rest is not waited for,
            // but long work, such as developing a RAW file, takes nothing from the time for placing what it made.
            if !isWorking { looks += 1 }
        } while isWorking || (looks < 20 && (wasWorking || Parts.frames != before || Parts.frames["actual-reading"] != nil))
    }

    private var isWorking: Bool {
        Parts.underway > 0 || models.library.isLoading || models.importer.isWorking || models.moves.isMoving || models.moves.isReading
            || models.edit.isBusy || models.navigator.beside?.isBusy == true || models.export.isBusy || models.places.isLoading || models.map.isBusy || models.places.isMoving
            || models.shares.isBusy || models.shares.isMaking
            || models.importer.picker.map { $0.isReading || $0.picturesMissing > 0 } == true
    }

    // MARK: Events

    /// Another window takes the keys for a moment, as every other app does.
    private func leaveAndReturn() async {
        let other = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 120, height: 60), styleMask: .titled, backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.makeKeyAndOrderFront(nil)
        for _ in 0..<40 where !other.isKeyWindow { try? await Task.sleep(for: .milliseconds(50)) }
        // In these words tools/look.py knows that another app was in the way, and tries again.
        if !other.isKeyWindow { problem(NSApp.isActive ? "the other window never had the keys" : "NOT VERIFIED: Folium was not in front") }
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<40 where !window.isKeyWindow { try? await Task.sleep(for: .milliseconds(50)) }
        other.close()
        try? await Task.sleep(for: .milliseconds(200))
    }

    private func point(_ part: String, _ x: Double, _ y: Double) async -> NSPoint? {
        // Nobody clicks what is not there yet.
        for _ in 0..<20 where Parts.frames[part] == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let frame = Parts.frames[part], let view = window.contentView else {
            problem("\(part) is not on the screen")
            return nil
        }
        let place = NSPoint(x: frame.minX + frame.width * x, y: view.bounds.height - (frame.minY + frame.height * y))
        // A click there does nothing, and the check would only say that.
        if !view.bounds.contains(place) { problem("\(part) lies beyond the edge of the window") }
        return place
    }

    private func mouse(_ kind: NSEvent.EventType, _ place: NSPoint, _ flags: NSEvent.ModifierFlags = [],
                       count: Int = 1, byHand: Bool = false) async {
        if byHand && Hand.isLent {
            await Hand.perform(kind, at: window.convertPoint(toScreen: place), count: count)
            try? await Task.sleep(for: .milliseconds(30))
            return
        }
        let event = NSEvent.mouseEvent(
            with: kind, location: place, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)
        if let event { NSApp.postEvent(event, atStart: false) }
        try? await Task.sleep(for: .milliseconds(30))
    }

    private func click(_ part: String, _ modifier: String?, count: Int = 1, tries: Int = 3) async {
        guard var place = await point(part, 0.5, 0.5) else { return }
        // SwiftUI can miss a click for which no pointer has moved, above all after a menu. Where a real
        // pointer is lent, it does every plain click and every double click, as a person would.
        let byHand = (Hand.isLent || Self.menu != nil) && modifier == nil
        if byHand {
            (Self.menu, Self.isMenuOpen, Self.closing) = (nil, false, 0)
            let rest = NSEvent.mouseLocation
            if Hand.isLent {
                await Hand.go(to: window.convertPoint(toScreen: place))
                // The way there takes a moment. If the part has moved meanwhile, a person follows it.
                for _ in 0..<5 {
                    guard let now = await point(part, 0.5, 0.5) else { return }
                    if now == place { break }
                    place = now
                    await Hand.go(to: window.convertPoint(toScreen: place))
                }
            }
            await mouse(.mouseMoved, place, byHand: true)
            let began = ContinuousClock.now
            for click in 1...count {
                for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if Hand.isLent {
                        await Hand.press(kind, at: window.convertPoint(toScreen: place), count: click) { Self.menu != nil }
                        try? await Task.sleep(for: .milliseconds(30))
                    } else { await mouse(kind, place, count: click, byHand: true) }
                }
            }
            let held = ContinuousClock.now - began
            if Hand.isLent && Self.menu == nil { await Hand.go(to: rest) }
            // When a Mac stands still between the two halves of a click, macOS takes it for a button that was held, and
            // closes the menu as soon as it is let go. A person sees that and clicks again. A menu that closes after a quick
            // click is a fault of Folium, and stays closed.
            if Self.menu != nil {
                try? await Task.sleep(for: .milliseconds(200))
                if !Self.isMenuOpen, held > .milliseconds(400), tries > 1 {
                    print("FOLIUM-NOTE the click on \(part) took \(held), its menu has closed again, and it is done once more")
                    return await click(part, modifier, count: count, tries: tries - 1)
                }
            }
        } else {
            for click in 1...count {
                await mouse(.leftMouseDown, place, flags(modifier), count: click)
                await mouse(.leftMouseUp, place, flags(modifier), count: click)
            }
        }
        try? await Task.sleep(for: .milliseconds(count == 1 ? 120 : 300))
    }

    /// The menu that opened last.
    private static var menu: NSMenu?
    private static var isMenuOpen = false
    /// Whether the last menu closed because another program started or ended, or came to the front. macOS says that with
    /// event 21, which has no name in AppKit, and closes every menu.
    private static var wasClosedByOthers: Bool { closing == 21 }
    private static var closing: UInt = 0

    /// Opens a menu again that another program has closed, as a person would. One that Folium closes stays closed.
    private func openAgain(_ part: String) async {
        for _ in 0..<3 where !Self.isMenuOpen && Self.wasClosedByOthers {
            print("FOLIUM-NOTE the menu of \(part) has closed with event 21, by all signs because of another program, and it is opened once more")
            await click(part, nil)
            for _ in 0..<50 where !Self.isMenuOpen { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// A menu first fades and only then does what was chosen. On a slow Mac the window has come to rest before that.
    private func menuEnds() async {
        for _ in 0..<100 where Self.isMenuOpen { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(100))
    }

    private static func watchMenus() {
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            // AppKit says so on the main thread, and nobody else is about to use the menu.
            nonisolated(unsafe) let opened = note.object as? NSMenu
            // The menu bar says so too, for keys and by itself.
            MainActor.assumeIsolated { if opened !== NSApp.mainMenu { (menu, isMenuOpen, closing) = (opened, true, 0) } }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let closed = note.object as? NSMenu
            MainActor.assumeIsolated {
                if closed === menu { (isMenuOpen, closing) = (false, NSApp.currentEvent?.type.rawValue ?? 0) }
            }
        }
    }

    /// Opens the menu of a part, with Control and a click or as a button, and does what one of its entries does. The
    /// entry is not clicked, because a menu closes as soon as anything else happens on the Mac.
    private func choose(_ title: String, from part: String, _ flags: NSEvent.ModifierFlags = [],
                        byRightClick: Bool = false) async {
        guard let place = await point(part, 0.5, 0.5) else { return }
        guard !byRightClick || Hand.isLent else { return problem("NOT VERIFIED: a right click needs a real pointer") }
        (Self.menu, Self.isMenuOpen, Self.closing) = (nil, false, 0)
        // A click with Control is a right click to macOS. SwiftUI opens no menu for the first right
        // click that an app makes for itself, only for the second one at the same place.
        if byRightClick {
            await Hand.go(to: window.convertPoint(toScreen: place))
            await mouse(.rightMouseDown, place, byHand: true)
            await mouse(.rightMouseUp, place, byHand: true)
        } else {
            await mouse(.leftMouseDown, place, flags)
        }
        for _ in 0..<30 where Self.menu == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let menu = Self.menu else { return problem("\(part) has opened no menu") }
        menu.update()
        let titles = menu.items.map(\.title).filter { !$0.isEmpty }
        menu.cancelTracking()
        try? await Task.sleep(for: .milliseconds(200))
        // SwiftUI may build the entries again while the menu closes, so one is looked up at the last moment.
        let entry = menu.items.firstIndex { $0.title.hasPrefix(title) && $0.isEnabled && !$0.isHidden }
        guard let entry else { return problem("the menu has \(titles), and not \(title)") }
        menu.performActionForItem(at: entry)
    }

    private func drag(_ part: String, _ from: (Double, Double), _ to: (Double, Double), letsGo: Bool = true, byHand: Bool = false) async {
        guard let start = await point(part, from.0, from.1), let end = await point(part, to.0, to.1) else { return }
        if byHand && Hand.isLent { await Hand.go(to: window.convertPoint(toScreen: start)) }
        await mouse(.leftMouseDown, start, byHand: byHand)
        for step in 1...8 {
            let share = Double(step) / 8
            await mouse(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * share,
                                                   y: start.y + (end.y - start.y) * share), byHand: byHand)
        }
        if letsGo { await mouse(.leftMouseUp, end, byHand: byHand) }
    }

    /// Turns the wheel of a mouse by so many lines over a point of a part, given as shares of it.
    private func wheel(_ part: String, _ lines: Int, _ across: Double, _ down: Double) async {
        guard Hand.isLent else { return problem("NOT VERIFIED: only a real pointer has a wheel") }
        guard let place = await point(part, across, down) else { return }
        await Hand.go(to: window.convertPoint(toScreen: place))
        await Hand.press(.scrollWheel, at: window.convertPoint(toScreen: place), count: lines) { false }
    }

    /// Brings a part into the window that is above or below what can be seen, as somebody does who scrolls.
    private func scroll(to part: String) async {
        guard let content = window.contentView, let frame = Parts.frames[part] else { return problem("there is no \(part)") }
        var views = [content], found: NSScrollView?
        while let view = views.popLast() {
            views += view.subviews
            guard let scroll = view as? NSScrollView, let document = scroll.documentView else { continue }
            let place = scroll.convert(scroll.bounds, to: nil)
            if place.minX...place.maxX ~= frame.midX, document.frame.height > place.height + 1 { found = scroll }
        }
        guard let found else { return problem("nothing scrolls around \(part)") }
        // Parts are measured from the top of the window, and views from its bottom.
        let place = found.convert(found.bounds, to: nil)
        let (top, bottom) = (content.bounds.height - place.maxY, content.bounds.height - place.minY)
        let way = frame.maxY > bottom ? frame.maxY - bottom + 8 : frame.minY < top ? frame.minY - top - 8 : 0
        let clip = found.contentView
        let furthest = max(0, (found.documentView?.frame.height ?? 0) - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(0, clip.bounds.minY + way), furthest)))
        found.reflectScrolledClipView(clip)
        await settle()
    }

    /// A drag with the right button from the upper left of a part, where no place of the made up library lies, so many points across and down.
    private func turn(_ part: String, _ across: Double, _ down: Double) async {
        guard let start = await point(part, 0.3, 0.25) else { return }
        await mouse(.rightMouseDown, start)
        for step in 1...8 {
            let share = Double(step) / 8
            await mouse(.rightMouseDragged, NSPoint(x: start.x + across * share, y: start.y - down * share))
        }
        await mouse(.rightMouseUp, NSPoint(x: start.x + across, y: start.y - down))
    }

    /// Drags one part onto another. macOS leads it from the first movement on, and gives the
    /// drop to whatever window lies there on the screen. It must never be that of another app.
    private func drag(_ part: String, to target: String) async {
        guard let start = await point(part, 0.5, 0.4), let end = await point(target, 0.5, 0.5) else { return }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard NSApp.isActive || session?["CGSSessionScreenIsLocked"] as? Bool == true else {
            return problem("NOT VERIFIED: a drag would disturb whoever uses this Mac")
        }
        if let others = uncover([start, end]) { return problem("NOT VERIFIED: over the place of the drop lies \(others)") }
        let board = NSPasteboard(name: .drag)
        let (before, rest) = (board.changeCount, NSEvent.mouseLocation)
        if Hand.isLent { await Hand.go(to: window.convertPoint(toScreen: start)) }
        await mouse(.leftMouseDown, start, byHand: true)
        // macOS takes over once it has the photos. A button that is let go before that drops nothing.
        // The pointer has to keep moving, because a busy app can miss the first steps.
        for step in 1...200 where board.changeCount == before {
            await mouse(.leftMouseDragged, NSPoint(x: start.x + Double(4 + step % 12), y: start.y), byHand: true)
            try? await Task.sleep(for: .milliseconds(20))
        }
        if board.changeCount == before { problem("\(part) cannot be dragged") }
        for step in 1...20 {
            let share = Double(step) / 20
            await mouse(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * share,
                                                   y: start.y + (end.y - start.y) * share), byHand: true)
        }
        // Nobody lets go before the place has lit up. One that takes nothing never does.
        for step in 0..<40 where Parts.frames["drop-here"] == nil {
            await mouse(.leftMouseDragged, NSPoint(x: end.x + Double(step % 3), y: end.y), byHand: true)
            try? await Task.sleep(for: .milliseconds(50))
        }
        await mouse(.leftMouseUp, end, byHand: true)
        if Hand.isLent { await Hand.go(to: rest) }
        // Until the photos have arrived, nothing says that something is on its way.
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// These lie over the whole screen and let drops through.
    private static let system: Set = ["Dock", "Window Server", "Control Center", "Notification Center"]

    /// Moves the window to where nothing lies over these points of it, if there is such a place.
    /// Otherwise it names what lies there.
    private func uncover(_ points: [NSPoint]) -> String? {
        let above = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, CGWindowID(window.windowNumber)) as? [[String: Any]] ?? []
        let height = NSScreen.screens.first?.frame.height ?? 0
        let others = above.compactMap { other -> (owner: String, frame: CGRect)? in
            let owner = other[kCGWindowOwnerName as String] as? String ?? "an unknown app"
            // Those of the system itself lie over everything and take no drops.
            guard let layer = other[kCGWindowLayer as String] as? Int, layer < 1000,
                  !Self.system.contains(owner),
                  let bounds = other[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (owner, CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height))
        }
        func isFree(_ origin: NSPoint) -> Bool {
            points.allSatisfy { point in
                let place = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
                return NSScreen.screens.contains { $0.visibleFrame.contains(place) } && !others.contains { $0.frame.contains(place) }
            }
        }
        if isFree(window.frame.origin) { return nil }
        for screen in NSScreen.screens.map(\.visibleFrame) {
            for x in stride(from: screen.minX, through: screen.maxX, by: 40) {
                for y in stride(from: screen.minY, through: screen.maxY, by: 40) where isFree(NSPoint(x: x, y: y)) {
                    window.setFrameOrigin(NSPoint(x: x, y: y))
                    if isFree(window.frame.origin) { return nil }
                }
            }
        }
        return Set(others.map(\.owner)).sorted().joined(separator: ", ") + ", or the edge of the screen"
    }

    /// macOS passes on that the pointer moved only while the real one is in the window,
    /// so the window goes to where the pointer is.
    private func bringUnderPointer() {
        let (pointer, size) = (NSEvent.mouseLocation, window.frame.size)
        guard !window.frame.contains(pointer),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })?.frame else { return }
        window.setFrameOrigin(NSPoint(x: max(screen.minX, min(pointer.x - size.width / 2, screen.maxX - size.width)),
                                      y: max(screen.minY, min(pointer.y - size.height / 2, screen.maxY - size.height))))
    }

    /// Nobody uses the pointer of a test runner. On a photographer's Mac it stays where it is.
    private func movePointer(to place: NSPoint) {
        guard CommandLine.arguments.contains("--pointer"), let main = NSScreen.screens.first else { return }
        let point = window.convertPoint(toScreen: place)
        CGWarpMouseCursorPosition(CGPoint(x: point.x, y: main.frame.height - point.y))
    }

    /// SwiftUI can miss a pointer that moves before it has placed everything. A person moves it again until `shown` is there.
    private func hover(_ part: String, _ height: Double, until shown: String?) async {
        bringUnderPointer()
        if let place = await point(part, 0.5, height) { movePointer(to: place) }
        for nudge in [0.0, 0.01, 0.0] {
            if let place = await point(part, 0.5, height + nudge) { await mouse(.mouseMoved, place) }
        }
        guard let shown else { return }
        for look in 0..<50 where Parts.frames[shown] == nil {
            try? await Task.sleep(for: .milliseconds(100))
            guard Parts.frames[shown] == nil, let place = await point(part, 0.5, height + (look.isMultiple(of: 2) ? 0.02 : 0)) else { continue }
            await mouse(.mouseMoved, place)
        }
    }

    private func flags(_ modifier: String?) -> NSEvent.ModifierFlags {
        switch modifier {
        case "command": .command
        case "shift": .shift
        case "shift-command": [.shift, .command]
        default: []
        }
    }

    private static let named: [String: (String, UInt16)] = [
        "return": ("\r", 36), "tab": ("\t", 48), "escape": ("\u{1B}", 53), "space": (" ", 49),
        "left": ("\u{F702}", 123), "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126),
        "home": ("\u{F729}", 115), "end": ("\u{F72B}", 119),
    ]
    /// The keys of a US keyboard, because AppKit looks at them for some commands.
    private static let codes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "]": 30, "o": 31,
        "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "0": 29, ",": 43, "/": 44,
    ]

    private func press(_ key: String, _ modifier: String?, times: Int = 1) async {
        for step in 0...times {
            post(key, modifier, step < times ? .keyDown : .keyUp, isRepeated: step > 0 && step < times)
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(60))
    }

    private func post(_ key: String, _ modifier: String?, _ kind: NSEvent.EventType, isRepeated: Bool = false) {
        let (text, code) = Self.named[key] ?? (key, Self.codes[key.first ?? " "] ?? 0)
        let typed = modifier?.contains("shift") == true ? text.uppercased() : text
        let event = NSEvent.keyEvent(
            with: kind, location: .zero, modifierFlags: flags(modifier),
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: typed, charactersIgnoringModifiers: typed, isARepeat: isRepeated, keyCode: code)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    // MARK: Report

    /// Whether typing goes to the main window, or to a sheet or a popover of it.
    private var hasKeys: Bool {
        ([window, window.attachedSheet] + (window.childWindows ?? [])).contains { $0?.isKeyWindow == true }
    }

    private func report() {
        let (navigator, library, importer) = (models.navigator, models.library, models.importer)
        let tally = library.tally
        let height = window.contentView?.bounds.height ?? 0
        let width = window.contentView?.bounds.width ?? 0
        // A lazy grid keeps some tiles that have just left the screen.
        var shown = Parts.frames.filter {
            $0.value.intersects(CGRect(x: 0, y: 0, width: width, height: height)) && $0.value.width > 0
        }
        if let close = window.standardWindowButton(.closeButton), !close.isHidden {
            let place = close.convert(close.bounds, to: nil)
            shown["window-close"] = CGRect(x: place.minX, y: height - place.maxY, width: place.width, height: place.height)
        }
        let buttons = Self.buttons(in: window)
        var state: [String: Any] = [
            "window": [width, height],
            "parts": shown.mapValues { [$0.minX, $0.minY, $0.width, $0.height].map { ($0 * 10).rounded() / 10 } },
            "module": navigator.module.rawValue,
            "title": models.title,
            "layout": navigator.layout.rawValue,
            "import": String("\(importer.phase)".prefix { $0 != "(" }),
            "imported": Int(importer.lastImport?.verified ?? 0),
            "albums": models.albums.albums.count,
            "order": "\(library.view.order)",
            "total": library.total,
            "chosen": library.view.filters.chips.count + (library.view.filters.person == nil ? 0 : 1),
            "selected": library.selected.count,
            // Without both, macOS passes on no drags, no hovering and no typing.
            "front": NSApp.isActive && hasKeys,
            "in-front": "app \(NSApp.isActive), keys go to \(NSApp.keyWindow.map { "\(type(of: $0)) \($0.title)" } ?? "no window")",
            "date": library.currentMark?.period ?? "",
            "landed": library.landed != nil,
            "first-position": library.position,
            "first-photo": library.item(at: 0)?.stem ?? "",
            "without-picture": library.visibleCaptures.count { library.thumbnails[$0] == nil },
            "names-without-picture": (0..<min(library.total, 100)).compactMap { library.item(at: $0) }
                .filter { ((try? library.folium.thumbnail(capture: $0.capture)) ?? nil) == nil }
                .map { ($0.name as NSString).lastPathComponent }.sorted(),
            // As small as the stamp at the beginning of a RAW file, and not like a photo.
            "names-coarse": library.visibleCaptures
                .filter { capture in
                    ((try? library.folium.preview(capture: capture)) ?? nil).flatMap(NSBitmapImageRep.init(data:)).map { max($0.pixelsWide, $0.pixelsHigh) < 300 } ?? false
                }
                .compactMap { try? library.folium.libraryDetails(capture: $0).files.first?.name }.sorted(),
            "names-upright": library.visibleCaptures
                .filter { library.thumbnails[$0].flatMap(NSImage.init(data:)).map { $0.size.height > $0.size.width } ?? false }
                .compactMap { try? library.folium.libraryDetails(capture: $0).files.first?.name }.sorted(),
            "notice": models.notice?.text ?? "",
            "focused": navigator.isFocused,
            "map-is-large": navigator.isMapLarge,
            "window-left": Int(window.frame.minX), "window-low": Int(window.frame.minY), "window-can-move": window.isMovable,
            "texts": buttons.texts.sorted(),
            "named-buttons": buttons.named,
            "unnamed-buttons": buttons.unnamed.count,
            "icon-leaves": iconLeaves(),
        ]
        if !buttons.unnamed.isEmpty { print("unnamed: \(buttons.unnamed)") }
        state["lead-position"] = library.selectedIndex
        state["lead-rating"] = library.details.map { Int($0.rating) }
        state["lead-flagged"] = library.details?.flagged
        state["lead-rejected"] = library.details?.rejected
        state["zoomed"] = navigator.zoom.isOn
        state["movie-state"] = navigator.overlay == .quickLook ? models.player.state.rawValue : "closed"
        state["movie-seconds"] = (models.player.seconds * 10).rounded() / 10
        state["movie-silent"] = models.player.isSilent
        state["zoom-middle"] = [navigator.zoom.middle.x, navigator.zoom.middle.y].map { ($0 * 100).rounded() / 100 }
        // The sample photos fit on a screen with fine pixels, and then there is nothing to move.
        let fits = (Parts.frames["actual"]?.height ?? 0) <= (Parts.frames["quick-look-picture"]?.height ?? 0)
        state["zoom-moved"] = fits || navigator.zoom.middle != CGPoint(x: 0.5, y: 0.5)
        // One pixel of the photo belongs on one pixel of the screen.
        for part in ["actual", "actual-0", "actual-1"] {
            let scale = window.backingScaleFactor
            state["\(part)-pixels"] = Parts.frames[part].map { [$0.width, $0.height].map { ($0 * scale * 1000).rounded() / 1000 } }
        }
        state["moved"] = Int(library.folium.movesState().moved)
        state["in-duplicates"] = (try? library.folium.identicalPictures()).map { Int($0.inDuplicates) }
        state["in-undated"] = (try? library.folium.undatedPhotos())?.count
        state["suggested"] = models.tagging.shown.map { "\($0.tag) \($0.photos)" }
        state["tags-seen"] = Int(models.tagging.progress?.seen ?? 0)
        state["tags-unseen"] = Int(models.tagging.progress?.waiting ?? 0)
        let named = (try? library.folium.people()) ?? []
        state["people"] = named.map { "\($0.title) \($0.photos)" }
        state["named"] = named.count
        state["questions"] = (try? library.folium.whoIsThis(most: 60, shown: 1))?.count ?? -1
        let here = library.selected.count == 1 ? library.selection.flatMap { try? library.folium.peopleIn(photo: $0) } : nil
        state["here"] = shown["here"] == nil ? [] : here?.faces.map { $0.words(models.people) } ?? []
        let answers = (try? library.folium.simulatedFaceAnswers()) ?? []
        (state["refused"], state["left-out"]) = (answers.count > 2 ? Int(answers[1]) : -1, answers.count > 2 ? Int(answers[2]) : -1)
        state["faces-seen"] = Int(models.faces.progress?.seen ?? 0)
        state["faces-unseen"] = Int(models.faces.progress?.waiting ?? 0)
        state["pins"] = library.pins.count
        state["shared"] = models.shares.albums.map { "\($0.name): \($0.standing)" }
        // Whether the code on the page opens the album at the site, and not what the page says about it.
        state["guest-sees"] = models.shares.shown?.mainCode?.code.flatMap { library.folium.simulatedGuestSees(code: $0) } ?? "nothing"
        state["copied"] = Clipboard.last.isEmpty ? "nothing" : Clipboard.last == models.shares.shown?.mainCode?.link ? "link"
            : Clipboard.last == models.shares.shown?.mainCode?.code ? "code" : Clipboard.last == models.shares.keyToCopy ? "key" : "something else"
        state["key-to-copy"] = models.shares.keyToCopy
        state["code"] = models.shares.shown?.mainCode?.code
        state["share-title"] = models.shares.draft?.title ?? ""
        state["share-introduction"] = models.shares.draft?.introduction ?? ""
        state["share-cover"] = models.shares.draft?.guestAlbum.cover ?? -1
        state["guest-cover"] = models.shares.shown.map { Int($0.cover) } ?? -1
        if let picker = importer.picker {
            state["picker-order"] = picker.tiles.map(\.title)
            // By what is on the screen, not by what the model believes to be there.
            // Pictures are made for what can be seen. The list prepares the row below its edge as well.
            let list = shown["picker-photos"] ?? .zero
            state["picker-without-picture"] = (0..<picker.tiles.count).count {
                shown["pick-\($0)"]?.intersects(list) == true && picker.isWaiting($0)
            }
        }
        if let pair = navigator.comparison {
            func position(_ photo: Int64) -> Int? { (0..<library.total).first { library.item(at: $0)?.capture == photo } }
            state["kept"] = position(pair.kept)
            state["challenger"] = position(pair.challenger)
            state["marks-side"] = "\(pair.side)"
            for side in Comparison.Side.allCases {
                let details = try? library.folium.libraryDetails(capture: pair[side])
                state["\(side)-marks"] = details.map {
                    "\($0.rating)" + ($0.flagged ? " flagged" : "") + ($0.rejected ? " rejected" : "")
                }
            }
        }
        for (index, side) in (navigator.beside?.sides ?? []).enumerated() {
            state["beside-\(index)-shows"] = side.trouble != nil ? "trouble" : side.whole != nil ? "whole" : side.shown != nil ? "quick" : "nothing"
            state["beside-\(index)-brightness"] = Self.brightness(side.shown?.picture)
        }
        report(edit: models.edit, into: &state)
        if let frame = models.places.frame {
            func short(_ value: Double) -> Double { (value * 100).rounded() / 100 }
            state["map-zoom"] = short(frame.zoom)
            state["map-middle"] = [short(frame.middle.latitude), short(frame.middle.longitude)]
        }
        state["map-online"] = models.map.isOn
        state["map-key"] = models.map.hasKey
        state["map-drawn"] = models.map.isDrawn
        if let view = models.places.relief { (state["map-turn"], state["map-tilt-now"]) = (Int(view.turn.rounded()), Int(view.tilt.rounded())) }
        state["maps-begun"] = PaintedRelief.begun
        state["map-asked"] = PaintedMap.asked.withLock { $0 }
        for album in models.albums.albums {
            state["in-\(album.name)"] = models.albums.counts[album.id].map { Int($0.photos) }
        }
        if let tally {
            state["count-raw"] = Int(tally.raw)
            state["count-flagged"] = Int(tally.flagged)
            state["count-rejected"] = Int(tally.rejected)
            state["count-unrated"] = Int(tally.unrated)
            state["count-lightbox"] = Int(tally.lightbox)
        }
        guard let text = try? JSONSerialization.data(withJSONObject: state) else { return problem("no report") }
        print("FOLIUM-REPORT " + String(decoding: text, as: UTF8.self))
    }

    /// Which of the six leaves in the app's icon are copper. The one at the upper right is the first,
    /// and the others follow clockwise. macOS gives the icon back in the colours of the display, so
    /// copper is what has far more red than blue. Everything else in the icon is green or nearly black.
    private func iconLeaves() -> [Int] {
        guard let image = NSApp.applicationIconImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return [] }
        let (colours, width) = (NSBitmapImageRep(cgImage: image), Double(image.width))
        return (0..<6).filter { leaf in
            // The middle of a leaf, in the square of 32 that the mark is drawn in.
            let (angle, reach) = (Double(leaf) * .pi / 3 - 52 * .pi / 180, 9.5 / 32 * AppIcon.share)
            guard let found = colours.colorAt(x: Int(width * (0.5 + reach * cos(angle))),
                                              y: Int(width * (0.5 + reach * sin(angle)))) else { return false }
            return found.redComponent - found.blueComponent > 0.25
        }
    }

    private func report(edit: EditModel, into state: inout [String: Any]) {
        let values = edit.values
        state["edit-state"] = edit.state.rawValue
        state["edit-file"] = edit.file?.name
        state["edit-small"] = edit.isSmall
        for setting in Setting.allCases { state["edit-\(setting.id)"] = values[setting] }
        state["edit-ratio"] = values.ratio.rawValue
        state["edit-turns"] = values.turns
        state["edit-has-crop"] = values.crop != nil
        state["edit-cropping"] = edit.isCropping
        let curves = Adjustments.Curves.Channel.allCases.map { values.curves[$0].shown }
        state["edit-curve-points"] = curves.map(\.count)
        // How high the first point after the beginning is, from 0 to 1000.
        state["edit-curve-height"] = curves[0][1].y
        state["edit-ranges-changed"] = Adjustments.Ranges.Band.allCases.filter { !values.ranges[$0].isNothing }.map(\.rawValue)
        state["edit-shadows-hue"] = values.grading[.shadows].hue
        state["edit-shadows-strength"] = values.grading[.shadows].strength
        state["edit-zoomed"] = edit.zoom.isOn
        state["edit-close-shown"] = edit.isCloseExact
        // On a fine screen all of the made up photo fits, and there is nothing to move.
        let fits = edit.finishedSize.map { $0.width <= edit.frame.width && $0.height <= edit.frame.height } == true
        state["edit-close-moved"] = fits || edit.zoom.middle != Zoom.centre
        state["edit-close-detail"] = Self.detail(edit.closeInSight?.shown.picture)
        report(masksOf: edit, into: &state)
        state["own-presets"] = edit.presetsInSight.map(\.name)
        state["own-presets-on"] = edit.presetsInSight.indices.filter { edit.presetsInSight[$0].preset.map(edit.isOn) == true }
        state["edit-undo"] = edit.canUndo
        state["edit-redo"] = edit.canRedo
        state["edit-stage"] = edit.stage.rawValue
        state["edit-split"] = (edit.split * 100).rounded() / 100
        state["edit-look"] = edit.look ?? -1
        state["edit-looks-shown"] = edit.looks.count
        state["edit-version"] = edit.versions.firstIndex { $0.id == edit.version } ?? -1
        state["edit-brightness"] = Self.brightness(edit.after?.picture)
        state["edit-brightness-before"] = Self.brightness(edit.before?.picture)
        state["edit-seen"] = Self.brightness(edit.onStage?.picture)
        state["edit-colour"] = edit.after.map { Self.colour($0.picture) }
        let folium = models.library.folium
        state["export-orders"] = models.export.waiting.map(\.fileName)
        state["exports"] = folium.simulatedExports(path: ExportFolder.simulated).map(\.name)
        state["placing"] = models.export.isPlacing
        (state["saved"], state["export-waits"]) = (OwnShowcase.saver.files.count, models.export.waiting.count)
        if let photo = models.library.selection {
            let versions = ((try? folium.filesToEdit(capture: photo)) ?? []).flatMap { (try? folium.editVersions(asset: $0.asset)) ?? [] }
            let shown = (try? folium.preferredEdit(capture: photo)).flatMap { $0 }?.version
            state["edit-shown"] = versions.firstIndex { $0.id == shown } ?? -1
            state["tile-brightness"] = models.library.thumbnails[photo].flatMap(Self.brightness)
        }
        // Everything that was ever asked of the drive but reading.
        let effects = try? JSONSerialization.jsonObject(with: Data(folium.simulatedTrace().utf8)) as? [Any]
        state["drive-changes"] = effects?.count
    }

    private func report(masksOf edit: EditModel, into state: inout [String: Any]) {
        let (mask, masking) = (edit.mask, edit.masking)
        state["edit-masks"] = edit.values.masks.map(\.name)
        state["edit-mask"] = mask?.name ?? ""
        state["edit-mask-waiting"] = masking.waiting?.rawValue ?? ""
        state["edit-mask-work"] = masking.work.rawValue
        state["edit-mask-strokes"] = mask?.strokes.count ?? 0
        state["edit-brush-size"] = masking.brush.size
        if case .oval(_, let half, _, _) = mask?.shape { state["edit-mask-width"] = half.x }
        if let shape = mask?.shape {
            // In hundredths of the picture.
            let middle = edit.photoWay.map { $0.onPicture(shape.place(of: .middle, away: 0)) }
            state["edit-mask-across"] = middle.map { Int(($0.x * 100).rounded()) }
            state["edit-mask-down"] = middle.map { Int(($0.y * 100).rounded()) }
        }
        state["edit-zoom-middle"] = Int((edit.zoom.middle.x * 100).rounded())
        guard let picture = edit.after?.picture, !picture.pixels.isEmpty else { return }
        // How many tenths of the picture the veil covers, and of its upper and its lower half.
        let veil = picture.veil, middle = picture.height / 2 * picture.width
        if veil.count > middle {
            let tenths = { (part: Range<Int>) in
                Int((Double(veil.withUnsafeBytes { $0[part].reduce(0) { $0 + Int($1) } }) / Double(max(1, part.count)) / 25.5).rounded())
            }
            state["edit-mask-covers"] = tenths(0..<veil.count)
            state["edit-mask-halves"] = [tenths(0..<middle), tenths(middle..<veil.count)]
        }
        let half = picture.height / 2 * picture.width * 3
        let (upper, lower) = picture.pixels.withUnsafeBytes { pixels in
            (pixels[..<half].reduce(0) { $0 + Int($1) } / max(1, half), pixels[half...].reduce(0) { $0 + Int($1) } / max(1, pixels.count - half))
        }
        (state["edit-upper"], state["edit-lower"]) = (upper, lower)
        // A gradient that ends just below the middle reaches a little of the lower half.
        if let plain = edit.before?.picture, plain.pixels.count == picture.pixels.count {
            let was = plain.pixels.withUnsafeBytes { $0[half...].reduce(0) { $0 + Int($1) } / max(1, $0.count - half) }
            state["edit-lower-moved"] = abs(was - lower) > 6
        }
    }

    private static func brightness(_ picture: Developed?) -> Int? {
        guard let pixels = picture?.pixels, !pixels.isEmpty else { return nil }
        return pixels.withUnsafeBytes { $0.reduce(0) { $0 + Int($1) } } / pixels.count
    }

    /// How much each pixel differs from the one beside it, in thousandths. Sharpening makes it more.
    private static func detail(_ picture: Developed?) -> Int? {
        guard let picture, picture.width > 1 else { return nil }
        return picture.pixels.withUnsafeBytes { pixels in
            (3..<pixels.count).reduce(0) { $1 % (picture.width * 3) < 3 ? $0 : $0 + abs(Int(pixels[$1]) - Int(pixels[$1 - 3])) } * 1000 / pixels.count
        }
    }

    /// How far the colours are from grey.
    private static func colour(_ picture: Developed) -> Int {
        picture.pixels.withUnsafeBytes { pixels in
            stride(from: 0, to: pixels.count - 2, by: 3).reduce(0) {
                $0 + Int(max(pixels[$1], pixels[$1 + 1], pixels[$1 + 2]) - min(pixels[$1], pixels[$1 + 1], pixels[$1 + 2]))
            } / max(1, pixels.count / 3)
        }
    }

    private static func brightness(_ jpeg: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return (0..<64 * 64).reduce(0) { $0 + Int(pixels[$1 * 4]) + Int(pixels[$1 * 4 + 1]) + Int(pixels[$1 * 4 + 2]) } / (64 * 64 * 3)
    }

    /// SwiftUI describes its views only once macOS has asked for them, as VoiceOver does.
    private static func wakeAccessibility() {
        func ask(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
            var answer: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &answer)
            return answer as? [AXUIElement] ?? []
        }
        for window in ask(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute) {
            for part in ask(window, kAXChildrenAttribute) { _ = ask(part, kAXChildrenAttribute) }
        }
    }

    /// Counts the buttons that VoiceOver finds, lists those without a name, and collects what
    /// everything on the screen says.
    ///
    /// The elements that SwiftUI makes answer the calls of NSAccessibility without
    /// adopting the protocol, so they are asked by the names of the calls.
    private static func buttons(in window: NSWindow) -> (named: Int, unnamed: [String], texts: Set<String>) {
        func ask(_ element: NSObject, _ call: String) -> Any? {
            let call = Selector(call)
            return element.responds(to: call) ? element.perform(call)?.takeUnretainedValue() : nil
        }
        wakeAccessibility()
        var (named, unnamed, texts): (Int, [String], Set<String>) = (0, [], [])
        var waiting: [(element: NSObject, path: String)] = window.contentView.map { [($0, "window")] } ?? []
        var kinds: [String: Int] = [:]
        while let (element, path) = waiting.popLast(), kinds.values.reduce(0, +) < 20_000 {
            let label = ask(element, "accessibilityLabel") as? String ?? ""
            let role = ask(element, "accessibilityRole") as? String ?? "none"
            if !label.isEmpty { texts.insert(label) }
            if let value = ask(element, "accessibilityValue") as? String, !value.isEmpty { texts.insert(value) }
            kinds["\(type(of: element)) \(role)", default: 0] += 1
            // The parts of a scroll bar are macOS's own.
            guard role != NSAccessibility.Role.scrollBar.rawValue else { continue }
            let inner = label.isEmpty ? path : "\(path) > \(label)"
            waiting += (ask(element, "accessibilityChildren") as? [NSObject] ?? []).map { ($0, inner) }
            guard role == NSAccessibility.Role.button.rawValue else { continue }
            let title = ask(element, "accessibilityTitle") as? String ?? ""
            if label.isEmpty && title.isEmpty { unnamed.append(path) } else { named += 1 }
        }
        if named == 0 { print("elements: \(kinds)") }
        return (named, unnamed, texts)
    }
}
