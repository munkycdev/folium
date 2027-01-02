import FoliumBindings
import Foundation

/// What macOS reads from a picture, to compare with what Folium says (ADR 024).
public struct SystemFacts: Equatable, Sendable {
    /// "2026-12-20T07:00:00", by the clock of the camera.
    public var captured: String?
    /// The model, which Folium shows after the maker.
    public var camera: String?
    public var lens: String?
    /// Degrees north and east.
    public var place: SIMD2<Double>?
    public var shape: Shape?
    /// The longer side in pixels.
    public var longest: Int?

    /// How a picture stands once it is turned as the camera was held.
    public enum Shape: Equatable, Sendable {
        case wide, upright, square

        public init(width: Int, height: Int) { self = width == height ? .square : width > height ? .wide : .upright }
    }

    public init(captured: String? = nil, camera: String? = nil, lens: String? = nil, place: SIMD2<Double>? = nil,
                shape: Shape? = nil, longest: Int? = nil) {
        (self.captured, self.camera, self.lens, self.place, self.shape, self.longest) = (captured, camera, lens, place, shape, longest)
    }
}

/// Goes through a first look once and says what was read rightly. The words are fixed and the rest are numbers, so that
/// no name, place or picture can leave the Mac with it.
public struct FirstLook: Sendable {
    /// Something that Folium and macOS both read.
    enum Fact: CaseIterable {
        case date, camera, lens, place

        /// Folium has one date and one place for all files of a photo.
        var title: String {
            switch self {
            case .date: "Date of the photo"
            case .camera: "Camera"
            case .lens: "Lens"
            case .place: "Place of the photo"
            }
        }
    }

    struct Agreement: Equatable {
        /// Both say the same, or something else.
        var same = 0, different = 0
        /// Only one of them says anything.
        var onlyMac = 0, onlyFolium = 0

        mutating func add<Value>(_ folium: Value?, _ mac: Value?, _ agree: (Value, Value) -> Bool) {
            switch (folium, mac) {
            case (let folium?, let mac?): if agree(folium, mac) { same += 1 } else { different += 1 }
            case (nil, _?): onlyMac += 1
            case (_?, nil): onlyFolium += 1
            case (nil, nil): break
            }
        }

        static let nothing = "neither says one"

        var words: String {
            let parts = [(same, "same"), (different, "DIFFERENT"), (onlyMac, "missed by Folium"), (onlyFolium, "read by Folium only")]
            let said = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
            return said.isEmpty ? Self.nothing : said.joined(separator: ", ")
        }
    }

    struct Row {
        var files = 0, videos = 0, unread = 0, tooLarge = 0, notOpened = 0, withoutPicture = 0
        var bytes: UInt64 = 0
        var facts: [Fact: Agreement] = [:]
        /// Photos that Edit can open, with the shape they should have.
        var editable: [(photo: EditablePhoto, capture: Int64, shape: SystemFacts.Shape?)] = []
        var developed = 0, turned = 0
        var failures: [String: Int] = [:]
        var reading: [Duration] = [], drawing: [Duration] = [], developing: [Duration] = []
        /// How long the large pictures are, in pixels.
        var longest: [Int] = []
    }

    let folium: Folium
    let helper: Darkroom.Helper?
    /// What macOS says about a file, and whether it can draw it at all.
    let examine: @Sendable (Data) -> SystemFacts?
    /// Makes the picture that fills a screen.
    let enlarge: @Sendable (Data) -> Data?
    /// One file must not hold up all others.
    let patience: Duration

    public init(folium: Folium, helper: Darkroom.Helper?, examine: @escaping @Sendable (Data) -> SystemFacts?,
                enlarge: @escaping @Sendable (Data) -> Data?, patience: Duration = .seconds(120)) {
        (self.folium, self.helper, self.examine, self.enlarge, self.patience) = (folium, helper, examine, enlarge, patience)
    }

    /// Endings that say what a file is. Any other could be part of a name.
    static let known: Set = ["RAF", "DNG", "GPR", "CR2", "CR3", "NEF", "ARW", "ORF", "RW2", "PEF", "JPG", "JPEG", "HEIC", "HEIF", "HIF",
                             "PNG", "TIF", "TIFF", "PSD", "WEBP", "GIF", "AVIF", "JXL", "MOV", "MP4", "M4V", "AVI", "INSV", "INSP", "360"]

    static func type(_ name: String) -> String {
        let ending = (name as NSString).pathExtension.uppercased()
        return known.contains(ending) ? ending : "Other"
    }

    /// More than this is not held in memory at once.
    private static let most: UInt64 = 256 << 20

    /// So many files of each kind are developed. A large RAW file takes many seconds, and hundreds of them more than an hour.
    static let mostDeveloped = 12

    /// Reads all photos one after the other, and develops some of each kind after that. Call it away from the main thread.
    /// Says before each photo how many are done, and of how many. What was read is said before anything is developed, so that
    /// it is not lost when somebody quits.
    public func report(picturesAfter: Duration, progress: @Sendable (Int, Int) -> Void = { _, _ in },
                       say: @Sendable ([String]) -> Void) async throws {
        var rows: [String: Row] = [:]
        var photos = 0, pairs = 0, live = 0, still = 0, thumbnails = 0, previews = 0, wrong = 0, unjudged = 0
        let days = try folium.libraryDays(filter: LibraryFilter())
        let all = try folium.libraryPageInOrder(filter: LibraryFilter(), order: .newest, skip: 0,
                                                limit: days.reduce(0) { $0 + $1.captures })
        for photo in all {
            progress(photos, all.count)
            photos += 1
            if photo.hasRaw && photo.hasImage { pairs += 1 }
            if photo.hasImage && photo.hasVideo { live += 1 }
            let details = try folium.libraryDetails(capture: photo.capture)
            if details.lacksMotion { still += 1 }
            let thumbnail = try folium.thumbnail(capture: photo.capture)
            if thumbnail != nil { thumbnails += 1 }
            if try folium.preview(capture: photo.capture) != nil { previews += 1 }
            var place: SIMD2<Double>?
            if case .here(let north, let east, _) = try folium.takenAt(capture: photo.capture) { place = SIMD2(north, east) }
            let editable = try folium.filesToEdit(capture: photo.capture)
            var shapes: [SystemFacts.Shape] = []
            for file in details.files {
                var row = rows[Self.type(file.name)] ?? Row()
                defer { rows[Self.type(file.name)] = row }
                (row.files, row.bytes) = (row.files + 1, row.bytes + file.size)
                guard file.kind != .video else { row.videos += 1; continue }
                guard file.size <= Self.most else { row.tooLarge += 1; continue }
                let clock = ContinuousClock()
                var content: Data?
                row.reading.append(clock.measure { content = read(file) })
                guard let content else { row.unread += 1; continue }
                let mac = examine(content)
                if mac == nil { row.notOpened += 1 }
                if let shape = mac?.shape { shapes.append(shape) }
                var large: Data?
                let time = clock.measure { large = enlarge(content) }
                let drawn = large.flatMap(examine)
                if let drawn { row.drawing.append(time) } else { row.withoutPicture += 1 }
                if let longest = drawn?.longest { row.longest.append(longest) }
                row.facts[.date, default: .init()].add(details.captured, mac?.captured) { $0.prefix(19) == $1.prefix(19) }
                row.facts[.camera, default: .init()].add(file.camera, mac?.camera) { $0.localizedCaseInsensitiveContains($1) }
                row.facts[.lens, default: .init()].add(file.lens, mac?.lens) { $0 == $1 }
                row.facts[.place, default: .init()].add(place, mac?.place) { abs($0.x - $1.x) < 0.0005 && abs($0.y - $1.y) < 0.0005 }
                // Also where macOS cannot open the file, because that is when it matters most.
                if let asset = editable.first(where: { $0.name == file.name }) { row.editable.append((asset, photo.capture, mac?.shape ?? drawn?.shape)) }
            }
            // What the grid shows is one picture for all files, so it is judged once.
            if let shown = thumbnail.flatMap(examine)?.shape {
                if shapes.isEmpty { unjudged += details.isVideo ? 0 : 1 } else if !shapes.contains(shown) { wrong += 1 }
            }
        }
        var lines = ["\(counted(photos, "photo or video", "photos and videos")). \(counted(pairs, "pair")) of RAW and JPEG. "
            + "\(counted(live, "Live Photo")), and \(still) without its motion.",
            "Small pictures: \(thumbnails) of \(photos), all of them \(Self.seconds(picturesAfter)) after the start. "
            + "Large pictures: \(previews). In the grid \(wrong) \(wrong == 1 ? "is" : "are") upright where the file is wide, or the other way round."
            + (unjudged == 0 ? "" : " NOT COMPARED, because macOS cannot open them: \(unjudged).")]
        if let scan = try folium.archiveReport().scan { lines += Self.notShown(scan) }
        for (type, row) in rows.sorted(by: { $0.key < $1.key }) { lines += Self.lines(type, row) }
        say(lines)
        guard let helper else { return say(["", "Edit: NOT TRIED, the developer was not built"]) }
        say(["", "Edit, tried with up to \(Self.mostDeveloped) files of each kind"])
        let darkroom = Darkroom(helper)
        for (type, row) in rows.sorted(by: { $0.key < $1.key }) where !row.editable.isEmpty {
            var row = row
            let some = Self.spread(row.editable.count, most: Self.mostDeveloped)
            for number in some {
                let one = row.editable[number]
                await develop(one.photo, of: one.capture, in: darkroom, expecting: one.shape, &row)
            }
            say([Self.developed(type, row, of: some.count)])
        }
        await darkroom.close()
    }

    /// Which of so many to take, from the first to the last, because neighbours are often alike.
    static func spread(_ count: Int, most: Int) -> [Int] {
        count <= most ? Array(0..<count) : (0..<most).map { $0 * (count - 1) / (most - 1) }
    }

    private func read(_ file: LibraryFile) -> Data? {
        guard let place = file.places.first else { return nil }
        let content = MovieContent(folium: folium, movie: Movie(path: place.path, size: file.size, card: nil))
        var whole = Data(capacity: Int(file.size))
        while UInt64(whole.count) < file.size {
            guard let part = content.read(at: UInt64(whole.count), count: Int(file.size) - whole.count), !part.isEmpty else { return nil }
            whole.append(part)
        }
        return whole
    }

    /// What the page Edit does when a photo is opened, and what finishing it takes.
    private func develop(_ file: EditablePhoto, of capture: Int64, in darkroom: Darkroom, expecting shape: SystemFacts.Shape?,
                         _ row: inout Row) async {
        do {
            guard case .read(let photo) = try folium.readToEdit(capture: capture, asset: file.asset) else {
                row.failures["not read", default: 0] += 1
                return
            }
            let start = ContinuousClock.now
            let end = Task { [patience] in
                try await Task.sleep(for: patience)
                await darkroom.close()
            }
            defer { end.cancel() }
            let picture: Developed
            do {
                try await darkroom.open(photo, isRaw: file.isRaw)
                picture = try await darkroom.finish(Adjustments())
            } catch where ContinuousClock.now - start >= patience {
                row.failures["NOT DONE after \(patience.components.seconds) seconds", default: 0] += 1
                return
            }
            row.developing.append(ContinuousClock.now - start)
            row.developed += 1
            if let shape, shape != .init(width: picture.width, height: picture.height) { row.turned += 1 }
        } catch let error as DarkroomError {
            row.failures[Self.kind(error), default: 0] += 1
        } catch {
            row.failures["not read", default: 0] += 1
        }
    }

    /// Files that are no photo of the library, and so in no line below. Only how many, because the rest names them.
    static func notShown(_ scan: ScanAccount) -> [String] {
        let counts = [("COULD NOT BE READ", scan.unreadable.count), ("NOT READ YET", Int(scan.unread)),
                      ("Left out, as libraries of other programs", scan.libraries.count),
                      ("Left out, because they are hidden or Folium does not know their type", Int(scan.other))]
        return counts.filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" }
    }

    /// Without the words of the engine, which could hold anything.
    static func kind(_ error: DarkroomError) -> String {
        switch error {
        case .stopped: "the developer stopped"
        case .interrupted: "interrupted"
        case .unreadable: "cannot be opened"
        case .unknownInstructions: "unknown instructions"
        case .notDeveloped: "not developed"
        case .needsOriginal: "needs the original"
        }
    }

    static func seconds(_ time: Duration) -> String {
        time.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)).locale(Locale(identifier: "en_US")))
    }

    static func times(_ times: [Duration]) -> String {
        guard let most = times.max() else { return "not measured" }
        return "\(seconds(times.sorted()[times.count / 2])) in the middle, \(seconds(most)) at most"
    }

    static func lines(_ type: String, _ row: Row) -> [String] {
        var lines = ["", "\(type) · \(counted(row.files, "file")), \(Int64(row.bytes / UInt64(max(row.files, 1)) / 1_000_000)) MB on average"]
        if row.unread > 0 { lines.append("  NOT READ: \(row.unread)") }
        if row.notOpened > 0 { lines.append("  macOS cannot open: \(row.notOpened)") }
        if row.withoutPicture > 0 { lines.append("  WITHOUT A LARGE PICTURE: \(row.withoutPicture)") }
        if row.tooLarge > 0 { lines.append("  NOT COMPARED, larger than 256 MB: \(row.tooLarge)") }
        if row.videos > 0 { lines.append("  Not compared, because they are videos: \(row.videos)") }
        guard row.reading.count > row.unread else { return lines }
        for fact in Fact.allCases {
            lines.append("  \(fact.title): \(row.facts[fact]?.words ?? Agreement.nothing)")
        }
        lines.append("  Reading: \(times(row.reading))")
        lines.append("  Large picture: \(times(row.drawing))" + (row.longest.min().map { ", \($0) pixels long at least" } ?? ""))
        return lines
    }

    static func developed(_ type: String, _ row: Row, of tried: Int) -> String {
        let failed = row.failures.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }
        return "  \(type), \(tried) of \(row.editable.count): "
            + (["\(row.developed) developed"] + failed + (row.turned > 0 ? ["\(row.turned) TURNED WRONGLY"] : [])).joined(separator: ", ")
            + (row.developing.isEmpty ? "" : ". Each took \(times(row.developing))")
    }
}
