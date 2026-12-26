import FoliumBindings
import Foundation
import Observation

/// The photos of a card, to choose from before anything is imported. It looks into files while
/// it is open and keeps nothing.
@MainActor
@Observable
public final class PickerModel {
    /// One photo or video. A RAW and the JPEG or HEIF with its name in the same folder are one.
    public struct Tile: Identifiable, Equatable, Sendable {
        /// The files, a RAW first.
        public let files: [PickerItem]
        /// When it was taken. `nil` if no file says so.
        public fileprivate(set) var captured: String?

        public var id: String { files[0].name }
        public var isVideo: Bool { files[0].kind == .video }
        public var title: String { ((id as NSString).lastPathComponent as NSString).deletingPathExtension }
        /// "RAW + JPG" or "MOV".
        public var formats: String {
            files.map { $0.kind == .raw ? "RAW" : ($0.name as NSString).pathExtension.uppercased() }
                .joined(separator: " + ")
        }
        /// "2026-12-24", or nothing.
        fileprivate var day: String { String((captured ?? "").prefix(10)) }
    }

    /// The photos of one day, or those without a date.
    public struct Day: Identifiable, Equatable, Sendable {
        public let id: String
        /// Where its photos are among all of them.
        public let places: Range<Int>

        public func rows(_ columns: Int) -> [Range<Int>] {
            stride(from: places.lowerBound, to: places.upperBound, by: columns)
                .map { $0..<min($0 + columns, places.upperBound) }
        }
    }

    public let mount: String
    public let label: String
    /// Every file on the card, as the card lists them.
    public let files: [PickerItem]
    /// The photos and videos whose date was looked up, the latest first.
    public private(set) var tiles: [Tile] = []
    public private(set) var days: [Day] = []
    /// The files that are no photos and no videos, by name.
    public let others: [PickerItem]
    /// How many photos and videos there are, with those whose date is still being read.
    public let count: Int
    public private(set) var pictures: [String: Data] = [:]
    /// The names of the chosen files.
    public var selection: Set<String> = []
    /// Where the keyboard is: the place of a photo, or behind the last one that of another file.
    public private(set) var lead: Int?

    private let folium: Folium
    private let shrink: @Sendable (Data) -> Data?
    private let poster: Poster
    /// The last photo that was clicked, from where Shift goes on.
    private var anchor: String?
    /// How often each photo is on the screen. While the days fill, a photo can be at its new place
    /// before it has left the old one.
    private var visible: [String: Int] = [:]
    private var withoutPicture: Set<String> = []
    private var reading: Task<Void, Never>?
    private var picturing: Task<Void, Never>?
    private let byStem: [String: [String]]
    /// Pictures are kept for this many photos, so that a large card does not fill the memory.
    private static let picturesHeld = 1000

    init(folium: Folium, mount: String, label: String, files: [PickerItem],
         shrink: @escaping @Sendable (Data) -> Data?, poster: @escaping Poster) {
        (self.folium, self.mount, self.label, self.files) = (folium, mount, label, files)
        (self.shrink, self.poster) = (shrink, poster)
        others = files.filter { $0.kind == .other }.sorted { Self.isBefore($0.name, $1.name) }
        byStem = Dictionary(grouping: files.map(\.name), by: Self.stem)
        let stills = files.filter { $0.kind == .raw || $0.kind == .image }
        let found = Dictionary(grouping: stills) { Self.stem($0.name) }.values
            .map { Tile(files: $0.sorted { ($0.kind == .raw ? 0 : 1, $0.name) < ($1.kind == .raw ? 0 : 1, $1.name) }) }
            + files.filter { $0.kind == .video }.map { Tile(files: [$0]) }
        count = found.count
        var known: [Tile] = [], unknown: [Tile] = []
        for var tile in found {
            tile.captured = tile.files.lazy.compactMap(\.captured).first
            if tile.captured == nil { unknown.append(tile) } else { known.append(tile) }
        }
        arrange(known)
        // Cameras count upwards, so the latest day fills first and hardly anything moves later.
        readDates(of: unknown.sorted { Self.isBefore($1.id, $0.id) })
    }

    private static func stem(_ name: String) -> String { (name as NSString).deletingPathExtension.uppercased() }
    private static func isBefore(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    // MARK: Days

    /// Whether some photos are not shown yet, because nobody knows their day.
    public var isReading: Bool { tiles.count < count }

    private func arrange(_ more: [Tile]) {
        guard !more.isEmpty else { return }
        let leading = lead.flatMap(name)
        tiles = (tiles + more).sorted {
            let (a, b) = ($0.captured ?? "", $1.captured ?? "")
            return a == b ? Self.isBefore($1.id, $0.id) : a > b
        }
        days = []
        var start = 0
        while start < tiles.count {
            let day = tiles[start].day
            let end = tiles[start...].firstIndex { $0.day != day } ?? tiles.count
            days.append(Day(id: day, places: start..<end))
            start = end
        }
        lead = leading.flatMap(place)
    }

    private func readDates(of unknown: [Tile]) {
        guard !unknown.isEmpty else { return }
        let (folium, mount) = (folium, mount)
        reading = Task { [weak self] in
            var rest = unknown[...]
            while !rest.isEmpty {
                let part = rest
                let (read, isGone) = await Task.detached { () -> ([Tile], Bool) in
                    var read: [Tile] = []
                    let start = ContinuousClock.now
                    for var tile in part {
                        for file in tile.files where tile.captured == nil {
                            do {
                                tile.captured = try folium.pickerDate(mount: mount, name: file.name)
                            } catch {
                                return (read, true)
                            }
                        }
                        read.append(tile)
                        if ContinuousClock.now - start > .milliseconds(200) { break }
                    }
                    return (read, false)
                }.value
                // The picker closed or the card left. Whoever has it open learns that otherwise.
                guard !isGone, !Task.isCancelled, let self else { return }
                arrange(read)
                rest = rest.dropFirst(read.count)
            }
        }
    }

    /// Waits until all days are known and every picture on the screen is made.
    public func settle() async {
        await reading?.value
        await picturing?.value
    }

    // MARK: Pictures

    public func appear(_ id: String) {
        visible[id, default: 0] += 1
        makePictures()
    }

    public func disappear(_ id: String) { visible[id] = visible[id].flatMap { $0 > 1 ? $0 - 1 : nil } }

    /// How many photos on the screen still wait for their picture.
    public var picturesMissing: Int { tiles.count { visible[$0.id] != nil && isWaiting($0) } }

    /// Whether the photo at a place has no picture, although it could have one.
    public func isWaiting(_ place: Int) -> Bool { tiles.indices.contains(place) && isWaiting(tiles[place]) }

    private func isWaiting(_ tile: Tile) -> Bool { pictures[tile.id] == nil && !withoutPicture.contains(tile.id) }

    private func makePictures() {
        guard picturing == nil else { return }
        let (folium, mount, shrink, poster) = (folium, mount, shrink, poster)
        picturing = Task { [weak self] in
            while !Task.isCancelled, let tile = self?.nextWithoutPicture {
                let made = await Task.detached { await Self.picture(of: tile, on: mount, folium, shrink, poster) }.value
                guard let self, !Task.isCancelled else { return }
                if let made { pictures[tile.id] = made } else { withoutPicture.insert(tile.id) }
                if pictures.count > Self.picturesHeld { pictures = pictures.filter { visible[$0.key] != nil } }
            }
            self?.picturing = nil
        }
    }

    private var nextWithoutPicture: Tile? { tiles.first { visible[$0.id] != nil && isWaiting($0) } }

    private nonisolated static func picture(of tile: Tile, on mount: String, _ folium: Folium,
                                            _ shrink: @Sendable (Data) -> Data?, _ poster: Poster) async -> Data? {
        for file in tile.files {
            switch try? folium.pickerImage(mount: mount, item: file) {
            case .image(let image): if let small = shrink(image) { return small }
            case .video(let movie): return await poster(movie, MovieContent(folium: folium, movie: movie))
            case .nothing: break
            case nil: return nil
            }
        }
        return nil
    }

    // MARK: Choosing

    /// The photos, and behind them the other files.
    private var end: Int { tiles.count + others.count }

    private func names(at place: Int) -> [String] {
        place < tiles.count ? tiles[place].files.map(\.name) : [others[place - tiles.count].name]
    }

    private func name(at place: Int) -> String? { place < end ? names(at: place)[0] : nil }

    private func place(of name: String) -> Int? {
        tiles.firstIndex { $0.id == name } ?? others.firstIndex { $0.name == name }.map { $0 + tiles.count }
    }

    public func isChosen(_ place: Int) -> Bool { names(at: place).contains(where: selection.contains) }

    /// Chooses what is at a place, or takes it back.
    public func toggle(_ place: Int) {
        guard place < end else { return }
        anchor = name(at: place)
        set([place], !isChosen(place))
    }

    /// Chooses everything from the last click to here.
    public func extend(to place: Int) {
        guard let from = anchor.flatMap(self.place) else { return toggle(place) }
        anchor = name(at: place)
        set(min(from, place)...max(from, place), true)
    }

    public func isChosen(_ day: Day) -> Bool { day.places.allSatisfy(isChosen) }

    public func toggle(_ day: Day) { set(day.places, !isChosen(day)) }

    /// Chooses all photos and videos, or none if they all are. Waits until all are shown.
    public func toggleAll() {
        guard !isReading else { return }
        set(tiles.indices, !tiles.indices.allSatisfy(isChosen))
    }

    private func set(_ places: some Sequence<Int>, _ isChosen: Bool) {
        let names = places.flatMap(names)
        if isChosen { selection.formUnion(names) } else { selection.subtract(names) }
    }

    /// Files that share a name with a chosen file and are not chosen, such as the settings of a
    /// RAW. Shown, never added without a click.
    public var missingCompanions: [String] {
        Set(selection.map(Self.stem)).flatMap { byStem[$0] ?? [] }.filter { !selection.contains($0) }.sorted()
    }

    public func addCompanions() { selection.formUnion(missingCompanions) }

    // MARK: Keyboard

    public enum Step: Sendable { case left, right, up, down, first, last }

    /// Moves the mark of the keyboard. A day starts a new row, and each other file has its own.
    public func move(_ step: Step, columns: Int) {
        guard end > 0 else { return }
        guard let lead else { return self.lead = step == .last ? end - 1 : 0 }
        switch step {
        case .left: self.lead = max(lead - 1, 0)
        case .right: self.lead = min(lead + 1, end - 1)
        case .first: self.lead = 0
        case .last: self.lead = end - 1
        case .up, .down:
            let rows = days.flatMap { $0.rows(columns) } + (tiles.count..<end).map { $0..<$0 + 1 }
            guard let row = rows.firstIndex(where: { $0.contains(lead) }) else { return }
            let next = step == .up ? row - 1 : row + 1
            guard rows.indices.contains(next) else { return }
            self.lead = min(rows[next].lowerBound + lead - rows[row].lowerBound, rows[next].upperBound - 1)
        }
    }

    /// The first place in the row of another place.
    public func row(of place: Int, columns: Int) -> Int {
        guard let day = days.first(where: { $0.places.contains(place) }) else { return place }
        return place - (place - day.places.lowerBound) % columns
    }

    public func toggleLead() { if let lead { toggle(lead) } }

    // MARK: Words

    /// "Import 2 photos (4 files)". It counts what is chosen.
    public var importTitle: String {
        guard !selection.isEmpty else { return "Import selected" }
        let chosen = tiles.filter { $0.files.contains { selection.contains($0.name) } }
        let files = counted(selection.count, "file")
        let videos = chosen.count(where: \.isVideo)
        guard !chosen.isEmpty else { return "Import \(files)" }
        let what = videos == 0 ? counted(chosen.count, "photo") : videos == chosen.count ? counted(videos, "video")
            : "\(chosen.count) photos and videos"
        return "Import \(what) (\(files))"
    }

    public func title(of day: Day, locale: Locale = .current) -> String {
        DateMark(period: day.id, index: 0, captures: 0, videos: 0).title(locale: locale)
    }

    /// "13 photos and videos".
    public var contents: String {
        tiles.contains(where: \.isVideo) || isReading ? "\(count) photos and videos" : counted(count, "photo")
    }

    func close() {
        reading?.cancel()
        picturing?.cancel()
        folium.closePicker(mount: mount)
    }
}
