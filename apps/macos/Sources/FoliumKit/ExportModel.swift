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
    /// Somebody is picking a place in the window of macOS, which belongs to another program.
    public private(set) var isPlacing = false
    /// Somebody wants to see this version in the dialog.
    public var wanted: PhotoEdit?

    private let folium: Folium
    private let edit: EditModel
    private let room: @Sendable () -> UInt64
    /// Whether a file is on its way, also one whose dialog was closed.
    public var isSaving: Bool { line != nil }
    /// Only in the installed app, where a service makes the file (ADR 039, part two).
    private let desk: SaveDesk?
    /// The one that makes the file now.
    private var line: (any SaveLine)?
    /// Versions that are ready for somebody to pick a place, which was said already.
    private var told: Set<Int64> = []
    private var version: PhotoEdit?
    private var work: Task<Void, Never>?
    /// Files that are being written now, also after the dialog was closed.
    private var writing = 0
    private var generation = 0
    private var tending: Task<Void, Never>?
    /// The catalog as it was when `waiting` was read.
    private var looked: UInt64?
    /// Versions whose file is being made now, for an export that waited.
    private var going: Set<Int64> = []
    /// Versions that have failed to go out. They are tried again when somebody asks, or after the next start.
    private var failed: Set<Int64> = []

    /// `room` says how many bytes this Mac's disk has left.
    public init(folium: Folium, edit: EditModel, desk: SaveDesk? = nil, room: @escaping @Sendable () -> UInt64 = LibraryModel.freeSpace) {
        (self.folium, self.edit, self.desk, self.room) = (folium, edit, desk, room)
    }

    /// Whether the place is picked for each file, when that is ready.
    public var saves: Bool { desk != nil }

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
        stopPlacing()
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

    // MARK: Saving in the installed app

    private enum Saved {
        case outcome(ExportOutcome)
        case cancelled
        /// Something got that name in the last moment.
        case taken(String)
        case badName
        /// Nobody knows whether the file is there.
        case unknown(String, folder: String)
    }

    /// Lets somebody pick the place in the window of macOS, and has the file made there. `last` is where the last one went.
    /// `remember` gets the folder of this one.
    public func save(_ picked: PhotoEdit, startingAt last: String, remember: @escaping @MainActor (String) -> Void) {
        guard state == .ready, let version, version.id == picked.id, let desk, line == nil else { return }
        let line = desk.line()
        (state, trouble, self.line) = (.writing, nil, line)
        let mine = generation
        work = Task {
            defer {
                line.end()
                self.line = nil
            }
            var saved = await place(version, mine, desk, line, last, remember)
            // The picture was damaged, and nobody had noticed. It is made again, once.
            if case .outcome(.notFinished) = saved, mine == generation {
                state = .finishing
                await prepare(version, mine)
                guard mine == generation, state == .ready else { return }
                state = .writing
                saved = await place(version, mine, desk, line, last, remember)
            }
            await look()
            switch saved {
            case .outcome(let outcome): finish(outcome, isOpen: mine == generation)
            case .cancelled: if mine == generation { state = .ready }
            case .taken(let name): stay("Something else got the name \(name) in the meantime. Nothing was replaced. Choose another name.", mine)
            case .badName: stay("Choose a plainer name. It can't begin or end with a space or a dot, and some systems don't take \\ : * ? \" < > | in it. Nothing was written.", mine)
            case .unknown(let name, let folder):
                stay("Folium doesn't know whether \(name) was finished. Look in \(folder) before you export it again. What is there stays there.", mine)
            }
        }
    }

    private func stay(_ why: String, _ mine: Int) {
        if mine == generation { state = .ready }
        fail(why, mine)
    }

    /// Closes the window of macOS if it is open. Nothing was made then.
    private func stopPlacing() {
        if isPlacing { line?.end() }
    }

    private func place(_ version: PhotoEdit, _ mine: Int, _ desk: SaveDesk, _ line: any SaveLine, _ last: String, _ remember: @MainActor (String) -> Void) async -> Saved {
        let (folium, id, room, home, photos) = (folium, version.id, room(), desk.home, desk.photos())
        let judge: @Sendable (String, String) -> SaveVerdict = { folium.judgeSave(folder: $0, name: $1, home: home, photos: photos) }
        // It begins where the last one went, or else in the first of these that Folium would take.
        let starts = (last.isEmpty ? [] : [last]) + ["Pictures", "Desktop", "Documents"].map { home + "/" + $0 }
        let (started, start) = await Task.detached {
            (Result { try folium.startSave(edit: id, room: room) },
             starts.first { if case .fine = judge($0, "a.jpg") { true } else { false } } ?? home)
        }.value
        let (picture, checksum, proposed): (Data, String, String)
        switch started {
        case .success(.ready(let all, let sum, let name)): (picture, checksum, proposed) = (all, sum, name)
        case .success(.notFinished): return .outcome(.notFinished)
        case .success(.full): return .outcome(.full)
        case .success(.failed(let why)): return .outcome(.failed(why: why))
        case .failure(let error): return .outcome(.failed(why: error.sentence))
        }
        // The dialog was closed meanwhile, so nobody expects a window.
        guard mine == generation else { return .cancelled }
        isPlacing = true
        desk.handOver()
        let pick = await line.pick(picture, checksum: checksum, name: proposed, start: start)
        let wasClosed = mine != generation
        isPlacing = false
        let path: String
        switch pick {
        case .cancelled: return .cancelled
        // Folium has closed that window itself.
        case .failed where wasClosed: return .cancelled
        case .failed(let why): return .outcome(.failed(why: why))
        case .place(let picked): path = picked
        }
        guard !wasClosed, let slash = path.lastIndex(of: "/") else { return .cancelled }
        let (folder, name) = (slash == path.startIndex ? "/" : String(path[..<slash]), String(path[path.index(after: slash)...]))
        let called: String, disk: UInt64, number: UInt64
        switch await Task.detached(operation: { judge(folder, name) }).value {
        case .refused(let why): return .outcome(.refused(folder: why))
        case .wrongName: return .badName
        case .fine(let itsName, let itsDisk, let itsNumber): (called, disk, number) = (itsName, itsDisk, itsNumber)
        }
        remember(folder)
        let (waited, before) = (waits(id), waiting.first { $0.edit.id == id }?.begun)
        func note(_ step: SaveStep) async -> String? {
            guard waited else { return nil }
            return await Task.detached {
                do { try folium.noteSave(edit: id, step: step); return nil } catch { return error.sentence }
            }.value
        }
        // Nobody takes back what is being made.
        (writing, going) = (writing + 1, going.union([id]))
        defer { (writing, going) = (writing - 1, going.subtracting([id])) }
        // Its name is kept before the file is there, so that a crash leaves a trace.
        if let why = await note(.writing(fileName: name, checksum: checksum)) { return .outcome(.failed(why: why)) }
        let end = await line.write(disk: disk, folder: number)
        let saved: Saved = switch end {
        case .done: await Task.detached(operation: { judge(folder, name) }).value == .fine(folder: called, disk: disk, number: number)
            ? .outcome(.done(name: name, folder: called)) : .unknown(name, folder: called)
        case .taken: .taken(name)
        case .full: .outcome(.full)
        case .moved: .outcome(.folderGone)
        case .failed(let why): .outcome(.failed(why: why))
        case .broken: .outcome(.broken(name: name))
        case .unknown: .unknown(name, folder: called)
        }
        switch saved {
        case .outcome(.done): _ = await note(.done)
        case .outcome(.broken), .unknown: _ = await note(.broken)
        default:
            // Of an earlier file nobody knows more than before.
            if let before {
                _ = await note(.writing(fileName: before, checksum: checksum))
                _ = await note(.broken)
            } else {
                _ = await note(.nothing)
            }
        }
        return saved
    }

    /// The original is away. Somebody picks the place once its picture is ready.
    public func saveLater(_ picked: PhotoEdit) {
        guard state == .away, let version, version.id == picked.id else { return }
        keep(version) { folium, id in
            try folium.orderSave(edit: id)
            return nil
        }
    }

    // MARK: Exports that wait

    /// Whether this version waits to go out.
    public func waits(_ edit: Int64) -> Bool { waiting.contains { $0.edit.id == edit } }

    /// Whether it has failed to go out since Folium was started.
    public var hasFailed: Bool { version.map { failed.contains($0.id) } ?? false }

    /// What has to happen before an export goes out. Pictures are finished only while Edit is closed.
    public var condition: String { "the original is back" + (edit.state == .closed ? "" : " and Edit is closed") }

    /// The folder was picked when the original was away, and it may be back by now.
    public func send(_ picked: PhotoEdit, to folder: String) {
        let mine = generation
        Task {
            while mine == generation, state == .finishing { try? await Task.sleep(for: .milliseconds(20)) }
            guard mine == generation else { return }
            if state == .away { exportLater(picked, to: folder) } else { export(picked, to: folder) }
        }
    }

    /// The original is away. The file is made by itself when it is back.
    public func exportLater(_ picked: PhotoEdit, to folder: String) {
        guard state == .away, let version, version.id == picked.id else { return }
        keep(version) { folium, id in try folium.orderExport(edit: id, folder: folder) }
    }

    private func keep(_ version: PhotoEdit, _ order: @escaping @Sendable (Folium, Int64) throws -> RefusedFolder?) {
        let (folium, mine, name) = (folium, generation, plan?.fileName ?? "The picture")
        Task {
            let made = await Task.detached { Result { try order(folium, version.id) } }.value
            failed.remove(version.id)
            told.remove(version.id)
            await look()
            switch made {
            case .success(nil):
                notice = Notice(saves ? "Folium says when \(name) is ready, once \(condition)." : "\(name) is exported when \(condition).")
                if mine == generation { close() }
            case .success(let refused?): fail(Self.sentence(.refused(folder: refused)), mine)
            case .failure(let error): fail(error.sentence, mine)
            }
        }
    }

    /// Nothing is written later. The version stays as it is.
    public func takeBack() {
        guard let order, state != .writing else { return }
        let (folium, mine, id) = (folium, generation, order.edit.id)
        Task {
            guard await isStillMine(id, mine) else { return }
            let done = await Task.detached { Result { try folium.withdrawExport(edit: id) } }.value
            await look()
            guard case .failure(let error) = done else {
                notice = Notice(order.folder == nil && (order.begun != nil || order.isPaused)
                    ? "Folium no longer waits to export \(order.fileName). A file that is there stays there." : "\(order.fileName) is not exported.")
                if mine == generation { close() }
                return
            }
            fail(error.sentence, mine)
        }
    }

    /// The dialog can open while the file is being made already. Then it is made, and the dialog closes.
    private func isStillMine(_ id: Int64, _ mine: Int) async -> Bool {
        while going.contains(id) { try? await Task.sleep(for: .milliseconds(20)) }
        guard mine == generation else { return false }
        if waits(id) { return true }
        close()
        return false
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
            guard await isStillMine(order.edit.id, mine) else { return }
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
            // A version can have got another name.
            if looked != folium.libraryRevision() { await look() }
            var (made, troubles): ([String], [String]) = ([], [])
            await sayReady()
            for order in waiting where order.folder != nil && !order.isPaused && !failed.contains(order.edit.id) {
                let (folium, id) = (folium, order.edit.id)
                let isFinished = await Task.detached { (try? folium.planExport(edit: id).isFinished) ?? false }.value
                // Whoever has the dialog open decides there, and may have done so meanwhile.
                guard isFinished, id != version?.id, waits(id), !going.contains(id) else { continue }
                let outcome = await carryOut(order, isAsked: false)
                switch outcome {
                case .done(let name, let folder): made.append("\(name) is in \(folder).")
                // Its picture was damaged, and is made again.
                case .notFinished: break
                case .broken: troubles.append(Self.sentence(outcome) + " To try again, export the version once more.")
                default: troubles.append("\(order.fileName) still waits. " + Self.sentence(outcome))
                }
            }
            // All of them in one message, because the next one would take the place of the last.
            if troubles.count > 1 || !troubles.isEmpty && !made.isEmpty {
                let others = made.isEmpty ? "" : ", and \(made.count) \(made.count == 1 ? "is" : "are") made"
                notice = Notice("\(troubles.count) \(troubles.count == 1 ? "export" : "exports") could not go out\(others). See File, Exports That Wait.", isTrouble: true)
            } else if let trouble = troubles.first {
                notice = Notice(trouble, isTrouble: true)
            } else if let first = made.first {
                notice = Notice(made.count == 1 ? first : "\(made.count) exports that waited are made.")
            }
        }
    }

    /// Exports whose place is still to be picked are ready. Each is said once, until Folium starts again.
    private func sayReady() async {
        var ready: [String] = []
        for order in waiting where order.folder == nil && !told.contains(order.edit.id) && order.edit.id != version?.id {
            let (folium, id) = (folium, order.edit.id)
            guard await Task.detached(operation: { (try? folium.planExport(edit: id).isFinished) ?? false }).value else { continue }
            told.insert(id)
            ready.append(order.fileName)
        }
        guard let first = ready.first else { return }
        notice = Notice("\(ready.count == 1 ? "\(first) is" : "\(ready.count) exports are") ready. See File, Exports That Wait.")
    }

    /// For checks: until nothing that can go out now still waits.
    public func rest() async {
        await tending?.value
        tend()
        await tending?.value
    }

    private func carryOut(_ order: WaitingExport, isAsked: Bool) async -> ExportOutcome {
        let (folium, id, room) = (folium, order.edit.id, room())
        (writing, going) = (writing + 1, going.union([id]))
        defer { (writing, going) = (writing - 1, going.subtracting([id])) }
        let outcome = await Task.detached {
            do { return try folium.carryOutExport(edit: id, room: room, asked: isAsked) } catch { return ExportOutcome.failed(why: error.sentence) }
        }.value
        // It is said once, and not every second.
        switch outcome {
        case .done, .notFinished: failed.remove(id)
        default: failed.insert(id)
        }
        await look()
        return outcome
    }

    private func look() async {
        let (folium, revision) = (folium, folium.libraryRevision())
        guard let found = await Task.detached(operation: { try? folium.waitingExports() }).value else { return }
        (waiting, looked) = (found, revision)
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
        case .refused(.photos): "That is a folder with your photos, and Folium writes nothing there. Choose another one."
        case .refused(.package): "That folder belongs to a program, such as a photo library. Choose another one."
        case .full: "This Mac has too little room. Folium leaves 1 GB free. Nothing was written."
        case .broken(let name): "\(name) is not complete, so please do not use it. Folium never removes a file and leaves it in the folder."
        case .failed(let why): "The file could not be made: \(why.hasSuffix(".") ? String(why.dropLast()) : why). Nothing was written."
        }
    }

    public var isWriting: Bool { writing > 0 }

    /// Whoever quits waits for the file, or a part of it would lie there under its good name.
    public func writeBeforeQuit(within limit: Duration = .seconds(10)) async {
        stopPlacing()
        let end = ContinuousClock.now + limit
        while isWriting, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: For checks

    public var isBusy: Bool { state == .finishing || state == .writing && !isPlacing }
}
