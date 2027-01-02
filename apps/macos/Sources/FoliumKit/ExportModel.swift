import FoliumBindings
import Foundation
import Observation

/// One version on its way out of Folium, as a new file in a folder that was just picked (ADR 026).
@MainActor
@Observable
public final class ExportModel {
    public enum State: Equatable, Sendable {
        case closed
        /// The finished picture is being made. That takes some seconds.
        case finishing
        /// The original is needed for that, and is away.
        case away
        case ready
        case writing
        /// There is no picture to export.
        case impossible(String)
    }

    public private(set) var state = State.closed
    public private(set) var plan: ExportPlan?
    /// Why the last try has made no good file.
    public private(set) var trouble: String?
    public private(set) var notice: Notice?
    /// Exports that wait for their original (ADR 039), the oldest first.
    public private(set) var waiting: [WaitingExport] = []
    /// Somebody wants to see this version in the dialog.
    public var wanted: PhotoEdit?

    private let folium: Folium
    private let edit: EditModel
    private let room: @Sendable () -> UInt64
    private var version: PhotoEdit?
    private var work: Task<Void, Never>?
    /// Files that are being written now, also after the dialog was closed.
    private var writing = 0
    private var generation = 0
    private var tending: Task<Void, Never>?
    private var hasLooked = false
    /// Versions that have failed to go out. They are tried again when somebody asks, or after the next start.
    private var failed: Set<Int64> = []

    /// `room` says how many bytes this Mac's disk has left.
    public init(folium: Folium, edit: EditModel, room: @escaping @Sendable () -> UInt64 = LibraryModel.freeSpace) {
        (self.folium, self.edit, self.room) = (folium, edit, room)
    }

    public func open(_ version: PhotoEdit) {
        close()
        (self.version, state) = (version, .finishing)
        let mine = generation
        work = Task {
            await look()
            await prepare(version, mine)
        }
    }

    /// The export of the version in the dialog, if it waits already.
    public var order: WaitingExport? { waiting.first { $0.edit.id == version?.id } }

    /// Nothing goes on after this, but a file that is being written is written to its end.
    public func close() {
        generation += 1
        if state != .writing { work?.cancel() }
        (state, version, plan, trouble) = (.closed, nil, nil, nil)
    }

    /// Finds out what the file will be. A version without a picture gets it now.
    private func prepare(_ version: PhotoEdit, _ mine: Int) async {
        while mine == generation {
            let (folium, id) = (folium, version.id)
            let found = await Task.detached { Result { try folium.planExport(edit: id) } }.value
            guard mine == generation else { return }
            switch found {
            case .failure(let error): return state = .impossible(error.sentence)
            case .success(let plan):
                self.plan = plan
                if plan.isFinished { return state = .ready }
            }
            if state != .away { state = .finishing }
            let made = await edit.finishNow(version)
            guard mine == generation else { return }
            switch made {
            case .done: continue
            case .away:
                state = .away
                try? await Task.sleep(for: .milliseconds(500))
            case .failed(let why): return state = .impossible(why)
            }
        }
    }

    /// Makes the file. The dialog closes when it is there, and stays when it is not. The folder was
    /// picked for this version, and another one does not go there.
    public func export(_ picked: PhotoEdit, to folder: String) {
        guard state == .ready, let version, version.id == picked.id else { return }
        (state, trouble) = (.writing, nil)
        writing += 1
        let mine = generation
        work = Task {
            defer { writing -= 1 }
            var outcome = await export(version, folder)
            // The picture was damaged, and nobody had noticed. It is made again, once.
            if outcome == .notFinished, mine == generation {
                state = .finishing
                await prepare(version, mine)
                guard mine == generation, state == .ready else { return }
                state = .writing
                outcome = await export(version, folder)
            }
            finish(outcome, isOpen: mine == generation)
        }
    }

    // MARK: Exports that wait

    /// Whether this version waits to go out.
    public func waits(_ edit: Int64) -> Bool { waiting.contains { $0.edit.id == edit } }

    /// The original is away. The file is made by itself when it is back.
    public func exportLater(_ picked: PhotoEdit, to folder: String) {
        guard state == .away, let version, version.id == picked.id else { return }
        let (folium, mine, name) = (folium, generation, plan?.fileName ?? "The picture")
        Task {
            let made = await Task.detached { Result { try folium.orderExport(edit: version.id, folder: folder) } }.value
            failed.remove(version.id)
            await look()
            switch made {
            case .success(nil):
                notice = Notice("\(name) is exported when the original is back.")
                if mine == generation { close() }
            case .success(let refused?): fail(Self.sentence(.refused(folder: refused)), mine)
            case .failure(let error): fail(error.sentence, mine)
            }
        }
    }

    /// Nothing is written later. The version stays as it is.
    public func takeBack() {
        guard let order, state != .writing else { return }
        let (folium, mine) = (folium, generation)
        Task {
            let done = await Task.detached { Result { try folium.withdrawExport(edit: order.edit.id) } }.value
            await look()
            guard case .failure(let error) = done else {
                notice = Notice("\(order.fileName) is not exported.")
                if mine == generation { close() }
                return
            }
            fail(error.sentence, mine)
        }
    }

    private func fail(_ why: String, _ mine: Int) {
        if mine == generation { trouble = why } else { notice = Notice(why, isTrouble: true) }
    }

    /// Makes the file of the export in the dialog that has waited, in the folder that was picked for it.
    public func exportNow() {
        guard state == .ready, let order else { return }
        (state, trouble) = (.writing, nil)
        let mine = generation
        work = Task {
            let outcome = await carryOut(order, isAsked: true)
            guard outcome == .notFinished, mine == generation, let version else { return finish(outcome, isOpen: mine == generation) }
            state = .finishing
            await prepare(version, mine)
        }
    }

    /// Carries out what has waited, as soon as its picture is there. It is asked for again and again.
    public func tend() {
        guard tending == nil else { return }
        tending = Task {
            defer { tending = nil }
            if !hasLooked { await look() }
            // Whoever has the dialog open decides there.
            for order in waiting where !order.isPaused && !failed.contains(order.edit.id) && order.edit.id != version?.id {
                let (folium, id) = (folium, order.edit.id)
                let isFinished = await Task.detached { (try? folium.planExport(edit: id).isFinished) ?? false }.value
                guard isFinished, id != version?.id else { continue }
                let outcome = await carryOut(order, isAsked: false)
                switch outcome {
                case .done(let name, let folder): notice = Notice("\(name) is in \(folder).")
                // Its picture was damaged, and is made again.
                case .notFinished: break
                case .broken:
                    notice = Notice(Self.sentence(outcome) + " To try again, export the version once more.", isTrouble: true)
                default:
                    failed.insert(id)
                    notice = Notice("\(order.fileName) still waits. " + Self.sentence(outcome), isTrouble: true)
                }
            }
        }
    }

    /// For checks: until nothing that can go out now still waits.
    public func rest() async {
        await tending?.value
        tend()
        await tending?.value
    }

    private func carryOut(_ order: WaitingExport, isAsked: Bool) async -> ExportOutcome {
        writing += 1
        defer { writing -= 1 }
        let (folium, id, room) = (folium, order.edit.id, room())
        let outcome = await Task.detached {
            do { return try folium.carryOutExport(edit: id, room: room, asked: isAsked) } catch { return ExportOutcome.failed(why: error.sentence) }
        }.value
        if isAsked { failed.remove(id) }
        await look()
        return outcome
    }

    private func look() async {
        let folium = folium
        guard let found = await Task.detached(operation: { try? folium.waitingExports() }).value else { return }
        (waiting, hasLooked) = (found, true)
    }

    /// macOS has not opened its window for a folder.
    public func hasNoFolderWindow() {
        if state == .ready || state == .away { trouble = "macOS did not open its window for a folder. Please try again." }
    }

    private func export(_ version: PhotoEdit, _ folder: String) async -> ExportOutcome {
        let (folium, id, room) = (folium, version.id, room())
        return await Task.detached {
            do { return try folium.exportEdit(edit: id, folder: folder, room: room) } catch { return .failed(why: error.sentence) }
        }.value
    }

    private func finish(_ outcome: ExportOutcome, isOpen: Bool) {
        if case .done(let name, let folder) = outcome {
            notice = Notice("\(name) is in \(folder).")
            if isOpen { close() }
            return
        }
        let why = Self.sentence(outcome)
        // Whoever has closed the dialog has to know it as well.
        guard isOpen else { return notice = Notice(why, isTrouble: true) }
        (state, trouble) = (.ready, why)
    }

    static func sentence(_ outcome: ExportOutcome) -> String {
        switch outcome {
        case .done: ""
        case .notFinished: "The finished picture cannot be read. Nothing was written."
        case .refused(.notThere), .folderGone: "That folder is no longer there. Nothing was written."
        case .refused(.otherDisk): "Folium exports only to this Mac's own disk for now. Choose a folder there, such as Pictures."
        case .refused(.library): "OneDrive, iCloud Drive and other programs keep their own files there. Choose another folder, such as Pictures."
        case .refused(.package): "That folder belongs to a program, such as a photo library. Choose another one."
        case .full: "This Mac has too little room. Folium leaves 1 GB free. Nothing was written."
        case .broken(let name): "\(name) is not complete, so please do not use it. Folium never removes a file and leaves it in the folder."
        case .failed(let why): "The file could not be made: \(why.hasSuffix(".") ? String(why.dropLast()) : why). Nothing was written."
        }
    }

    public var isWriting: Bool { writing > 0 }

    /// Whoever quits waits for the file, or a part of it would lie there under its good name.
    public func writeBeforeQuit(within limit: Duration = .seconds(10)) async {
        let end = ContinuousClock.now + limit
        while isWriting, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: For checks

    public var isBusy: Bool { state == .finishing || state == .writing }
}
