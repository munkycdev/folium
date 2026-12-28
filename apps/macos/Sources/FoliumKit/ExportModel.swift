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

    private let folium: Folium
    private let edit: EditModel
    private let room: @Sendable () -> UInt64
    private var version: PhotoEdit?
    private var work: Task<Void, Never>?
    /// Files that are being written now, also after the dialog was closed.
    private var writing = 0
    private var generation = 0

    /// `room` says how many bytes this Mac's disk has left.
    public init(folium: Folium, edit: EditModel, room: @escaping @Sendable () -> UInt64 = LibraryModel.freeSpace) {
        (self.folium, self.edit, self.room) = (folium, edit, room)
    }

    public func open(_ version: PhotoEdit) {
        close()
        (self.version, state) = (version, .finishing)
        let mine = generation
        work = Task { await prepare(version, mine) }
    }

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

    /// macOS has not opened its window for a folder.
    public func hasNoFolderWindow() {
        if state == .ready { trouble = "macOS did not open its window for a folder. Please try again." }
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
