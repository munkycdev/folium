import FoliumBindings
import Foundation

/// What a photographer can set. It has the values of `develop/src/adjustments.rs`.
public struct Adjustments: Hashable, Sendable {
    /// In hundredths of a stop, up to two stops either way.
    public var exposure = 0
    /// From -100 to 100, like all that follow.
    public var contrast = 0
    public var highlights = 0
    public var shadows = 0
    public var temperature = 0
    public var tint = 0
    public var saturation = 0
    public var ratio = Ratio.asShot
    /// Quarter turns clockwise, 0 to 3, before the angle.
    public var turns = 0
    /// Tenths of a degree clockwise.
    public var angle = 0
    /// What is left. Nothing is the largest part of this shape around the middle.
    public var crop: Crop?
    /// Where white begins and where black ends.
    public var whites = 0
    public var blacks = 0
    public var curves = Curves()
    public var ranges = Ranges()
    public var grading = Grading()
    /// Below 0 less than a RAW file starts with, above 0 more.
    public var sharpness = 0
    /// How much noise of a RAW file is taken away, 0 to 100.
    public var noise = 0
    /// Parts of the photo with sliders of their own.
    public var masks: [Mask] = []

    public enum Ratio: String, Codable, Sendable {
        case asShot = "as-shot"
        case square
        /// 4:5, always upright.
        case fourFive = "four-five"
        /// 16:9, always wide.
        case wide
        /// Whatever the crop is.
        case free
    }

    /// A part of the photo as it stands after its quarter turns, in hundred-thousandths of its width and
    /// height. A photo that leans reaches beyond itself, so a good one can begin below 0.
    public struct Crop: Codable, Hashable, Sendable {
        static let whole = 100_000.0
        public var x, y, w, h: Int
    }

    public init() {}
}

extension Adjustments: Codable {
    private enum Key: String, CodingKey {
        case exposure, contrast, highlights, shadows, temperature, tint, saturation, ratio, turns, angle, crop
        case whites, blacks, curves, ranges, grading, sharpness, noise, masks
    }

    /// The first eight are always there, as Folium has written them from the start. Each that came later
    /// is there when it is something (ADR 035).
    public func encode(to encoder: any Encoder) throws {
        var to = encoder.container(keyedBy: Key.self)
        try to.encode(exposure, forKey: .exposure)
        try to.encode(contrast, forKey: .contrast)
        try to.encode(highlights, forKey: .highlights)
        try to.encode(shadows, forKey: .shadows)
        try to.encode(temperature, forKey: .temperature)
        try to.encode(tint, forKey: .tint)
        try to.encode(saturation, forKey: .saturation)
        try to.encode(ratio, forKey: .ratio)
        if turns != 0 { try to.encode(turns, forKey: .turns) }
        if angle != 0 { try to.encode(angle, forKey: .angle) }
        try to.encodeIfPresent(crop, forKey: .crop)
        if whites != 0 { try to.encode(whites, forKey: .whites) }
        if blacks != 0 { try to.encode(blacks, forKey: .blacks) }
        if curves != Curves() { try to.encode(curves, forKey: .curves) }
        if ranges != Ranges() { try to.encode(ranges, forKey: .ranges) }
        if grading != Grading() { try to.encode(grading, forKey: .grading) }
        if sharpness != 0 { try to.encode(sharpness, forKey: .sharpness) }
        if noise != 0 { try to.encode(noise, forKey: .noise) }
        if !masks.isEmpty { try to.encode(masks, forKey: .masks) }
    }

    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: Key.self)
        exposure = try from.decode(Int.self, forKey: .exposure)
        contrast = try from.decode(Int.self, forKey: .contrast)
        highlights = try from.decode(Int.self, forKey: .highlights)
        shadows = try from.decode(Int.self, forKey: .shadows)
        temperature = try from.decode(Int.self, forKey: .temperature)
        tint = try from.decode(Int.self, forKey: .tint)
        saturation = try from.decode(Int.self, forKey: .saturation)
        ratio = try from.decode(Ratio.self, forKey: .ratio)
        turns = try from.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        angle = try from.decodeIfPresent(Int.self, forKey: .angle) ?? 0
        // One without a size is none. The helper sees it the same way.
        crop = try from.decodeIfPresent(Crop.self, forKey: .crop).flatMap { $0.w > 0 && $0.h > 0 ? $0 : nil }
        whites = try from.decodeIfPresent(Int.self, forKey: .whites) ?? 0
        blacks = try from.decodeIfPresent(Int.self, forKey: .blacks) ?? 0
        curves = try from.decodeIfPresent(Curves.self, forKey: .curves) ?? Curves()
        ranges = try from.decodeIfPresent(Ranges.self, forKey: .ranges) ?? Ranges()
        grading = try from.decodeIfPresent(Grading.self, forKey: .grading) ?? Grading()
        sharpness = try from.decodeIfPresent(Int.self, forKey: .sharpness) ?? 0
        noise = try from.decodeIfPresent(Int.self, forKey: .noise) ?? 0
        masks = try from.decodeIfPresent([Mask].self, forKey: .masks) ?? []
    }
}

/// A picture that the helper made.
public struct Developed: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// What to store with this state, word for word.
    public let instructions: String
    /// The engine that made it.
    public let release: String
    /// Red, green and blue in 8 bits each, from the top. The colours are those of Display P3.
    public let pixels: Data
    /// Which part of the photo is left, also if this picture shows all of it.
    public let frame: Frame
    /// How much of each pixel the mask covers that was asked for. Empty if none was.
    public var veil = Data()

    public struct Frame: Decodable, Equatable, Sendable {
        /// Width and height of the whole photo as it stands after its quarter turns, in pixels.
        let photo: [Int]
        /// From the left, from the top, across and down, in shares of that.
        let crop: [Double]
        /// The same if nobody had set a crop or chosen a shape. Some cameras frame a RAW file themselves.
        let own: [Double]
        /// How a place on the picture leads to the photo as it was held. See `PhotoWay`.
        var place: [Double]?
        /// How many masks of another program it has.
        var others = 0
    }
}

/// What to store with a state.
public struct Described: Equatable, Sendable {
    /// The words of the engine.
    public let instructions: String
    /// The engine that understands them.
    public let release: String
}

/// Why there is no picture.
public enum DarkroomError: Error, Equatable {
    /// The helper could not be started, or stopped twice with the same photo.
    case stopped
    /// Another photo was opened in the meantime.
    case interrupted
    case unreadable(String)
    case unknownInstructions(String)
    case notDeveloped(String)
    /// A small original is not enough, or there can be none of this photo.
    case needsOriginal(String)
}

/// Develops one photo at a time in a program of its own, which can neither open nor write a file
/// (ADR 021 and 023). It gets the bytes of a photo that Folium has read and compared.
public actor Darkroom {
    /// The engine of the helper. What another one has kept for itself it cannot open.
    public static let release = "greycard 0.15.0"

    /// The program, and what it may do.
    public struct Helper: Sendable {
        let program: URL
        let sandbox: URL
        /// In the app that somebody installs, this service starts the program inside its bundle.
        let service: String?

        public init(program: URL, sandbox: URL) { (self.program, self.sandbox, service) = (program, sandbox, nil) }

        #if canImport(ObjectiveC)
            /// The one of the installed app.
            public static let inBundle = Self(service: (Bundle.main.bundleIdentifier ?? "") + ".develop")

            private init(service: String) {
                (program, sandbox, self.service) = (URL(filePath: "/"), URL(filePath: "/"), service)
            }
        #endif

        /// The path as the sandbox sees it. `resolvingSymlinksInPath` leaves out `/private`.
        static func real(_ url: URL) -> String {
            guard let path = realpath(url.path, nil) else { return url.path }
            defer { free(path) }
            return String(cString: path)
        }

        /// The sandbox exists on a Mac only. Elsewhere Folium has tests and no window.
        func process() -> Process {
            let process = Process()
            #if os(macOS)
                let program = Self.real(program)
                process.executableURL = URL(filePath: "/usr/bin/sandbox-exec")
                process.arguments = ["-D", "HELPER=" + program, "-f", sandbox.path, program]
            #else
                process.executableURL = program
            #endif
            // It learns nothing about the person or the photo.
            process.environment = [:]
            process.currentDirectoryURL = URL(filePath: "/")
            return process
        }

        func start() throws -> Worker {
            #if canImport(ObjectiveC)
                if let service {
                    guard let worker = Worker(service: service) else { throw DarkroomError.stopped }
                    return worker
                }
            #endif
            let process = process()
            let (asks, answers) = (Pipe(), Pipe())
            (process.standardInput, process.standardOutput) = (asks, answers)
            try process.run()
            // Only the helper holds these now, so that each side notices when the other one ends.
            try? asks.fileHandleForReading.close()
            try? answers.fileHandleForWriting.close()
            return Worker(asks: asks.fileHandleForWriting, answers: answers.fileHandleForReading, stop: {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }, process: process)
        }
    }

    /// A stroke, and how many of its points the helper knows.
    private struct Known {
        var stroke: PaintedStroke
        var told = 0
    }

    private struct Waiting {
        let want: Want
        let photo: Data?
        let answered: CheckedContinuation<(Got, Data), any Error>
        var isFinish: Bool { if case .finish = want { true } else { false } }
    }

    private var helper: Helper
    private var line: Line?
    private var number: UInt64 = 0
    private var waiting: [UInt64: Waiting] = [:]
    /// What is open, for a helper that has to start again.
    private var open: (content: Data, want: Want)?
    /// How many were opened. By it somebody can ask for the photo they mean.
    private var opened = 0
    private var mayStartAgain = true
    private var strokes: [Int64: Known] = [:]
    private let patience: Duration

    public init(_ helper: Helper, patience: Duration = .seconds(10)) {
        (self.helper, self.patience) = (helper, patience)
    }

    deinit { line?.end() }

    /// Opens a photo in place of the one before. What is being finished has some seconds to get
    /// there. A helper that is still busy then, or only shows something, makes way for another.
    @discardableResult public func open(_ photo: Data, isRaw: Bool) async throws -> Int { try await take(photo, .open(isRaw: isRaw)) }

    /// Opens the small original of a photo in place of the one before (ADR 038). It has no finished picture.
    public func restore(_ small: Data) async throws { _ = try await take(small, .restore) }

    /// Makes a small original of the photo that `open` has given this number, and never of another.
    public func shrink(_ photo: Int) async throws -> Data {
        guard photo == opened else { throw DarkroomError.interrupted }
        let (got, small) = try await ask(.shrink)
        guard case .shrunk(let release) = got else { throw DarkroomError.interrupted }
        guard release == Self.release else { throw DarkroomError.notDeveloped("This helper belongs to another Folium.") }
        return small
    }

    private func take(_ content: Data, _ want: Want) async throws -> Int {
        let latest = ContinuousClock.now + patience
        while waiting.values.contains(where: \.isFinish), ContinuousClock.now < latest {
            try await Task.sleep(for: .milliseconds(20))
        }
        if !waiting.isEmpty {
            line?.end()
            line = nil
            for one in letGo() { one.answered.resume(returning: (.passedOver, Data())) }
        }
        (open, mayStartAgain, opened) = ((content, want), true, opened + 1)
        let mine = opened
        // The helper forgets the strokes with the photo.
        forgetTold()
        guard case .opened = try await ask(want, content).0 else { throw DarkroomError.interrupted }
        return mine
    }

    /// Strokes that masks name from now on. One that has become longer may come again.
    public func know(_ new: [PaintedStroke]) {
        for stroke in new { strokes[stroke.id, default: Known(stroke: stroke)].stroke = stroke }
    }

    /// A state as it was stored: the instructions of the engine, and the values that led to them.
    public struct Before: Encodable, Sendable {
        let instructions: String
        let adjustments: Adjustments

        public init(instructions: String, adjustments: Adjustments) {
            (self.instructions, self.adjustments) = (instructions, adjustments)
        }
    }

    /// What to store with these values.
    public func describe(_ set: Adjustments, over before: Before? = nil) async throws -> Described {
        let (got, _) = try await ask(.describe(Look(adjustments: set, before: before, longSide: nil)))
        guard case .described(let words) = got else { throw DarkroomError.interrupted }
        return Described(instructions: words.instructions, release: words.release)
    }

    /// What a quick picture shows: what the crop leaves, or all of the photo, for the frame of the crop. A
    /// fine one has all its pixels, also if it takes longer.
    public enum View: Sendable { case crop, whole, wholeAndFine }

    /// Shows these values quickly, or returns nil if newer ones came before they could be seen.
    public func show(_ set: Adjustments, over before: Before? = nil, longSide: Int? = nil, view: View = .crop, veil: Int64? = nil) async throws -> Developed? {
        let (got, pixels) = try await ask(.show(Look(adjustments: set, before: before, longSide: longSide, view: view, veil: veil)))
        return Self.picture(got, pixels)
    }

    /// Shows these values exactly, now that the slider rests. A slider that moves again does not wait
    /// for it. Returns nil if newer ones came first. `part` is what to show at its actual size, in shares
    /// of what the crop leaves.
    public func settle(_ set: Adjustments, over before: Before? = nil, longSide: Int? = nil, part: CropFrame? = nil, veil: Int64? = nil) async throws -> Developed? {
        let (got, pixels) = try await ask(.settle(Look(adjustments: set, before: before, longSide: longSide, part: part.map { [$0.x, $0.y, $0.w, $0.h] }, veil: veil)))
        return Self.picture(got, pixels)
    }

    /// Develops these values for good.
    public func finish(_ set: Adjustments, over before: Before? = nil, longSide: Int? = nil) async throws -> Developed {
        let (got, pixels) = try await ask(.finish(Look(adjustments: set, before: before, longSide: longSide)))
        guard let picture = Self.picture(got, pixels) else { throw DarkroomError.interrupted }
        return picture
    }

    /// Gives the photo another try, because something else has stopped the helper.
    func startsAgain() { mayStartAgain = true }

    /// Ends the helper and gives its memory back.
    public func close() {
        (open, mayStartAgain, strokes) = (nil, false, [:])
        line?.end()
        line = nil
        giveUp()
    }

    /// For checks: another program takes its place the next time it starts.
    func use(_ helper: Helper) { self.helper = helper }

    /// For tests: whether it has something to do, and what happens if it stops by itself.
    var isAsked: Bool { !waiting.isEmpty }
    private(set) var starts = 0
    func stopHelper(_ signal: Int32 = SIGKILL) {
        if let process { kill(process.processIdentifier, signal) } else { line?.worker.stop() }
    }
    /// It stops at what it has to do now, and once more when it is asked for that again. What it may have
    /// answered meanwhile is not heard. False if it has nothing to do.
    func stopAtThis() -> Bool {
        guard isAsked else { return false }
        for _ in 0..<2 {
            guard let stopped = line else { break }
            stopped.worker.stop()
            heard(stopped, nil)
        }
        return true
    }
    var process: Process? { line?.worker.process }

    // MARK: The conversation

    private func ask(_ want: Want, _ photo: Data? = nil) async throws -> (Got, Data) {
        guard open != nil else { throw DarkroomError.notDeveloped("No photo is open.") }
        let (got, pixels) = try await withCheckedThrowingContinuation { answered in
            number += 1
            waiting[number] = Waiting(want: want, photo: photo, answered: answered)
            guard line == nil else { return send(number) }
            guard start() else { return giveUp() }
            waiting.keys.sorted().forEach(send)
        }
        if case .failed(let failure) = got { throw failure }
        return (got, pixels)
    }

    private static func picture(_ got: Got, _ pixels: Data) -> Developed? {
        guard case .picture(let made) = got else { return nil }
        // The veil follows the colours.
        let end = pixels.startIndex + min(made.width * made.height * 3, pixels.count)
        return Developed(width: made.width, height: made.height, instructions: made.instructions, release: made.release,
                         pixels: made.hasVeil ? pixels[..<end] : pixels, frame: made.frame, veil: made.hasVeil ? pixels[end...] : Data())
    }

    private func send(_ number: UInt64) {
        guard let one = waiting[number] else { return }
        // Each stroke goes over once, before the first look that needs it, and then only what is new of it.
        for id in Set(one.want.masks.flatMap(\.strokes)) {
            guard let known = strokes[id], known.told < known.stroke.points.count else { continue }
            line?.send(Request(number: 0, want: .paint(known.stroke, from: known.told)), Data())
            strokes[id]?.told = known.stroke.points.count
        }
        line?.send(Request(number: number, want: one.want), one.photo ?? Data())
    }

    /// Starts a helper that has the photo open, unless one of those who wait brings it along.
    private func start() -> Bool {
        starts += 1
        forgetTold()
        line = try? Line(helper.start()) { [weak self] line, message in
            Task { await self?.heard(line, message) }
        }
        if let open, !waiting.values.contains(where: { $0.photo != nil }) {
            line?.send(Request(number: 0, want: open.want), open.content)
        }
        return line != nil
    }

    private func heard(_ from: Line, _ message: (Answer, Data)?) {
        // One that was ended or replaced has nothing to say any more.
        guard from === line else { return }
        if let (answer, pixels) = message {
            waiting.removeValue(forKey: answer.number)?.answered.resume(returning: (answer.got, pixels))
            return
        }
        line = nil
        // A photo that it stops at twice would stop it again.
        guard mayStartAgain, !waiting.isEmpty, start() else { return giveUp() }
        mayStartAgain = false
        waiting.keys.sorted().forEach(send)
    }

    private func forgetTold() { for id in strokes.keys { strokes[id]?.told = 0 } }

    private func giveUp() {
        for one in letGo() { one.answered.resume(throwing: DarkroomError.stopped) }
    }

    private func letGo() -> [Waiting] {
        defer { waiting = [:] }
        return Array(waiting.values)
    }
}

/// The program that develops photos while it runs: its two pipes, and the way to end it.
struct Worker: Sendable {
    let asks: FileHandle
    let answers: FileHandle
    /// Ends it at once if it still runs.
    let stop: @Sendable () -> Void
    /// It, where Folium has started it itself.
    let process: Process?
}

// MARK: - What goes over the line

private struct Request: Encodable {
    let number: UInt64
    let want: Want
}

private struct Look: Encodable {
    let adjustments: Adjustments
    let before: Darkroom.Before?
    let longSide: Int?
    var whole = false
    var fine = false
    var part: [Double]?
    var veil: Int64?

    enum CodingKeys: String, CodingKey {
        case adjustments, before, whole, fine, part, veil
        case longSide = "long_side"
    }
}

extension Look {
    init(adjustments: Adjustments, before: Darkroom.Before?, longSide: Int?, view: Darkroom.View, veil: Int64? = nil) {
        self.init(adjustments: adjustments, before: before, longSide: longSide, whole: view != .crop, fine: view == .wholeAndFine, veil: veil)
    }
}

private enum Want: Encodable {
    case open(isRaw: Bool)
    case restore, shrink
    case describe(Look)
    case show(Look)
    case settle(Look)
    case finish(Look)
    /// A stroke, or its points from this number on.
    case paint(PaintedStroke, from: Int)

    private enum Key: String, CodingKey { case open, describe, show, settle, finish, paint }

    private struct Paint: Encodable {
        let id: Int64
        let radius, softness, strength: Int32
        let takes_away: Bool
        let points: [Int32]
    }

    private var word: String? {
        switch self {
        case .restore: "restore"
        case .shrink: "shrink"
        default: nil
        }
    }

    /// What needs its strokes before it. To describe values none is needed.
    var masks: [Adjustments.Mask] {
        switch self {
        case .show(let look), .settle(let look), .finish(let look): look.adjustments.masks
        case .open, .restore, .shrink, .describe, .paint: []
        }
    }

    func encode(to encoder: any Encoder) throws {
        // Those without anything more are only a word.
        if let word = word {
            var one = encoder.singleValueContainer()
            return try one.encode(word)
        }
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .restore, .shrink: break
        case .open(let isRaw): try container.encode(["is_raw": isRaw], forKey: .open)
        case .describe(let look): try container.encode(look, forKey: .describe)
        case .settle(let look): try container.encode(look, forKey: .settle)
        case .show(let look): try container.encode(look, forKey: .show)
        case .finish(let look): try container.encode(look, forKey: .finish)
        case .paint(let s, let from):
            try container.encode(Paint(id: s.id, radius: s.radius, softness: s.softness, strength: s.strength, takes_away: s.takesAway,
                                       points: Array(s.points[from...])), forKey: .paint)
        }
    }
}

private struct Answer: Decodable {
    let number: UInt64
    let got: Got
}

private struct Made: Decodable {
    let width: Int
    let height: Int
    let instructions: String
    let release: String
    let frame: Developed.Frame
    let hasVeil: Bool

    enum CodingKeys: String, CodingKey {
        case width, height, instructions, release, frame
        case hasVeil = "has_veil"
    }
}

private struct Words: Decodable {
    let instructions: String
    let release: String
}

private enum Got: Decodable {
    case opened, passedOver
    case picture(Made)
    case described(Words)
    case shrunk(release: String)
    case failed(DarkroomError)

    private enum Key: String, CodingKey { case picture, described, shrunk, failed }
    private enum Reason: String, CodingKey {
        case unreadable
        case unknownInstructions = "unknown-instructions"
        case notDeveloped = "not-developed"
        case needsOriginal = "needs-original"
    }

    init(from decoder: any Decoder) throws {
        if let word = try? decoder.singleValueContainer().decode(String.self) {
            self = word == "opened" ? .opened : .passedOver
            return
        }
        let container = try decoder.container(keyedBy: Key.self)
        if let made = try container.decodeIfPresent(Made.self, forKey: .picture) {
            self = .picture(made)
            return
        }
        if let words = try container.decodeIfPresent(Words.self, forKey: .described) {
            self = .described(words)
            return
        }
        if let one = try container.decodeIfPresent([String: String].self, forKey: .shrunk) {
            self = .shrunk(release: one["release"] ?? "")
            return
        }
        let reasons = try container.nestedContainer(keyedBy: Reason.self, forKey: .failed)
        if let why = try reasons.decodeIfPresent(String.self, forKey: .unreadable) {
            self = .failed(.unreadable(why))
        } else if let why = try reasons.decodeIfPresent(String.self, forKey: .unknownInstructions) {
            self = .failed(.unknownInstructions(why))
        } else if let why = try reasons.decodeIfPresent(String.self, forKey: .needsOriginal) {
            self = .failed(.needsOriginal(why))
        } else {
            self = .failed(.notDeveloped(try reasons.decode(String.self, forKey: .notDeveloped)))
        }
    }
}

/// The two pipes to one running helper. A photo is larger than a pipe, so sending waits for the
/// helper to read, and must not hold up anybody.
private final class Line: Sendable {
    typealias Heard = @Sendable (Line, (Answer, Data)?) -> Void

    let worker: Worker
    private let sending = DispatchQueue(label: "folium.darkroom.sending")

    init(_ worker: Worker, heard: @escaping Heard) {
        // Without this a helper that has stopped would end Folium at the next word to it.
        signal(SIGPIPE, SIG_IGN)
        self.worker = worker
        Thread.detachNewThread { [self] in
            while let message = Self.receive(worker.answers) { heard(self, message) }
            heard(self, nil)
            // It says nothing any more, so nobody waits for it.
            worker.stop()
        }
    }

    func send(_ request: Request, _ photo: Data) {
        guard let head = try? JSONEncoder().encode(request) else { return }
        var start = Data()
        withUnsafeBytes(of: UInt32(head.count).littleEndian) { start.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(photo.count).littleEndian) { start.append(contentsOf: $0) }
        let to = worker.asks
        sending.async { [start] in
            // If it has stopped, the end of its answers says so.
            for part in [start + head, photo] where !part.isEmpty { try? to.write(contentsOf: part) }
        }
    }

    /// The helper ends as soon as nobody asks any more. One that hangs is stopped. It has nothing
    /// that could be lost.
    func end() {
        let worker = worker
        sending.async { try? worker.asks.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { worker.stop() }
    }

    private static func receive(_ from: FileHandle) -> (Answer, Data)? {
        guard let sizes = read(12, from) else { return nil }
        let number = { (range: Range<Int>) in sizes[range].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
        guard let head = read(Int(number(0..<4)), from), let size = Int(exactly: number(4..<12)),
              let answer = try? JSONDecoder().decode(Answer.self, from: head), let pixels = read(size, from)
        else { return nil }
        return (answer, pixels)
    }

    private static func read(_ count: Int, _ from: FileHandle) -> Data? {
        var data = Data()
        while data.count < count {
            guard let more = try? from.read(upToCount: count - data.count), !more.isEmpty else { return nil }
            data.append(more)
        }
        return data
    }
}
