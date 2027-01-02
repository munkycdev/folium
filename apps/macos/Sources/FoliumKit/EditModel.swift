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
        /// The catalog has not answered.
        case failed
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
        /// Whether it shows all of the photo, for the frame of the crop.
        public let isWhole: Bool
        /// The mask whose veil came with it, and how much there was of a stroke under the hand.
        public private(set) var veiled: Int64?
        /// The veil in red, with four bytes for each pixel. Its colour is multiplied with how much it covers.
        public private(set) var veil = Data()
        private(set) var painted = 0

        private static func red(_ veil: Data) -> Data {
            guard !veil.isEmpty else { return Data() }
            let shades = (0...255).map { (covered: UInt32) -> UInt32 in
                let all = covered * 140 / 255
                let part = { (colour: UInt32) in colour * all / 255 }
                return UInt32(littleEndian: part(226) | part(54) << 8 | part(44) << 16 | all << 24)
            }
            var made = Data(count: veil.count * 4)
            made.withUnsafeMutableBytes { to in
                veil.withUnsafeBytes { from in
                    let to = to.bindMemory(to: UInt32.self)
                    for (index, covered) in from.enumerated() { to[index] = shades[Int(covered)] }
                }
            }
            return made
        }

        @concurrent
        static func of(_ picture: Developed, _ set: Adjustments, isExact: Bool, _ side: Int, isWhole: Bool = false, veiled: Int64? = nil, painted: Int = 0) async -> Shown {
            Shown(picture: picture, histogram: Histogram(picture, isWhole: isWhole), set: set, isExact: isExact, side: side, isWhole: isWhole,
                  veiled: veiled, veil: red(picture.veil), painted: painted)
        }
    }

    public private(set) var state = State.closed
    public private(set) var photo: Int64?
    /// The files of the photo that can be edited, and the one that is open.
    public private(set) var files: [EditablePhoto] = []
    public private(set) var file: EditablePhoto?
    /// Whether a small original is open, because the file is away (ADR 038), and whether the file is back.
    public private(set) var isSmall = false
    public private(set) var originalIsHere = false
    /// The files of this photo that have one.
    private(set) var smalls: Set<Int64> = []
    /// What the sliders say.
    public internal(set) var values = Adjustments()
    /// The versions of the open file, the oldest first.
    public private(set) var versions: [PhotoEdit] = []
    /// The version that the Catalog shows for the photo, or nil for the original.
    public private(set) var chosen: Int64?
    /// The photo with the changes and without them, both with the same crop.
    public private(set) var after: Shown?
    public private(set) var before: Shown?
    /// What each preset does to this photo.
    public private(set) var looks: [Preset.ID: Shown] = [:]
    /// The preset that came onto the list last, which the page brings into sight.
    public internal(set) var newestPreset: NewestPreset?
    /// Those that could not be made.
    private var failedLooks: Set<Preset.ID> = []
    private var failedLooksOf: Int64?
    /// The presets of one's own, also those that were put away.
    public internal(set) var ownPresets: [OwnPreset] = []
    public var stage = Stage.after {
        didSet {
            if stage != .after {
                endCropping()
                zoom.end()
            }
            sketch()
            rest()
        }
    }
    /// Where the line between before and after is, from 0 to 1.
    public var split = 0.5
    /// Leaves only the picture on the screen.
    public var isDark = false {
        didSet {
            guard isDark else { return }
            letGoOfMask()
            endCropping()
            zoom.end()
        }
    }
    /// Whether a part of the photo is shown at its actual size, and which one.
    public let zoom = Zoom()
    /// That part, and which one it is.
    public internal(set) var closeUp: CloseUp?
    /// The mask that is open, and the brush.
    public var masking = Masking()
    /// The place for the picture, in pixels of the screen.
    public var frame = CGSize(width: 1600, height: 1200) { didSet { if frame != oldValue { rest() } } }
    /// Whether the frame of the crop lies over the photo.
    public internal(set) var isCropping = false
    /// Where the catalog is among the steps of *Undo*. Only what is done in line changes this and what
    /// Escape leads to, because nobody knows before whether there is a step to take.
    private var place = 0
    /// Where Escape leads to, by the step from which on that holds: to where the crop began, and to what
    /// was opened or taken back since.
    private var croppingStarts: [Int: Adjustments] = [:]
    /// An arrow key has moved the frame. What follows at once belongs to the same step.
    var nudging: Task<Void, Never>?
    /// The size of the photo before its quarter turns, as soon as there is a picture of it.
    private(set) var size: CGSize?
    public private(set) var notice: Notice?
    /// How many pixels the long side of the picture has on the screen.
    public var side = 1600 { didSet { if side > oldValue { rest() } } }

    /// The long side of a picture on the page at most. One that is kept has all its pixels.
    static let largest = 2560
    private static let lookSide = 204

    let folium: Folium
    let darkroom: Darkroom?
    /// Finishes versions while the page is closed.
    private let finisher: Darkroom?
    let helper: Darkroom.Helper?
    let encode: @Sendable (Developed) -> Data?

    private var draft: PhotoDraft?
    /// What is stored, or waits in line for that.
    private var kept = Adjustments()
    /// What could not be stored, by file. It comes back when the file is opened again.
    private var unsaved: [Int64: Adjustments] = [:]
    /// What the hand holds: a slider, the frame of the crop, a point of a curve, or a mask.
    enum Hand: Equatable { case slider(Setting), crop, curve(Adjustments.Curves.Channel), mask(Int64) }
    var hand: Hand?
    private var held: Setting? { if case .slider(let slider) = hand { slider } else { nil } }
    /// The crop from before the photo began to lean. It comes back as far as the photo goes back.
    private var leansFrom: Adjustments.Crop?
    public var isMoving: Bool { hand != nil }
    /// Counts what is opened, so that nothing arrives at another photo. A drag remembers it.
    public private(set) var generation = 0
    /// Counts what was done, so that a slow answer does not undo something newer.
    private var steps = 0
    private var line: Task<Void, Never>?
    private var inLine = 0
    private var sketching: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var finishing: Task<Void, Never>?
    /// How many others develop files at this moment. Versions wait for them.
    var lent = 0
    /// The last picture that was asked for a RAW file with only a small one.
    var sharpening: Task<Void, Never>?
    /// The small original that is made in the background, and that of the page, which waits until it rests.
    var filling: Task<Bool?, Never>?
    var shrinking: Task<Void, Never>?
    /// The files that have a small original, or can have none.
    var shrunk: Set<Int64> = []
    var damaged: Set<Int64> = []
    /// For tests: what happens between the choice of a photo and its reading.
    var whenChosen: (() -> Void)?
    /// By this number the helper knows the photo of the page, if it has the original.
    private(set) var opened: Int?
    /// How long the page rests before that.
    var pause = Duration.milliseconds(1500)
    /// The files that Folium cannot develop, and those of which it has no larger picture to give.
    var hopeless: Set<Int64> = []
    var complete: Set<Int64> = []
    /// What cannot be finished. It is tried again when Folium starts.
    private var given: Set<Int64> = []
    /// The version that somebody waits for. It is finished before the others.
    private var urgent: Int64?
    /// Whether there was too little room for a finished picture, and that was said.
    private var lacksRoom = false
    /// What leaves the smallest disk usable.
    static let reserve: UInt64 = 1_000_000_000
    let room: @Sendable () -> UInt64
    private let changes: ChangeLog?
    /// The state of the catalog in which nothing was left to finish, and whether files were away.
    private var finished: (revision: UInt64, isWaiting: Bool, at: ContinuousClock.Instant)?

    /// `encode` makes the picture that is kept for the Catalog, away from the main thread. `room` says
    /// how many bytes the disk of the catalog has left.
    public init(folium: Folium, helper: Darkroom.Helper?, changes: ChangeLog? = nil,
                room: @escaping @Sendable () -> UInt64 = LibraryModel.freeSpace,
                encode: @escaping @Sendable (Developed) -> Data?) {
        (self.folium, self.helper, self.encode, self.changes, self.room) = (folium, helper, encode, changes, room)
        (darkroom, finisher) = (helper.map { Darkroom($0) }, helper.map { Darkroom($0) })
    }

    // MARK: Open and close

    /// Opens a photo with the file that was worked on last, or the one that is asked for.
    public func open(_ photo: Int64, file wanted: Int64? = nil) async {
        if photo == self.photo, state != .closed, wanted == nil || wanted == file?.asset { return }
        if holdsSinceStep { await line?.value }
        commit()
        let isInHaste = state == .opening
        let mine = begin(.opening)
        self.photo = photo
        // Opened again, the same photo does not try those once more that may have stopped the helper.
        if photo != failedLooksOf { (failedLooks, failedLooksOf) = ([], photo) }
        stopFinishing()
        filling?.cancel()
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

    /// Leaves out what may have stopped the helper: the last change, or one step if everything is stored.
    public func goBack() async {
        guard state == .stopped, let asset = file?.asset else { return }
        // A slider that is still held is left out as well.
        (hand, values) = (nil, kept)
        if unsaved.removeValue(forKey: asset) == nil { _ = await attempt { try $0.undoEdit(asset: asset) } }
        await again()
    }

    public var canGoBack: Bool { state == .stopped && (unstored != nil || draft?.canUndo == true) }

    /// Whether something would be lost if Folium quit now.
    public var hasToStore: Bool { inLine > 0 || state == .ready && (values != kept || unstored != nil) }

    /// What could not be stored of the photo on the page.
    private var unstored: Adjustments? { file.flatMap { unsaved[$0.asset] } }

    /// Stores what is on the page, also from under a slider that is still held. Nobody waits longer
    /// than this for a helper that does not answer.
    public func storeBeforeQuit(within limit: Duration = .seconds(10)) async {
        commit()
        // What could not be stored before gets another try.
        if state == .ready, let asset = file?.asset {
            stand { [self] in if let set = unsaved[asset] { await store(set, asset) } }
        }
        let end = ContinuousClock.now + limit
        while inLine > 0, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    public func close() {
        guard state != .closed else { return }
        let page = generation
        if holdsSinceStep { return stand { [self] in if page == generation { close() } } }
        commit()
        let mine = begin(.closed)
        (photo, isDark) = (nil, false)
        stand { [self] in
            guard mine == generation else { return }
            await darkroom?.close()
            finishVersions()
        }
    }

    /// What the hand does by now belongs to what an *Undo* leads to, and the catalog has not answered yet.
    private var holdsSinceStep: Bool { masking.waitsForStep > 0 && hand != nil }

    private func begin(_ state: State) -> Int {
        generation += 1
        (self.state, hand) = (state, nil)
        (after, before, looks, size) = (nil, nil, [:], nil)
        (isSmall, originalIsHere, smalls, opened) = (false, false, [], nil)
        shrinking?.cancel()
        shrinking = nil
        isCropping = false
        zoom.end()
        closeUp = nil
        masking.close()
        nudging?.cancel()
        nudging = nil
        return generation
    }

    private struct Found: Sendable {
        let files: [EditablePhoto]
        let file: EditablePhoto?
        let draft: PhotoDraft?
        let versions: [PhotoEdit]
        let chosen: Int64?
        let strokes: [PaintedStroke]
        let presets: [OwnPreset]
    }

    private func load(_ photo: Int64, _ wanted: Int64?, _ mine: Int) async {
        let found = await attempt { folium in
            let files = try folium.filesToEdit(capture: photo)
            let file = files.first { $0.asset == wanted } ?? files.first
            return Found(files: files, file: file, draft: try file.map { try folium.editDraft(asset: $0.asset) },
                         versions: try file.map { try folium.editVersions(asset: $0.asset) } ?? [],
                         chosen: try folium.preferredEdit(capture: photo)?.version,
                         strokes: try file.map { try folium.paintedStrokes(asset: $0.asset) } ?? [],
                         presets: try folium.ownPresets())
        }
        guard mine == generation else { return }
        (files, file, draft) = (found?.files ?? [], found?.file, found?.draft)
        (versions, chosen) = (found?.versions ?? [], found?.chosen)
        guard let found else { return state = .failed }
        ownPresets = found.presets
        // Those of states that could not be stored are still needed.
        masking.strokes = masking.strokes.filter { !masking.stored.contains($0.key) }
        for stroke in found.strokes { masking.strokes[stroke.id] = stroke }
        masking.stored = Set(found.strokes.map(\.id))
        guard let file else { return state = .video }
        guard let stored = Self.set(of: draft?.edit) else { return state = .newer }
        (kept, values) = (stored, unsaved[file.asset] ?? stored)
        guard let darkroom else { return state = .missing }
        await darkroom.know(Array(masking.strokes.values))
        let content = await attempt { try $0.readToEdit(capture: photo, asset: file.asset) }
        guard mine == generation else { return }
        switch content {
        case .read(let bytes):
            do {
                let number = try await darkroom.open(bytes, isRaw: file.isRaw)
                if mine == generation { opened = number }
            } catch {
                if mine == generation { state = Self.state(after: error) }
                return
            }
            guard mine == generation else { return }
            state = .ready
            commit()
            sketch()
        case .away:
            if file.at != .nowhere, await openSmall(file, of: photo, darkroom, mine) { return }
            let others = await attempt { try $0.smallOriginals(capture: photo, release: Darkroom.release) }
            guard mine == generation else { return }
            smalls = Set(others ?? []).subtracting([file.asset])
            state = file.at == .nowhere ? .nowhere : .away
            // Whoever opened the photo does not wait with it.
            Task { await waitForFile(photo, file.asset, mine) }
        case .changed: state = .changed
        case .unreadable, nil: state = .unreadable
        }
    }

    /// Opens the small original of a file that is away. Returns false if there is none that can be opened.
    private func openSmall(_ file: EditablePhoto, of photo: Int64, _ darkroom: Darkroom, _ mine: Int) async -> Bool {
        let small = await attempt { try $0.smallOriginal(asset: file.asset, release: Darkroom.release) }
        guard mine == generation, let small, let small else { return false }
        do { try await darkroom.restore(small) } catch {
            // One that is damaged is made anew when the file is there.
            if case .stopped? = error as? DarkroomError {} else { damaged.insert(file.asset) }
            return false
        }
        guard mine == generation else { return false }
        (isSmall, state) = (true, .ready)
        commit()
        sketch()
        // It says when the file is back. What is on the page does not change under the hand.
        Task {
            while mine == generation {
                let files = await attempt { try $0.filesToEdit(capture: photo) }
                guard mine == generation else { return }
                originalIsHere = files?.contains { $0.asset == file.asset && $0.at == .here } == true
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        return true
    }

    /// Changes from the small original to the file, which is back.
    public func changeToOriginal() async { if isSmall { await again() } }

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

    public var canUndo: Bool { state == .ready && (values != kept || unstored != nil || draft?.canUndo == true) }
    public var canRedo: Bool { state == .ready && values == kept && draft?.canRedo == true }
    /// Whether anything can be set.
    public var isReady: Bool { state == .ready }

    /// The preset that these values are.
    public var look: Int? { Preset.all.firstIndex { values.isLook(of: $0) } }

    /// The version that is on the page, if it is one.
    public var version: Int64? {
        guard values == kept, let open = draft?.edit?.version, versions.contains(where: { $0.id == open }) else { return nil }
        return open
    }

    /// A slider moves. Nothing is stored before it is let go. A drag says on which `page` it began,
    /// and does nothing to a photo that was opened meanwhile.
    public func move(_ slider: Setting, to value: Int, on page: Int? = nil) {
        // What is moved when the helper stops is kept as well.
        guard page == nil || page == generation, state == .ready || state == .stopped && isMoving else { return }
        endNudge()
        if slider == .angle, held != .angle { leansFrom = values.crop }
        hand = .slider(slider)
        values[slider] = value
        if slider == .angle { values.crop = fitted(leansFrom, values) }
        seeChanges()
        sketch()
    }

    /// The slider was let go.
    public func letGo(on page: Int? = nil) {
        guard page == nil || page == generation else { return }
        nudging?.cancel()
        (hand, nudging) = (nil, nil)
        commit()
    }

    /// Changes values in one step.
    public func change(_ change: (inout Adjustments) -> Void) {
        guard state == .ready else { return }
        endNudge()
        hand = nil
        let angle = values.angle
        change(&values)
        if values.angle != angle { values.crop = fitted(values.crop, values) }
        guard values != kept else { return }
        seeChanges()
        commit()
        sketch()
    }

    public func apply(_ preset: Preset) {
        change { $0 = $0.applying(preset) }
    }

    /// Takes everything back in one step.
    public func reset() {
        change { $0 = Adjustments() }
        // Escape does not bring back what was taken back on purpose.
        if isCropping { inTurn { [self] in croppingStarts[place] = stored } }
    }

    /// Whoever changes something wants to see it.
    func seeChanges() { if stage == .before { stage = .after } }

    public func undo() { go(isUndo: true) { try $0.undoEdit(asset: $1) } }

    public func redo() { go(isRedo: true) { try $0.redoEdit(asset: $1) } }

    /// Opens a version. *Undo* leads back to what was on the page.
    public func open(_ version: PhotoEdit) {
        guard Self.set(of: version) != nil else { return say("A newer Folium has made this version.") }
        go(unless: version.id) { try $0.openEdit(asset: $1, edit: version.id) }
    }

    /// Goes to another state, unless this version is open already: a double click is one step.
    private func go(unless version: Int64? = nil, isUndo: Bool = false, isRedo: Bool = false, _ step: @escaping @Sendable (Folium, Int64) throws -> PhotoDraft) {
        endNudge()
        guard state == .ready, !isMoving, let asset = file?.asset else { return }
        commit()
        steps += 1
        let mine = steps
        (masking.fresh, masking.waitsForStep) = ([], masking.waitsForStep + 1)
        stand { [self] in
            defer { stepIsDone() }
            let isOpen = version != nil && version == draft?.edit?.version && unsaved[asset] == nil
            // What could not be stored is no step of the catalog. Undo leads to what is stored.
            let isStep = !isOpen && !(isUndo && unsaved[asset] != nil)
            let old = draft?.edit?.id
            guard let new = !isStep ? draft : await attempt({ try step($0, asset) }) else { return }
            // What could not be stored is left behind like every other step.
            if unsaved[asset] != nil { place -= 1 }
            // There may have been nothing left to take back or to do again.
            if new.edit?.id != old { place += isUndo ? -1 : 1 }
            (draft, unsaved[asset]) = (new, nil)
            if version != nil || croppingStarts.keys.allSatisfy({ $0 > place }) { croppingStarts[place] = stored }
            // Something newer waits behind this one.
            guard mine == steps else { return }
            guard let set = Self.set(of: new.edit) else { return state = .newer }
            kept = set
            // What the hand holds by now is newer. Everything else goes back.
            let newer = values
            values = set
            if let held { values[held] = newer[held] }
            if case .mask(let id) = hand { keepHeld(id, of: newer) }
            if case .curve(let channel) = hand { values.curves[channel] = newer.curves[channel] }
            if held == .angle { (leansFrom, values.crop) = (set.crop, fitted(set.crop, values)) }
            // A frame that was drawn on a photo that stood another way is not worth anything now.
            if hand == .crop, newer.turns == set.turns {
                (values.crop, values.ratio) = (fitted(newer.crop, values), newer.ratio)
            } else if hand == .crop { hand = nil }
            seeChanges()
            sketch()
        }
    }

    // MARK: What is stored

    /// Stores the values if they are new.
    private func commit() {
        endStroke()
        // Without the hand a stroke has another number and a veil may come back. Neither has a picture yet.
        defer { sketch() }
        guard let asset = file?.asset, values != kept else { return rest() }
        guard state == .ready else {
            if state == .stopped { unsaved[asset] = values }
            return
        }
        let set = values
        (kept, steps) = (set, steps + 1)
        stand { [self] in await storeStep(set, asset) }
        rest()
    }

    /// Stores what is a step of its own, if it is new.
    private func storeStep(_ set: Adjustments, _ asset: Int64) async {
        let (old, wasStored) = (draft?.edit?.id, unsaved[asset] == nil)
        await store(set, asset)
        guard wasStored, unsaved[asset] != nil || draft?.edit?.id != old else { return }
        place += 1
        // What could be done again until now is gone.
        croppingStarts = croppingStarts.filter { $0.key < place }
    }

    private func store(_ set: Adjustments, _ asset: Int64) async {
        guard let darkroom else { return }
        do {
            let words = try await darkroom.describe(set, over: stored(for: set))
            let new = NewPhotoEdit(format: set.format, adjustments: set.text, instructions: words.instructions,
                                   release: words.release, isPlain: set.isPlain)
            let strokes = strokes(of: set).filter { !masking.stored.contains($0.id) }
            let folium = folium
            draft = try await Task.detached { try folium.storeEdit(asset: asset, state: new, strokes: strokes) }.value
            masking.stored.formUnion(strokes.map(\.id))
            // What could not be stored before is older than this.
            unsaved[asset] = nil
        } catch {
            unsaved[asset] = set
            fail(error)
        }
    }

    /// What was stored may hold more than Folium's own values, and stays with them. A photo without
    /// changes starts anew.
    func stored(for set: Adjustments) -> Darkroom.Before? {
        set.unframed.isPlain ? nil : draft?.edit.flatMap(Self.before)
    }

    private static func before(_ edit: PhotoEdit) -> Darkroom.Before? {
        set(of: edit).map { Darkroom.Before(instructions: edit.state.instructions, adjustments: $0) }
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

    /// The same for what takes no time. It is done at once if nothing is in line.
    private func inTurn(_ work: @escaping @MainActor () -> Void) {
        if inLine == 0 { work() } else { stand { work() } }
    }

    /// What is stored by now. The page can be ahead of it. Nil if a newer Folium has made it.
    private var stored: Adjustments? { unstored ?? Self.set(of: draft?.edit) }

    /// From here on Escape leads to what is there now.
    func markCroppingStart() {
        inTurn { [self] in croppingStarts = stored.map { [place: $0] } ?? [:] }
    }

    /// Ends the crop and brings back, as one step, what Escape leads to. That step keeps its place in the line, so a
    /// version that is saved right after the key has it.
    func bringFrameBack() {
        let (mine, asset, page, before) = (generation, file?.asset, steps, values)
        func old() -> Adjustments? { croppingStarts.filter { $0.key <= place }.max { $0.key < $1.key }?.value }
        guard inLine > 0 else {
            let old = old()
            endCropping()
            if let old { change { $0 = $0.framed(as: old) } }
            return
        }
        stand { [self] in
            guard let asset, let old = old() else { return mine == generation ? endCropping() : () }
            // Another photo may have been opened right after the key. It waits for this one.
            guard mine == generation else {
                if let now = stored, now.framed(as: old) != now { await store(now.framed(as: old), asset) }
                return
            }
            endCropping()
            // Somebody who has turned the photo since then wants it that way.
            if steps == page || values.framed(as: before) == values, hand == nil { values = values.framed(as: old) }
            if let now = stored, now.framed(as: old) != now {
                let set = now.framed(as: old)
                if values == set { (kept, steps) = (set, steps + 1) }
                await storeStep(set, asset)
            }
            guard mine == generation, hand == nil else { return }
            if values != kept { commit() } else { sketch() }
        }
    }

    // MARK: Versions

    /// Keeps the state on the page under a name.
    public func save() {
        guard state == .ready, let asset = file?.asset else { return }
        letGo()
        stand { [self] in
            if let set = unsaved[asset] { await store(set, asset) }
            // It has said why.
            guard unsaved[asset] == nil else { return }
            guard let edit = draft?.edit, !edit.state.isPlain else { return say("Original preserved. Change something first.") }
            guard edit.name == nil else { return say("This version is already saved.") }
            await keepVersion(asset)
        }
    }

    private func keepVersion(_ asset: Int64) async {
        let name = nextName
        guard await attempt({ try $0.saveEditVersion(asset: asset, name: name) }) != nil else { return }
        await readVersions(asset)
        say("\(name) is saved.")
    }

    /// The version on the page. What has no name yet gets one, because only a version is exported.
    public func versionToExport() async -> PhotoEdit? {
        guard state == .ready, let asset = file?.asset else {
            if state == .away || state == .nowhere {
                say("Edit needs the original, and it is not here. A finished version can be exported from the Catalog, under Versions.")
            }
            return nil
        }
        letGo()
        var found: PhotoEdit?
        stand { [self] in
            if let set = unsaved[asset] { await store(set, asset) }
            guard unsaved[asset] == nil else { return }
            guard let edit = draft?.edit, !edit.state.isPlain else { return say("This is the original, which is a file already. Change something first.") }
            if edit.name == nil { await keepVersion(asset) }
            guard let open = draft?.edit?.version else { return }
            found = versions.first { $0.id == open }
        }
        await line?.value
        return found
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
            let name = version.name ?? "Version"
            say("\(name) is put away. Nothing of it is lost.", Change(title: "Undo Put Away", photo: photo) {
                try $0.nameEditVersion(edit: version.id, name: name)
            })
        }
    }

    private func readVersions(_ asset: Int64) async {
        guard asset == file?.asset else { return }
        guard let new = await attempt({ (try $0.editVersions(asset: asset), try $0.editDraft(asset: asset)) }),
              asset == file?.asset else { return }
        (versions, draft) = new
    }

    /// Changes the presets of one's own, and says so.
    func changePresets<Done: Sendable>(_ work: @escaping @Sendable (Folium) throws -> Done, then tell: @escaping (Done) -> Void = { _ in }) {
        stand { [self] in
            guard let done = await attempt(work) else { return }
            await readPresets()
            tell(done)
            rest()
        }
    }

    private func readPresets() async { if let new = await attempt({ try $0.ownPresets() }) { ownPresets = new } }

    /// Something about the versions or the presets was taken back.
    public func readAgain() {
        stand { [self] in
            await readPresets()
            rest()
        }
        guard let photo, let asset = file?.asset else { return }
        stand { [self] in
            await readVersions(asset)
            guard let new = await attempt({ try $0.preferredEdit(capture: photo)?.version }) else { return }
            if photo == self.photo { chosen = new }
        }
    }

    /// Chooses what the Catalog shows for a photo: a version, or the original.
    public func choose(_ version: PhotoEdit?, for photo: Int64) {
        stand { [self] in
            let done = await attempt { folium -> (isAwaited: Bool, isHere: Bool, back: Change)? in
                let current = try folium.preferredEdit(capture: photo)
                guard let asset = try version?.asset ?? current?.asset ?? folium.filesToEdit(capture: photo).first?.asset
                else { return nil }
                try folium.preferEdit(asset: asset, edit: version?.id)
                let back = Change(title: "Undo Choice of Version", photo: photo) {
                    try $0.preferEdit(asset: current?.asset ?? asset, edit: current?.id)
                }
                let isHere = try folium.filesToEdit(capture: photo).contains { $0.asset == asset && $0.at == .here }
                return (try folium.awaitedEdit(capture: photo) != nil, isHere, back)
            }
            guard let done, let done else { return }
            if photo == self.photo { chosen = version?.id }
            say(version == nil ? "Original selected." : !done.isAwaited ? "Version selected." : state == .closed
                ? "Version selected. The Catalog shows it as soon as its picture is finished."
                : !done.isHere ? "Version selected. Its picture for the Catalog is finished when the original is back."
                : "Version selected. Its picture for the Catalog is finished when Edit closes.", done.back)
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

    /// Whether a picture shows what is set. The crop lies over a whole photo and needs no other picture.
    private func isCurrent(_ shown: Shown?) -> Bool {
        guard let shown, shown.isWhole == isCropping, shown.painted == masking.count else { return false }
        // A veil that is not wanted any more is only hidden.
        if let veiled, shown.veiled != veiled { return false }
        if !isCropping { return shown.set == values }
        let isSame = { (set: Adjustments) in (set.unframed, set.turns, set.angle) == (self.values.unframed, self.values.turns, self.values.angle) }
        // Where the frame of another shape is that nobody has moved, only the helper knows.
        return isSame(shown.set) && (values.crop != nil || values.ratio.shape == nil || (shown.set.crop, shown.set.ratio) == (nil, values.ratio))
    }

    /// Shows the values as fast as the helper can, one picture at a time and always the latest.
    func sketch() {
        guard state == .ready, sketching == nil, let darkroom, !isCurrent(after) else { return }
        let mine = generation
        sketching = Task {
            while mine == generation, state == .ready, !isCurrent(after) {
                let (set, side, isWhole, veil, painted) = (values, wantedSide, isCropping, veiled, masking.count)
                do {
                    // Nothing comes back when a preset was asked for at the same moment.
                    await darkroom.know(strokes(of: set))
                    guard let made = try await darkroom.show(set, over: stored(for: set), longSide: side, view: isWhole ? .whole : .crop, veil: veil)
                    else { continue }
                    let shown = await Shown.of(made, set, isExact: false, side, isWhole: isWhole, veiled: veil, painted: painted)
                    if mine == generation { show(shown) }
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

    private func show(_ shown: Shown) {
        after = shown
        let photo = shown.picture.frame.photo
        size = shown.set.turns % 2 == 0 ? CGSize(width: photo[0], height: photo[1]) : CGSize(width: photo[1], height: photo[0])
    }

    private enum Need { case after, whole, close, before, look(Preset) }

    /// What the page still lacks while nothing moves, the most important first.
    private var need: Need? {
        guard let after, isCurrent(after) else { return nil }
        if isCropping { return after.isExact && after.side >= wantedSide ? nil : .whole }
        if lacksClose { return .close }
        // Both have to have the same shape before anything gets sharper.
        if stage != .after && before?.set != plain { return .before }
        if !after.isExact || after.side < wantedSide { return .after }
        let isBeforeDone = before.map { $0.set == plain && $0.isExact && $0.side >= wantedSide } == true
        if stage != .after && !isBeforeDone { return .before }
        if let look = Preset.all.first(where: lacksLook) { return .look(look) }
        if !isBeforeDone { return .before }
        return presetsInSight.lazy.compactMap(\.preset).first(where: lacksLook).map { .look($0) }
    }

    /// What a preset leaves alone, its small picture has from the photo.
    private func lacksLook(_ preset: Preset) -> Bool {
        if failedLooks.contains(preset.id) { return false }
        guard let set = looks[preset.id]?.set else { return true }
        return !preset.setsExposure && set.exposure != values.exposure
            || !preset.setsBalance && (set.temperature, set.tint) != (values.temperature, values.tint)
    }

    private var wantedSide: Int { min(side, Self.largest) }

    /// The photo without changes, in the same crop, so that both lie exactly over each other.
    private var plain: Adjustments {
        Adjustments().framed(as: values)
    }

    /// Makes what the page lacks, as long as nothing moves.
    public func rest() {
        shrinkAtRest()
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
            let (set, veil) = (values, veiled)
            await darkroom.know(strokes(of: set))
            guard let made = try await darkroom.settle(set, over: stored(for: set), longSide: side, veil: veil) else { return }
            let shown = await Shown.of(made, set, isExact: true, side, veiled: veil)
            // The veil may have been switched on meanwhile.
            if mine == generation, set == values, !isCropping, veiled == nil || veiled == veil { show(shown) }
        // The frame is set on a sketch that takes its time. It is never kept.
        case .whole:
            let set = values
            guard let made = try await darkroom.show(set, over: stored(for: set), longSide: side, view: .wholeAndFine) else { return }
            let shown = await Shown.of(made, set, isExact: true, side, isWhole: true)
            if mine == generation, isCurrent(shown) { show(shown) }
        case .close: try await makeClose(darkroom, mine)
        case .before:
            let set = plain
            if let after, after.set == set, after.isExact { return before = after }
            let isFirst = before?.set != set
            guard let made = isFirst ? try await darkroom.show(set, longSide: side)
                : try await darkroom.settle(set, longSide: side) else { return }
            let shown = await Shown.of(made, set, isExact: !isFirst, side)
            if mine == generation { before = shown }
        case .look(let preset):
            var set = preset.set
            // The engine would have to begin anew for the photo after that.
            set.noise = values.noise
            if !preset.setsExposure { set.exposure = values.exposure }
            if !preset.setsBalance { (set.temperature, set.tint) = (values.temperature, values.tint) }
            do {
                guard let made = try await darkroom.show(set, longSide: Self.lookSide) else { return }
                let shown = await Shown.of(made, set, isExact: false, Self.lookSide)
                if mine == generation { looks[preset.id] = shown }
            } catch where (error as? DarkroomError) != .interrupted {
                guard mine == generation else { return }
                // One preset that cannot be drawn takes no photo away, and is not tried again for this one.
                failedLooks.insert(preset.id)
                // It was the preset that stopped the helper, and not the photo.
                await darkroom.startsAgain()
            }
        }
    }

    // MARK: Pictures for the Catalog

    /// Makes the pictures of versions that have none, as long as the page is closed. It is asked for
    /// again and again, and does nothing while nothing is new.
    public func finishVersions() {
        guard state == .closed, lent == 0, finishing == nil, let finisher else { return }
        let revision = folium.libraryRevision()
        if let finished, finished.revision == revision,
           !finished.isWaiting || ContinuousClock.now - finished.at < .seconds(2) { return }
        finishing = Task {
            var away: Set<Int64> = []
            while state == .closed, !Task.isCancelled {
                let passed = given.union(away)
                let urgent = urgent
                let next = await attempt {
                    let open = try $0.unfinishedEdits().filter { !passed.contains($0.id) }
                    return open.first { $0.id == urgent } ?? open.first
                }
                guard let next, let next else {
                    finished = (folium.libraryRevision(), !away.isEmpty, .now)
                    break
                }
                if room() < Self.reserve {
                    if !lacksRoom { say("There is too little room on this Mac to finish your versions. They are stored, and are finished once there is.", isTrouble: true) }
                    (lacksRoom, finished) = (true, (folium.libraryRevision(), true, .now))
                    break
                }
                lacksRoom = false
                do {
                    if try await !finish(next, finisher) { away.insert(next.id) }
                } catch {
                    // It was stopped because the page has opened.
                    if state == .closed, !Task.isCancelled {
                        given.insert(next.id)
                        say("The picture of \(next.name ?? "a version") could not be finished. \(error.sentence) The version itself is stored, and Folium tries again the next time it starts.", isTrouble: true)
                    }
                }
            }
            await finisher.close()
            finishing = nil
        }
    }

    /// How it went to finish one version at once.
    public enum Finishing: Equatable, Sendable {
        case done
        /// The drive or the card with the original is not connected.
        case away
        case failed(String)
    }

    /// Finishes a version that somebody waits for. While its photo is on the page the helper there does
    /// it, because two of them would share the memory. Otherwise it is made with those of the Catalog.
    public func finishNow(_ version: PhotoEdit) async -> Finishing {
        filling?.cancel()
        if state == .ready, file?.asset == version.asset, isSmall {
            // No picture of a small original is ever kept as a finished one.
            if originalIsHere { await changeToOriginal() }
            if isSmall || state == .away { return .away }
        }
        if state == .ready, file?.asset == version.asset, let darkroom {
            guard room() >= Self.reserve else { return .failed("There is too little room on this Mac.") }
            guard let set = Self.set(of: version) else { return .failed("A newer Folium has made this version.") }
            do {
                await darkroom.know(strokes(of: set))
                let made = try await darkroom.finish(set, over: Self.before(version))
                try await keep(made, version)
                return .done
            } catch { return .failed(error.sentence) }
        }
        // It comes first, also if an earlier try failed and nothing is new since then.
        given.remove(version.id)
        urgent = version.id
        while !Task.isCancelled {
            // The page has opened the photo meanwhile, and has the helper.
            if state == .ready, file?.asset == version.asset { return await finishNow(version) }
            let folium = folium
            let now = await attempt { _ in
                (try folium.planExport(edit: version.id).isFinished,
                 try folium.filesToEdit(capture: version.capture).first { $0.asset == version.asset }?.at)
            }
            await whenAsked?()
            guard let now else { return .failed("Folium's catalog has not answered.") }
            if now.0 { return .done }
            guard let place = now.1, place != .nowhere else { return .failed("Folium knows no place where its original can be read.") }
            if place != .here { return .away }
            if given.contains(version.id) { return .failed("The photo could not be developed.") }
            if room() < Self.reserve { return .failed("There is too little room on this Mac.") }
            guard helper != nil else { return .failed("This copy of Folium cannot develop photos.") }
            switch state {
            case .closed:
                finished = nil
                finishVersions()
            // It goes on when the photo is there.
            case .opening, .away, .nowhere: break
            // The page has opened it while the catalog was asked.
            case .ready where file?.asset == version.asset: continue
            default: return .failed("Edit cannot open the photo.")
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return .failed("")
    }

    private func keep(_ made: Developed, _ edit: PhotoEdit) async throws {
        let (folium, encode) = (folium, encode)
        try await Task.detached {
            guard let jpeg = encode(made) else { throw DarkroomError.notDeveloped("The picture cannot be written.") }
            try folium.keepFinished(picture: FinishedPicture(edit: edit.id, release: made.release, width: UInt32(made.width),
                                                             height: UInt32(made.height), jpeg: jpeg))
        }.value
    }

    /// Returns false if the file is away.
    private func finish(_ edit: PhotoEdit, _ finisher: Darkroom) async throws -> Bool {
        let folium = folium
        let read = Task.detached {
            (try folium.readToEdit(capture: edit.capture, asset: edit.asset),
             try folium.filesToEdit(capture: edit.capture).first { $0.asset == edit.asset }?.isRaw,
             try folium.paintedStrokes(asset: edit.asset))
        }
        let (content, isRaw, strokes) = try await read.value
        // The page was opened meanwhile, and needs the memory.
        try Task.checkCancellation()
        if content == .away { return false }
        guard case .read(let bytes) = content, let isRaw, let set = Self.set(of: edit) else {
            throw DarkroomError.unreadable("The file cannot be read.")
        }
        try await finisher.open(bytes, isRaw: isRaw)
        try Task.checkCancellation()
        await finisher.know(strokes)
        let made = try await finisher.finish(set, over: Self.before(edit))
        try await keep(made, edit)
        return true
    }

    func stopFinishing() {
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

    public func say(_ text: String, isTrouble: Bool = false) { notice = Notice(text, isTrouble: isTrouble) }

    func say(_ text: String, _ change: Change) {
        changes?.add(change)
        notice = Notice(text, change: change.id)
    }

    private func fail(_ error: any Error) {
        guard error is DarkroomError else { return say(error.sentence, isTrouble: true) }
        guard state == .ready else {
            return say("The last change could not be stored. It comes back when you open that photo again.", isTrouble: true)
        }
        if let asset = file?.asset, values != Self.set(of: draft?.edit) { unsaved[asset] = values }
        state = Self.state(after: error)
        // There is no photo to draw a frame on, and the keys belong to the page again.
        isCropping = false
        zoom.end()
    }

    private func attempt<T: Sendable>(_ question: @escaping @Sendable (Folium) throws -> T) async -> T? {
        let folium = folium
        do { return try await Task.detached { try question(folium) }.value } catch {
            say(error.sentence, isTrouble: true)
            return nil
        }
    }

    // MARK: For checks

    /// Holds back what the catalog has answered to `finishNow`.
    var whenAsked: (@MainActor () async -> Void)?

    /// Whether anything is still on its way to the page, or into the catalog.
    public var isBusy: Bool { state == .opening || inLine > 0 || sketching != nil || resting != nil || nudging != nil }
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
