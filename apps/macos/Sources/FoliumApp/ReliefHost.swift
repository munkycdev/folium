import AppKit
import ExtensionFoundation
import ExtensionKit
import FoliumKit
import FoliumLink
import FoliumMapTiler
import SwiftUI
import Synchronization

extension AppExtensionPoint {
    /// The place in Folium for the map with relief. Only the part in Folium's own bundle asks for it.
    @Definition static var map: AppExtensionPoint {
        Name("map")
        UserInterface()
    }
}

/// The map with relief on the page Places. Another program draws it, and Folium only gives it room (ADR 033).
struct ReliefGround: NSViewRepresentable {
    let places: PlacesModel
    let online: OnlineMap

    func makeCoordinator() -> ReliefHost { ReliefHost(places, online) }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.start()
        return context.coordinator.place
    }

    func updateNSView(_ view: NSView, context: Context) {
        // The page begins where the offline map is, once that knows it.
        if places.shown != nil { context.coordinator.session.lookAgain() }
    }

    static func dismantleNSView(_ view: NSView, coordinator: ReliefHost) { coordinator.stop() }
}

/// Finds the part that draws the map, starts it, and brings the two together.
@MainActor
final class ReliefHost: NSObject, EXHostViewControllerDelegate {
    let place = NSView()
    private(set) var session: ReliefSession!
    private let online: OnlineMap
    private var controller: EXHostViewController?
    private var connection: NSXPCConnection?
    private var desk: Desk?
    private var search: Task<Void, Never>?
    private var part: AppExtensionIdentity?
    /// How often macOS was asked to start it.
    private var starts = 0
    private var isOver = false

    init(_ places: PlacesModel, _ online: OnlineMap) {
        self.online = online
        super.init()
        session = ReliefSession(places: places, online: online) { [weak self] text in
            (self?.connection?.remoteObjectProxy as? any ReliefPage)?.order(text)
        }
        session.startAgain = { [weak self] in self?.startAgain() ?? false }
        session.isVisible = { [weak self] in self?.place.window?.occlusionState.contains(.visible) ?? false }
    }

    func start() {
        search = Task {
            guard InstalledApp.isThis else { return session.end(.notInstalled) }
            guard let part = await Self.find() else { return session.end(.notStarted) }
            guard !Task.isCancelled else { return }
            self.part = part
            show(part)
        }
    }

    private static func find() async -> AppExtensionIdentity? {
        guard let monitor = try? await AppExtensionPoint.Monitor(appExtensionPoint: .map) else { return nil }
        let own = (Bundle.main.bundleIdentifier ?? "") + ".relief"
        for _ in 0..<100 {
            // Another app may not take this place.
            if let part = monitor.state.identities.first(where: { $0.bundleIdentifier == own }) { return part }
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return nil }
        }
        return nil
    }

    private func show(_ part: AppExtensionIdentity) {
        starts += 1
        let controller = EXHostViewController()
        controller.delegate = self
        controller.view.frame = place.bounds
        controller.view.autoresizingMask = [.width, .height]
        place.addSubview(controller.view)
        controller.configuration = .init(appExtension: part, sceneID: Relief.scene)
        self.controller = controller
    }

    func hostViewControllerDidActivate(_ viewController: EXHostViewController) {
        guard !isOver, viewController === controller, let pieces = online.pieces, let connection = try? viewController.makeXPCConnection() else { return }
        let desk = Desk(pieces) { [weak self] text in self?.session.hear(text) }
        connection.exportedInterface = NSXPCInterface(with: ReliefDesk.self)
        connection.exportedObject = desk
        connection.remoteObjectInterface = NSXPCInterface(with: ReliefPage.self)
        (self.connection, self.desk) = (connection, desk)
        connection.resume()
        // macOS brings the two together with the first word that is said, and the page begins only then. It has nothing to do yet.
        (connection.remoteObjectProxy as? any ReliefPage)?.order("{}")
    }

    /// macOS calls this up to twice for one end.
    func hostViewControllerWillDeactivate(_ viewController: EXHostViewController, error: (any Error)?) {
        if !isOver, viewController === controller { session.fail() }
    }

    /// Whether macOS starts it or not, it says nothing. `ReliefSession` waits for the page.
    private func startAgain() -> Bool {
        guard !isOver, starts < 3, let part else { return false }
        letGo()
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !isOver, controller == nil { show(part) }
        }
        return true
    }

    private func letGo() {
        desk?.close()
        connection?.invalidate()
        controller?.view.removeFromSuperview()
        (desk, connection, controller) = (nil, nil, nil)
    }

    func stop() {
        isOver = true
        search?.cancel()
        session.end()
        letGo()
    }
}

/// What the page may ask of Folium. The calls come from another program and on another thread.
private final class Desk: NSObject, ReliefDesk, Sendable {
    private let pieces: MapRelay
    private let hear: @MainActor @Sendable (String) -> Void
    private let asked = Mutex<[Int: Task<Void, Never>]>([:])
    /// How many words of the page Folium has not listened to yet.
    private let unheard = Mutex(0)

    init(_ pieces: MapRelay, hear: @escaping @MainActor @Sendable (String) -> Void) { (self.pieces, self.hear) = (pieces, hear) }

    func said(_ text: String) {
        // A page that talks without end is not listened to.
        guard text.utf8.count < 300_000, unheard.withLock({ $0 += 1; return $0 }) < 300 else { return unheard.withLock { $0 -= 1 } }
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { hear(text) }
            unheard.withLock { $0 -= 1 }
        }
    }

    func piece(_ name: String, number: Int, _ reply: @escaping @Sendable (Data?, Int) -> Void) {
        guard let piece = MapPiece(name) else { return reply(nil, MapTilerProblem.nothingThere.rawValue) }
        asked.withLock { asked in
            asked[number] = Task { [self] in
                do throws(MapTilerProblem) { reply(try await pieces.piece(piece), 0) } catch { reply(nil, error.rawValue) }
                self.asked.withLock { $0[number] = nil }
            }
        }
    }

    func drop(_ number: Int) { asked.withLock { $0.removeValue(forKey: number) }?.cancel() }

    func close() { asked.withLock { asked in asked.values.forEach { $0.cancel() }; asked = [:] } }
}

// MARK: The hand

/// Takes what the pointer does over the map with relief and tells the page. The page itself gets no pointer and no key.
struct ReliefHand: NSViewRepresentable {
    let places: PlacesModel

    func makeNSView(context: Context) -> Surface { Surface(places) }
    func updateNSView(_ view: Surface, context: Context) {}

    final class Surface: NSView {
        private let places: PlacesModel
        /// Whether the drag that is under way turns the map.
        private var isTurning = false
        /// Where the button went down, until the pointer moves. The page hears of it only then, because it ends the way closer.
        private var start: CGPoint?
        private var isPressed = false

        init(_ places: PlacesModel) {
            self.places = places
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        private func at(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount > 0, event.clickCount.isMultiple(of: 2) { places.zoom(by: 1, at: at(event)) }
            down(event, isTurning: event.modifierFlags.contains(.control))
        }

        override func mouseDragged(with event: NSEvent) { drag(event) }
        override func mouseUp(with event: NSEvent) { up(event) }

        override func rightMouseDown(with event: NSEvent) { down(event, isTurning: true) }
        override func rightMouseDragged(with event: NSEvent) { drag(event) }
        override func rightMouseUp(with event: NSEvent) { up(event) }

        private func down(_ event: NSEvent, isTurning: Bool) {
            guard !isPressed else { return }
            (start, self.isTurning) = (at(event), isTurning)
        }

        private func drag(_ event: NSEvent) {
            if let start {
                places.order(.press(start, isTurning: isTurning))
                (self.start, isPressed) = (nil, true)
            }
            if isPressed { places.order(.move(at(event), isTurning: isTurning)) }
        }

        private func up(_ event: NSEvent) {
            if isPressed { places.order(.release(at(event), isTurning: isTurning)) }
            (start, isPressed) = (nil, false)
        }

        override func magnify(with event: NSEvent) {
            if event.magnification > -1, event.magnification != 0 { places.order(.pinch(by: log2(1 + event.magnification), at: at(event))) }
        }

        /// Turned to the left, the map turns to the left, and then more of the east is up.
        override func rotate(with event: NSEvent) { places.order(.twist(by: Double(event.rotation))) }
    }
}
