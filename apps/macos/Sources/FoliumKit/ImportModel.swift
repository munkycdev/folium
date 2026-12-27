import FoliumBindings
import Foundation
import Observation

/// What the import screen should show. Derived from the engine, never stored.
public enum ImportPhase: Equatable, Sendable {
    /// No card is connected and nothing is outstanding.
    case noCard
    /// The card left before its import finished.
    case needsCard(files: Int)
    /// A card is waiting for a decision.
    case asking
    /// The photographer chose Not now, or stopped an import.
    case leftAlone
    /// Files are moving.
    case importing
    /// Approved work is waiting for something.
    case waiting(Waiting)
    /// The last import ended with every file verified.
    case finished
    /// The last import ended with files that need the photographer.
    case problems
}

/// Drives one import screen. Every action is an engine command, so buttons,
/// menus and shortcuts cannot do anything a headless run cannot.
@MainActor
@Observable
public final class ImportModel {
    public private(set) var card: CardState?
    public private(set) var lastImport: ImportSummary?
    public private(set) var waiting = Waiting.nothing
    public private(set) var isWorking = false
    /// Whether the rest of the drive is being read, behind everything else.
    public private(set) var isReadingDrive = false
    /// The cards that hold photos without a counted copy, from all imports.
    public private(set) var neededCards: [NeededCard] = []
    /// How many photos still wait for a picture that only the card can give.
    public private(set) var picturesLeft: UInt64 = 0
    /// What Folium reads on the drive, apart from copying to it.
    public private(set) var inspection = Inspection.nothing
    public private(set) var message: String?
    /// The photos of the card, while the photographer chooses from them.
    public private(set) var picker: PickerModel?

    /// The engine, for the simulation controls and for tests.
    public let folium: Folium
    private let pace: UInt32
    private let shrink: @Sendable (Data) -> Data?
    private let poster: Poster
    private var workAgain = false
    private var readAgain = false
    private var askedForCards: ContinuousClock.Instant?

    /// `shrink` and `poster` make the pictures of the picker.
    public init(folium: Folium, paceMilliseconds: UInt32 = 0,
                shrink: @escaping @Sendable (Data) -> Data? = { $0 }, poster: @escaping Poster = { _, _ in nil }) {
        (self.folium, self.shrink, self.poster) = (folium, shrink, poster)
        pace = paceMilliseconds
        refresh()
    }

    public var phase: ImportPhase {
        guard let card else {
            let left = lastImport.map { Int($0.pending + $0.unverified) } ?? 0
            return left > 0 ? .needsCard(files: left) : .noCard
        }
        if card.standing == .approved {
            return isWorking || waiting == .nothing ? .importing : .waiting(waiting)
        }
        if card.standing == .asking { return .asking }
        // An earlier import says nothing about what is on the card now.
        guard let last = card.summary, card.resumable == 0, card.imported else { return .leftAlone }
        if last.complete { return .finished }
        // Every file is written, and the archive left before the last was checked.
        if last.problems.isEmpty { return .waiting(waiting == .nothing ? .archive : waiting) }
        return .problems
    }

    /// Whether a card is connected with no import in progress.
    public var canDecide: Bool {
        card.map { $0.standing != .approved } ?? false
    }

    /// The import whose photos can be looked at, although not all of them are copied.
    public var shown: ImportSummary? {
        (card == nil ? lastImport : card?.summary).flatMap { $0.shown > 0 ? $0 : nil }
    }

    /// What the page says about photos that nothing but a card holds.
    public var warnings: [String] {
        neededCards.map(\.warning)
            + (picturesLeft > 0 && card != nil ? ["Leave the card in. \(counted(Int(picturesLeft), "picture")) \(picturesLeft == 1 ? "is" : "are") still being made."] : [])
    }

    // MARK: Decisions

    public func importNew() {
        decide { try folium.importNew(mount: $0) }
    }

    public func importSelected() {
        guard let picker, !picker.selection.isEmpty else { return }
        let names = picker.files.map(\.name).filter(picker.selection.contains)
        // The engine takes from its own list what is approved, so that must still be there.
        attempt { try folium.importSelected(mount: picker.mount, names: names) }
        closePicker()
        startWork()
    }

    public func resumeImport() {
        decide { try folium.resumeImport(mount: $0) }
    }

    /// Not now, Escape, closing the prompt, and Stop.
    public func leaveAlone() {
        closePicker()
        decide { try folium.leaveAlone(mount: $0) }
    }

    /// Tries failed files again. The files already on the archive stay there.
    public func tryAgain() {
        decide {
            _ = try folium.retry(mount: $0)
            try folium.resumeImport(mount: $0)
        }
    }

    /// The photographer has read what is odd about the drive, and lets Folium go on or look
    /// again. If something else stands in the way by now, that is shown first.
    public func goOn() {
        attempt { try folium.answerDrive(shown: waiting) }
        startWork()
    }

    public func chooseItems() {
        closePicker()
        attempt {
            guard let card else { return }
            picker = PickerModel(folium: folium, mount: card.mount, label: card.label,
                                 files: try folium.openPicker(mount: card.mount), shrink: shrink, poster: poster)
        }
    }

    public func cancelPicker() {
        closePicker()
        refresh()
    }

    /// Nothing can be read on the card any more, unless something else allows it.
    private func closePicker() {
        picker?.close()
        picker = nil
    }

    private func decide(_ command: (String) throws -> Void) {
        guard let mount = card?.mount else { return }
        attempt { try command(mount) }
        startWork()
    }

    private func attempt(_ command: () throws -> Void) {
        do {
            try command()
            message = nil
        } catch {
            message = error.sentence
        }
        refresh()
    }

    // MARK: Work

    /// Reads what the engine knows. Cheap enough to call while work runs.
    public func refresh() {
        do {
            let cards = try folium.cards()
            if let picker, !cards.contains(where: { $0.mount == picker.mount }) { closePicker() }
            let shown = cards.first { $0.mount == card?.mount }
            // A running import is shown to its end, and an open picker stays with its card.
            // Then every card gets its question.
            card = if let shown, picker != nil || shown.standing == .asking {
                shown
            } else {
                cards.first { $0.standing == .approved } ?? cards.first { $0.standing == .asking }
                    ?? shown ?? cards.first
            }
            lastImport = try folium.lastImport()
            inspection = folium.inspection()
            // This takes a while in a large catalog, and the page asks ten times a second.
            if !isWorking || askedForCards.map({ .now - $0 > .seconds(1) }) ?? true {
                neededCards = try folium.neededCards()
                askedForCards = .now
            }
            // Counting takes a while, and the number is of use only once the files are read.
            if !isWorking { picturesLeft = try folium.picturesFromCard(free: LibraryModel.freeSpace()) }
        } catch {
            message = error.sentence
        }
    }

    /// Lets the engine work away from the main thread until it is idle.
    public func startWork() {
        guard !isWorking else {
            workAgain = true
            return
        }
        isWorking = true
        Task { await work() }
    }

    private func work() async {
        var failed = false
        repeat {
            workAgain = false
            let (folium, pace) = (folium, pace)
            let result = await Task.detached { Result { try folium.work(paceMs: pace) } }.value
            switch result {
            case .success(let idle): waiting = idle
            case .failure(let error):
                message = error.sentence
                // What failed may be over, such as a card that left. Then the drive is looked at anew.
                if !failed { (failed, workAgain) = (true, true) }
            }
        } while workAgain
        isWorking = false
        refresh()
        readDrive()
    }

    /// Reads the files on the drive that nobody has read, once nothing else is to be done. All
    /// that can give it more to do ends with `work`.
    private func readDrive() {
        guard !isReadingDrive else {
            readAgain = true
            return
        }
        isReadingDrive = true
        let folium = folium
        Task {
            let result = await Task.detached(priority: .utility) { Result { try folium.readDrive() } }.value
            isReadingDrive = false
            let again = readAgain
            readAgain = false
            switch result {
            // What it has found can raise a question, or need a new look at the drive.
            case .success(true): startWork()
            case .success(false): if again { readDrive() }
            case .failure(let error):
                message = error.sentence
                // What happened meanwhile may have put it right.
                if again { readDrive() }
            }
        }
    }

    /// Waits for the current work to end.
    public func settle() async {
        while isWorking { try? await Task.sleep(for: .milliseconds(2)) }
    }

    /// Waits until the rest of the drive was read, too.
    public func settleDrive() async {
        while isWorking || isReadingDrive { try? await Task.sleep(for: .milliseconds(2)) }
    }

    // MARK: Synthetic hardware

    public func simulateCardInserted() {
        attempt { _ = try folium.simulateCardInserted() }
        startWork()
    }

    public func simulateOtherCardInserted() {
        attempt { _ = try folium.simulateOtherCardInserted() }
        startWork()
    }

    /// A card with real pictures from two days.
    public func simulateTripCardInserted() {
        attempt { _ = try folium.simulateTripCardInserted() }
        startWork()
    }

    /// The card of the trip with a photo that has no date, and files that are no photos.
    public func simulateMixedCardInserted() {
        attempt { _ = try folium.simulateMixedCardInserted() }
        startWork()
    }

    /// The same card after a camera has emptied it.
    public func simulateEmptiedCardInserted() {
        attempt { _ = try folium.simulateEmptiedCardInserted() }
        startWork()
    }

    /// - Parameter betweenFiles: Lets the file at hand be copied first. Without that, a part of
    ///   it may stay on the drive, or not.
    public func simulateCardRemoved(betweenFiles: Bool = false) {
        guard let mount = card?.mount else { return }
        attempt {
            if betweenFiles {
                try folium.simulateCardRemovedBetweenFiles(mount: mount)
            } else {
                try folium.simulateCardRemoved(mount: mount)
            }
        }
    }

    public func simulateArchive(_ volume: String?) {
        folium.simulateArchive(volume: volume)
        refresh()
        startWork()
    }
}
