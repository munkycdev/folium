import FoliumBindings
import Foundation
import Observation

/// The Edit page: one photo at a time, what is set, and its versions (ADR 023).
///
/// Values are on the page at once. Pictures follow as fast as the helper makes them, and what is
/// stored follows in the order in which it was done. No file of a photo is ever written.
@MainActor
@Observable
public final class EditModel {
    public enum State: String, Sendable {
        case closed, opening, ready
        /// The photo has no file that can be edited.
        case video
        /// The drive or the card with the file is not connected, or has never had it.
        case away, nowhere
        /// The file on the drive is not the one that Folium has checked.
        case changed
        case unreadable
        /// A newer Folium has edited it.
        case newer
        /// The helper has stopped twice with this photo.
        case stopped
        /// This build has no helper.
        case missing
    }

    public enum Stage: String, CaseIterable, Identifiable, Sendable {
        case before, split, after
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
    }

    /// A picture on the page, and what it belongs to.
    public struct Shown: Identifiable, Sendable {
        public let id = UUID()
        public let picture: Developed
        public let histogram: Histogram
        let set: Adjustments
        /// Whether it is exact, or a sketch with fewer pixels.
        let isExact: Bool
        /// The size that was asked for.
        let side: Int

        @concurrent
        fileprivate static func of(_ picture: Developed, _ set: Adjustments, isExact: Bool, _ side: Int) async -> Shown {
            Shown(picture: picture, histogram: Histogram(picture), set: set, isExact: isExact, side: side)
        }
    }

    public private(set) var state = State.closed
    public private(set) var photo: Int64?
    /// The files of the photo that can be edited, and the one that is open.
    public private(set) var files: [EditablePhoto] = []
    public private(set) var file: EditablePhoto?
    /// What the sliders say.
    public private(set) var values = Adjustments()
    /// The versions of the open file, the oldest first.
    public private(set) var versions: [PhotoEdit] = []
    /// The version that the Catalog shows for the photo, or nil for the original.
    public private(set) var chosen: Int64?
    /// The photo with the changes and without them, both with the same crop.
    public private(set) var after: Shown?
    public private(set) var before: Shown?
    /// What each preset does to this photo.
    public private(set) var looks: [Int: Shown] = [:]
    public var stage = Stage.after { didSet { rest() } }
    /// Where the line between before and after is, from 0 to 1.
    public var split = 0.5
    /// Leaves only the picture on the screen.
    public var isDark = false
    public private(set) var notice: Notice?
    /// How many pixels the long side of the picture has on the screen.
    public var side = 1600 { didSet { if side > oldValue { rest() } } }

    /// The long side of a picture on the page at most, and of one that is kept for the Catalog.
    static let largest = 2560
    static let finishedSide = 5120
    private static let lookSide = 204

    private let folium: Folium
    private let darkroom: Darkroom?
    /// Finishes versions while the page is closed.
    private let finisher: Darkroom?
    private let helper: Darkroom.Helper?
    private let encode: @Sendable (Developed) -> Data?

    private var draft: PhotoDraft?
    /// What is stored, or waits in line for that.
    private var kept = Adjustments()
    /// What could not be stored, by file. It comes back when the file is opened again.
    private var unsaved: [Int64: Adjustments] = [:]
    private var isMoving = false
    /// Counts what is opened, so that nothing arrives at another photo.
    private var generation = 0
    /// Counts what was done, so that a slow answer does not undo something newer.
    private var steps = 0
    private var line: Task<Void, Never>?
    private var inLine = 0
    private var sketching: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var finishing: Task<Void, Never>?
    /// What cannot be finished. It is tried again when Folium starts.
    private var given: Set<Int64> = []
    /// The state of the catalog in which nothing was left to finish, and whether files were away.
    private var finished: (revision: UInt64, isWaiting: Bool, at: ContinuousClock.Instant)?

    /// `encode` makes the picture that is kept for the Catalog, away from the main thread.
    public init(folium: Folium, helper: Darkroom.Helper?, encode: @escaping @Sendable (Developed) -> Data?) {
        (self.folium, self.helper, self.encode) = (folium, helper, encode)
        (darkroom, finisher) = (helper.map { Darkroom($0) }, helper.map { Darkroom($0) })
    }

    // MARK: Open and close

    /// Opens a photo with the file that was worked on last, or the one that is asked for.
    public func open(_ photo: Int64, file wanted: Int64? = nil) async {
        if photo == self.photo, state != .closed, wanted == nil || wanted == file?.asset { return }
        commit()
        let isInHaste = state == .opening
        let mine = begin(.opening)
        self.photo = photo
        stopFinishing()
        // Whoever holds an arrow key passes photos without opening each of them.
        if isInHaste { try? await Task.sleep(for: .milliseconds(120)) }
        guard mine == generation else { return }
        // The values of the photo before are described by the helper that still has it.
        await line?.value
        guard mine == generation else { return }
        await load(photo, wanted, mine)
    }

    /// Opens the same file once more, with the values that could not be stored.
    public func again() async {
        guard let photo else { return }
        self.photo = nil
        await open(photo, file: file?.asset)
    }

    public func close() {
        guard state != .closed else { return }
        commit()
        let mine = begin(.closed)
        (photo, isDark) = (nil, false)
        stand { [self] in
            guard mine == generation else { return }
            await darkroom?.close()
            finishVersions()
        }
    }

    private func begin(_ state: State) -> Int {
        generation += 1
        (self.state, isMoving) = (state, false)
        (after, before, looks) = (nil, nil, [:])
        return generation
    }

    private struct Found: Sendable {
        let files: [EditablePhoto]
        let file: EditablePhoto?
        let draft: PhotoDraft?
        let versions: [PhotoEdit]
        let chosen: Int64?
    }

    private func load(_ photo: Int64, _ wanted: Int64?, _ mine: Int) async {
        let found = await attempt { folium in
            let files = try folium.filesToEdit(capture: photo)
            let file = files.first { $0.asset == wanted } ?? files.first
            return Found(files: files, file: file, draft: try file.map { try folium.editDraft(asset: $0.asset) },
                         versions: try file.map { try folium.editVersions(asset: $0.asset) } ?? [],
                         chosen: try folium.preferredEdit(capture: photo)?.version)
        }
        guard mine == generation else { return }
        (files, file, draft) = (found?.files ?? [], found?.file, found?.draft)
        (versions, chosen) = (found?.versions ?? [], found?.chosen)
        guard let file else { return state = .video }
        guard let stored = Self.set(of: draft?.edit) else { return state = .newer }
        (kept, values) = (stored, unsaved[file.asset] ?? stored)
        guard let darkroom else { return state = .missing }
        let content = await attempt { try $0.readToEdit(capture: photo, asset: file.asset) }
        guard mine == generation else { return }
        switch content {
        case .read(let bytes):
            do { try await darkroom.open(bytes, isRaw: file.isRaw) } catch {
                if mine == generation { state = Self.state(after: error) }
                return
            }
            guard mine == generation else { return }
            state = .ready
            commit()
            sketch()
        case .away:
            state = file.at == .nowhere ? .nowhere : .away
            await waitForFile(photo, file.asset, mine)
        case .changed: state = .changed
        case .unreadable, nil: state = .unreadable
        }
    }

    /// Opens the photo by itself as soon as its drive is there.
    private func waitForFile(_ photo: Int64, _ asset: Int64, _ mine: Int) async {
        while mine == generation {
            try? await Task.sleep(for: .milliseconds(500))
            let files = await attempt { try $0.filesToEdit(capture: photo) }
            guard mine == generation else { return }
            if files?.contains(where: { $0.asset == asset && $0.at == .here }) == true { return await again() }
        }
    }

    private static func set(of edit: PhotoEdit?) -> Adjustments? {
        guard let edit else { return Adjustments() }
        return Adjustments(format: edit.state.format, text: edit.state.adjustments)
    }

    private static func state(after error: any Error) -> State {
        switch error as? DarkroomError {
        case .stopped, .interrupted: .stopped
        case .unknownInstructions: .newer
        default: .unreadable
        }
    }

    // MARK: Values

    public var canUndo: Bool { state == .ready && (values != kept || draft?.canUndo == true) }
    public var canRedo: Bool { state == .ready && values == kept && draft?.canRedo == true }
    /// Whether anything can be set.
    public var isReady: Bool { state == .ready }

    /// The preset that these values are.
    public var look: Int? { Preset.all.firstIndex { $0.set == values.uncropped } }

    /// The version that is on the page, if it is one.
    public var version: Int64? {
        guard values == kept, let open = draft?.edit?.version, versions.contains(where: { $0.id == open }) else { return nil }
        return open
    }

    /// A slider moves. Nothing is stored before it is let go.
    public func move(_ slider: Setting, to value: Int) {
        // What is moved when the helper stops is kept as well.
        guard state == .ready || state == .stopped && isMoving else { return }
        isMoving = true
        values[slider] = value
        seeChanges()
        sketch()
    }

    /// The slider was let go.
    public func letGo() {
        isMoving = false
        commit()
    }

    /// Changes values in one step.
    public func change(_ change: (inout Adjustments) -> Void) {
        guard state == .ready else { return }
        isMoving = false
        change(&values)
        guard values != kept else { return }
        seeChanges()
        commit()
        sketch()
    }

    public func apply(_ preset: Preset) {
        change { set in
            let ratio = set.ratio
            set = preset.set
            set.ratio = ratio
        }
    }

    /// Takes everything back in one step.
    public func reset() { change { $0 = Adjustments() } }

    /// Whoever changes something wants to see it.
    private func seeChanges() { if stage == .before { stage = .after } }

    public func undo() { go { try $0.undoEdit(asset: $1) } }

    public func redo() { go { try $0.redoEdit(asset: $1) } }

    /// Opens a version. *Undo* leads back to what was on the page.
    public func open(_ version: PhotoEdit) {
        guard Self.set(of: version) != nil else { return say("A newer Folium has made this version.") }
        go { try $0.openEdit(asset: $1, edit: version.id) }
    }

    private func go(_ step: @escaping @Sendable (Folium, Int64) throws -> PhotoDraft) {
        guard state == .ready, !isMoving, let asset = file?.asset else { return }
        commit()
        steps += 1
        let mine = steps
        stand { [self] in
            guard let new = await attempt({ try step($0, asset) }) else { return }
            draft = new
            // Something newer waits behind this one.
            guard mine == steps else { return }
            guard let set = Self.set(of: new.edit) else { return state = .newer }
            kept = set
            guard !isMoving else { return }
            values = set
            seeChanges()
            sketch()
        }
    }

    // MARK: What is stored

    /// Stores the values if they are new.
    private func commit() {
        guard let asset = file?.asset, values != kept else { return rest() }
        guard state == .ready else {
            if state == .stopped { unsaved[asset] = values }
            return
        }
        let set = values
        (kept, steps) = (set, steps + 1)
        stand { [self] in await store(set, asset) }
        rest()
    }

    private func store(_ set: Adjustments, _ asset: Int64) async {
        guard let darkroom else { return }
        do {
            let words = try await darkroom.describe(set, over: instructions(for: set))
            let new = NewPhotoEdit(format: Adjustments.format, adjustments: set.text, instructions: words.instructions,
                                   release: words.release, isPlain: set.isPlain)
            let folium = folium
            draft = try await Task.detached { try folium.storeEdit(asset: asset, state: new) }.value
            if unsaved[asset] == set { unsaved[asset] = nil }
        } catch {
            unsaved[asset] = set
            fail(error)
        }
    }

    /// What was stored may hold more than Folium's own values, and stays with them. A photo without
    /// changes starts anew.
    private func instructions(for set: Adjustments) -> String? {
        set.uncropped.isPlain ? nil : draft?.edit?.state.instructions
    }

    /// Everything that is stored waits for what was done before it.
    private func stand(_ work: @escaping @MainActor () async -> Void) {
        let before = line
        inLine += 1
        line = Task {
            await before?.value
            await work()
            inLine -= 1
        }
    }

    // MARK: Versions

    /// Keeps the state on the page under a name.
    public func save() {
        guard state == .ready, let asset = file?.asset else { return }
        letGo()
        stand { [self] in
            guard unsaved[asset] == nil else { return }
            guard let edit = draft?.edit, !edit.state.isPlain else { return say("Original preserved. Change something first.") }
            guard edit.name == nil else { return say("This version is already saved.") }
            let name = nextName
            guard await attempt({ try $0.saveEditVersion(asset: asset, name: name) }) != nil else { return }
            await readVersions(asset)
            say("\(name) is saved.")
        }
    }

    private var nextName: String {
        var number = versions.count + 1
        while versions.contains(where: { $0.name == "Version \(number)" }) { number += 1 }
        return "Version \(number)"
    }

    public func changeName(of version: PhotoEdit, to name: String) {
        stand { [self] in
            guard await attempt({ try $0.nameEditVersion(edit: version.id, name: name) }) != nil else { return }
            await readVersions(version.asset)
        }
    }

    /// Takes a version off the list. What the Catalog shows has to stay on it.
    public func putAway(_ version: PhotoEdit) {
        stand { [self] in
            guard version.id != chosen else { return say("The Catalog shows this version. Choose another one first.") }
            guard await attempt({ try $0.putEditVersionAway(edit: version.id) }) != nil else { return }
            await readVersions(version.asset)
            say("\(version.name ?? "The version") is put away. Nothing of it is lost.")
        }
    }

    private func readVersions(_ asset: Int64) async {
        guard asset == file?.asset else { return }
        guard let new = await attempt({ (try $0.editVersions(asset: asset), try $0.editDraft(asset: asset)) }) else { return }
        (versions, draft) = new
    }

    /// Chooses what the Catalog shows for a photo: a version, or the original.
    public func choose(_ version: PhotoEdit?, for photo: Int64) {
        stand { [self] in
            let isAwaited = await attempt { folium in
                let current = try folium.preferredEdit(capture: photo)
                guard let asset = try version?.asset ?? current?.asset ?? folium.filesToEdit(capture: photo).first?.asset
                else { return false }
                try folium.preferEdit(asset: asset, edit: version?.id)
                return try folium.awaitedEdit(capture: photo) != nil
            }
            guard let isAwaited else { return }
            if photo == self.photo { chosen = version?.id }
            say(version == nil ? "Original selected." : state != .closed && isAwaited
                ? "Version selected. Its picture for the Catalog is finished when Edit closes." : "Version selected.")
            finishVersions()
        }
    }

    /// The versions of a photo, for the inspector.
    public struct Listed: Equatable, Sendable {
        public var files: [EditablePhoto] = []
        public var versions: [PhotoEdit] = []
        public var chosen: Int64?

        public init() {}

        /// "Version 1", or "Version 1 · DSCF0001.RAF" where a photo has several files.
        public func title(_ version: PhotoEdit) -> String {
            let name = version.name ?? "Version"
            guard files.count > 1, let file = files.first(where: { $0.asset == version.asset }) else { return name }
            return "\(name) · \(file.name)"
        }
    }

    public func list(_ photo: Int64) async -> Listed {
        await attempt { folium in
            var listed = Listed()
            listed.files = try folium.filesToEdit(capture: photo)
            listed.versions = try listed.files.flatMap { try folium.editVersions(asset: $0.asset) }.sorted { $0.id < $1.id }
            listed.chosen = try folium.preferredEdit(capture: photo)?.version
            return listed
        } ?? Listed()
    }

    // MARK: Pictures

    /// Shows the values as fast as the helper can, one picture at a time and always the latest.
    private func sketch() {
        guard state == .ready, sketching == nil, let darkroom, after?.set != values else { return }
        let mine = generation
        sketching = Task {
            while mine == generation, state == .ready, after?.set != values {
                let (set, side) = (values, wantedSide)
                do {
                    // Nothing comes back when a preset was asked for at the same moment.
                    guard let made = try await darkroom.show(set, over: instructions(for: set), longSide: side) else { continue }
                    let shown = await Shown.of(made, set, isExact: false, side)
                    if mine == generation { after = shown }
                } catch {
                    if mine == generation { fail(error) }
                    break
                }
            }
            sketching = nil
            sketch()
            rest()
        }
    }

    private enum Need { case after, before, look(Int) }

    /// What the page still lacks while nothing moves, the most important first.
    private var need: Need? {
        guard let after, after.set == values else { return nil }
        if !after.isExact || after.side < wantedSide { return .after }
        let isBeforeDone = before.map { $0.set == plain && $0.isExact && $0.side >= wantedSide } == true
        if stage != .after && !isBeforeDone { return .before }
        if let look = Preset.all.indices.first(where: { looks[$0] == nil }) { return .look(look) }
        return isBeforeDone ? nil : .before
    }

    private var wantedSide: Int { min(side, Self.largest) }

    /// The photo without changes, in the same crop, so that both lie exactly over each other.
    private var plain: Adjustments {
        var set = Adjustments()
        set.ratio = values.ratio
        return set
    }

    private func rest() {
        guard state == .ready, !isMoving, sketching == nil, resting == nil, need != nil, let darkroom else { return }
        let mine = generation
        resting = Task {
            while mine == generation, state == .ready, !isMoving, sketching == nil, let need {
                do { try await make(need, darkroom, mine) } catch {
                    if mine == generation { fail(error) }
                    break
                }
            }
            resting = nil
            // Another photo may have been opened meanwhile.
            if mine != generation { rest() }
        }
    }

    private func make(_ need: Need, _ darkroom: Darkroom, _ mine: Int) async throws {
        let side = wantedSide
        switch need {
        case .after:
            let set = values
            guard let made = try await darkroom.settle(set, over: instructions(for: set), longSide: side) else { return }
            let shown = await Shown.of(made, set, isExact: true, side)
            if mine == generation, set == values { after = shown }
        case .before:
            let set = plain
            if let after, after.set == set, after.isExact { return before = after }
            let isFirst = before?.set != set
            guard let made = isFirst ? try await darkroom.show(set, longSide: side)
                : try await darkroom.settle(set, longSide: side) else { return }
            let shown = await Shown.of(made, set, isExact: !isFirst, side)
            if mine == generation { before = shown }
        case .look(let index):
            let set = Preset.all[index].set
            guard let made = try await darkroom.show(set, longSide: Self.lookSide) else { return }
            let shown = await Shown.of(made, set, isExact: false, Self.lookSide)
            if mine == generation { looks[index] = shown }
        }
    }

    // MARK: Pictures for the Catalog

    /// Makes the pictures of versions that have none, as long as the page is closed. It is asked for
    /// again and again, and does nothing while nothing is new.
    public func finishVersions() {
        guard state == .closed, finishing == nil, let finisher else { return }
        let revision = folium.libraryRevision()
        if let finished, finished.revision == revision,
           !finished.isWaiting || ContinuousClock.now - finished.at < .seconds(2) { return }
        finishing = Task {
            var away: Set<Int64> = []
            while state == .closed, !Task.isCancelled {
                let passed = given.union(away)
                let next = await attempt { try $0.unfinishedEdits().first { !passed.contains($0.id) } }
                guard let next, let next else {
                    finished = (folium.libraryRevision(), !away.isEmpty, .now)
                    break
                }
                do {
                    if try await !finish(next, finisher) { away.insert(next.id) }
                } catch {
                    // It was stopped because the page has opened.
                    if state == .closed, !Task.isCancelled { given.insert(next.id) }
                }
            }
            await finisher.close()
            finishing = nil
        }
    }

    /// Returns false if the file is away.
    private func finish(_ edit: PhotoEdit, _ finisher: Darkroom) async throws -> Bool {
        let (folium, encode) = (folium, encode)
        let read = Task.detached {
            (try folium.readToEdit(capture: edit.capture, asset: edit.asset),
             try folium.filesToEdit(capture: edit.capture).first { $0.asset == edit.asset }?.isRaw)
        }
        let (content, isRaw) = try await read.value
        if content == .away { return false }
        guard case .read(let bytes) = content, let isRaw, let set = Self.set(of: edit) else {
            throw DarkroomError.unreadable("The file cannot be read.")
        }
        try await finisher.open(bytes, isRaw: isRaw)
        let made = try await finisher.finish(set, over: edit.state.instructions, longSide: Self.finishedSide)
        let keep = Task.detached {
            guard let jpeg = encode(made) else { throw DarkroomError.notDeveloped("The picture cannot be written.") }
            try folium.keepFinished(picture: FinishedPicture(edit: edit.id, release: made.release, width: UInt32(made.width),
                                                             height: UInt32(made.height), jpeg: jpeg))
        }
        try await keep.value
        return true
    }

    private func stopFinishing() {
        guard let finishing, let finisher else { return }
        finishing.cancel()
        Task { await finisher.close() }
    }

    /// The version that was chosen for a photo.
    public struct Choice: Equatable, Sendable {
        public let name: String
        /// Why the Catalog still shows the original, if it does.
        public let remark: String?
    }

    /// Nil if the Catalog shows the original because nothing else was chosen.
    public func choice(for photo: Int64) async -> Choice? {
        let found = await attempt { folium in
            try folium.preferredEdit(capture: photo).map { ($0, try folium.awaitedEdit(capture: photo) != nil) }
        }
        guard case let (edit, isAwaited)?? = found else { return nil }
        let name = edit.name ?? "The version that you chose"
        guard isAwaited else { return Choice(name: name, remark: nil) }
        return Choice(name: name, remark: "This is the original. \(name) "
            + (given.contains(edit.id) ? "could not be finished." : "is not finished yet."))
    }

    // MARK: What goes wrong

    private func say(_ text: String, isTrouble: Bool = false) { notice = Notice(text, isTrouble: isTrouble) }

    private func fail(_ error: any Error) {
        guard error is DarkroomError else { return say(error.sentence, isTrouble: true) }
        guard state == .ready else {
            return say("The last change could not be stored. It comes back when you open that photo again.", isTrouble: true)
        }
        if let asset = file?.asset, values != Self.set(of: draft?.edit) { unsaved[asset] = values }
        state = Self.state(after: error)
    }

    private func attempt<T: Sendable>(_ question: @escaping @Sendable (Folium) throws -> T) async -> T? {
        let folium = folium
        do { return try await Task.detached { try question(folium) }.value } catch {
            say(error.sentence, isTrouble: true)
            return nil
        }
    }

    // MARK: For checks

    /// Whether anything is still on its way to the page, or into the catalog.
    public var isBusy: Bool { state == .opening || inLine > 0 || sketching != nil || resting != nil }
    public var isFinishing: Bool { finishing != nil }
    public var hasUnfinished: Bool { ((try? folium.unfinishedEdits()) ?? []).contains { !given.contains($0.id) } }

    public enum HelperFault: String, Sendable { case stop, broken, repaired }

    /// The helper stops, stops each time it starts, or works again.
    public func simulate(_ fault: HelperFault) async {
        guard let helper, let darkroom else { return }
        switch fault {
        case .stop: await darkroom.stopHelper()
        case .broken:
            await darkroom.use(.init(program: URL(filePath: "/usr/bin/false"), sandbox: helper.sandbox))
            await darkroom.stopHelper()
        case .repaired: await darkroom.use(helper)
        }
    }
}
