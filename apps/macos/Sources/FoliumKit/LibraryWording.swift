import FoliumBindings
import Foundation

extension LibrarySection {
    public var title: String {
        switch self {
        case .all: "All photos"
        case .flagged: "Flagged"
        case .rejected: "Rejected"
        case .unrated: "Unrated"
        case .videos: "Videos"
        case .raw: "RAW files"
        case .lightbox: "Lightbox"
        case .notArchived: "Not archived"
        case .departed: "Deleted at source"
        }
    }
}

extension GridPhoto {
    /// "RAW", "RAW + JPG", "HEIC", or the length of a video.
    public var badge: String {
        if hasVideo && !hasRaw && !hasImage {
            guard let duration else { return "Video" }
            let seconds = Int(duration.rounded())
            return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
        }
        return [hasRaw ? "RAW" : nil, imageFormat].compactMap { $0 }.joined(separator: " + ")
    }

    /// "3 of 6" among photos in a row that look alike.
    public var seriesPlace: String? { series.map { "\($0.place) of \($0.of)" } }

    /// The name without its ending, as the tile shows it.
    public var stem: String { (name as NSString).deletingPathExtension }
}

extension DateMark {
    /// "Oct 8, 2025", "October 2025", "2025" or "No date".
    public func title(locale: Locale = .current) -> String {
        let parts = period.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard let year = parts.first else { return "No date" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(
            year: year, month: parts.count > 1 ? parts[1] : 1, day: parts.count > 2 ? parts[2] : 1))
        guard let date else { return period }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).year()
        if parts.count == 2 { style = style.month(.wide) }
        if parts.count == 3 { style = style.month(.abbreviated).day() }
        let day = date.formatted(style)
        return period.count > 10 ? "\(day), \(period.suffix(2)):00" : day
    }

    /// "Oct 11", "Oct", "2025" or "14:00", for the timeline.
    public func stamp(locale: Locale = .current) -> String {
        let parts = period.prefix(10).split(separator: "-").compactMap { Int($0) }
        if period.count > 10 { return "\(period.suffix(2)):00" }
        guard let year = parts.first else { return "No date" }
        guard parts.count > 1 else { return period }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(year: year, month: parts[1], day: parts.count > 2 ? parts[2] : 1))
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).month(.abbreviated)
        return date?.formatted(parts.count > 2 ? style.day() : style) ?? period
    }

    /// What a double click on the timeline shows of it.
    public var parts: String { period.count == 4 ? "months" : period.count == 7 ? "days" : "hours" }

    /// "6 photos · 1 video".
    public var contents: String {
        let photos = captures - videos
        var parts: [String] = []
        if photos > 0 { parts.append(counted(photos, "photo")) }
        if videos > 0 { parts.append(counted(videos, "video")) }
        return parts.joined(separator: " · ")
    }
}

extension LibraryFile {
    /// "23 mm · ƒ/8 · 1/250 s · ISO 400", with whatever the file states.
    public var settings: String? {
        func number(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
        }
        var parts: [String] = []
        if let focalLength { parts.append("\(number(focalLength)) mm") }
        if let aperture { parts.append("ƒ/\(number(aperture))") }
        if let exposure {
            parts.append(exposure < 0.3 ? "1/\(Int((1 / exposure).rounded())) s" : "\(number(exposure)) s")
        }
        if let iso { parts.append("ISO \(iso)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whether the archive holds this very file. Another file of the same photo
    /// never counts.
    public var archiveStatus: String {
        !archived ? "Not on the archive" : onlyCopy ? "Verified · only copy" : "Verified on the archive"
    }
}

extension LibraryFile {
    /// The same in a folder that Folium only reads, where a card or an archive has no part.
    public var warningInFolder: String? {
        guard let departed else { return nil }
        let day = Date(timeIntervalSince1970: TimeInterval(departed)).formatted(date: .abbreviated, time: .omitted)
        return places.contains { $0.state == .replaced }
            ? "Another program has changed the file since. Folium noticed on \(day), and has no whole copy of how it was."
            : "It was deleted in the folder. Folium noticed on \(day), and has no whole copy of this file."
    }

    /// Which card has to be kept for it, or that it is too late.
    public var warning: String? {
        if !archived && places.contains(where: { $0.state == .aside }) {
            return "Only in Duplicates. Take it out before you clean that folder. Archive status says how."
        }
        if let departed {
            let day = Date(timeIntervalSince1970: TimeInterval(departed)).formatted(date: .abbreviated, time: .omitted)
            return places.contains { $0.state == .replaced }
                ? "Its source has a newer version. Folium noticed on \(day), before this one was archived, and has no whole copy of it."
                : "It was deleted at its source before it was archived. Folium noticed on \(day), and has no whole copy of this file."
        }
        // It was deleted, and there is a reason to think that it is not lost.
        if !archived && places.contains(where: { $0.state == .deleted || $0.state == .replaced })
            && !places.contains(where: { [.seen, .inProgress, .missing, .unchecked].contains($0.state) }) {
            return places.contains { $0.state == .unusable }
                ? "No source has it any more. Keep the unfinished or damaged copy on the archive: it may be all that is left."
                : "No source has it any more. It stays in view because Folium is not sure that it is gone."
        }
        guard needsItsCard else { return nil }
        let cards = places.filter { !$0.onArchive && !$0.lasting }
        func names(_ places: [FilePlace]) -> String {
            var names: [String] = []
            for place in places where !names.contains(place.storage) { names.append(place.storage) }
            return names.joined(separator: " or ")
        }
        let there = cards.filter { $0.state == .seen }
        return there.isEmpty ? "Not archived. It was not on \(names(cards)) when that was last read."
            : "Not archived yet. Keep \(names(there))."
    }
}

extension [FilePlace] {
    /// The places of one file that say how safe it is. Beside a good copy on the archive, one in
    /// the folder for duplicates or one that was not finished is not worth a word.
    public var telling: [FilePlace] {
        contains { $0.onArchive && $0.state == .verified }
            ? filter { $0.state != .aside && $0.state != .unusable } : self
    }
}

extension LibraryDetails {
    /// What the files that are left do not say: that another one was deleted.
    public var deleted: String? {
        let gone = files.filter { file in file.departed != nil && !file.places.contains { $0.state == .replaced } }
        guard let first = gone.first, files.contains(where: { $0.departed == nil }) else { return nil }
        return gone.count == 1 ? "\(first.name) was deleted at its source."
            : "\(gone.count) of its files were deleted at their source."
    }
}

extension GridPhoto {
    /// Whether a verified copy is on the drive and another place has every file as well.
    public var isSafe: Bool { archived && !single }

    /// What the list says about its copies.
    public var copies: String {
        switch loss {
        case .gone: "Gone"
        case .replaced: "Replaced"
        case .inPart, .replacedInPart, nil: !archived ? "Not yet" : single ? "Only copy" : "Verified"
        }
    }

    /// What it says among the photos that lost a file: why it is there.
    public var fate: String {
        switch loss {
        case .inPart: "Partly gone"
        case .replacedInPart: "Replaced"
        default: copies
        }
    }
}

extension SourceGap {
    /// The archive counts such a file itself.
    public var isStoppedFile: Bool {
        if case .stopped = self { true } else { false }
    }
}

extension PlaceState {
    public var explanation: String {
        switch self {
        case .seen: "Seen"
        case .verified: "Verified"
        case .inProgress: "Being copied"
        case .unusable: "Unfinished or damaged copy, kept"
        case .missing: "Not found at the last look"
        case .unchecked: "To be read again before it counts"
        case .aside: "In Duplicates"
        case .gone: "No longer there"
        case .deleted: "Deleted there"
        case .replaced: "Replaced there"
        }
    }
}

extension ScanOutcome {
    /// Says what the photographer might not expect. A finished scan speaks for itself.
    public var explanation: String? {
        switch self {
        case .finished: nil
        case .looksEmpty: "The archive looks empty. Nothing was changed. Check that the right drive is connected."
        case .noArchive: "The archive drive is not connected. What was read stays known."
        case .wrongDrive: "This is not your archive drive. It was not read."
        case .failed: "The archive could not be read. What was read stays known."
        case .moving: "Files are moving on the drive. Scan it when they have moved."
        }
    }
}

extension ArchiveReport {
    /// "112 of 113 files in the catalog verified on the archive". Files that wait at a source
    /// are not in the catalog yet.
    public var known: String {
        files == 0 ? (departed > 0 ? "No files are left in the catalog" : "No files in the catalog yet")
            : departed > 0 ? "\(verified.formatted()) of \(counted(Int(files), "file")) that \(files == 1 ? "is" : "are") left verified on the archive"
            : "\(verified.formatted()) of \(counted(Int(files), "file")) in the catalog verified on the archive"
    }

    /// When the drive was last listed to its end, and whether all of it is known.
    public func scanned(isReading: Bool = false, locale: Locale = .current) -> String? {
        guard let scan, let ended = scan.finished else { return nil }
        let day = Date(timeIntervalSince1970: TimeInterval(ended))
            .formatted(.dateTime.month(.abbreviated).day().year().locale(locale))
        let files = "\(counted(Int(scan.unread), "file")) on it"
        let known = scan.libraries.isEmpty ? "This includes files that are only on the drive."
            : "This includes files that are only on the drive, but none in \(counted(scan.libraries.count, "library of another program", "libraries of other programs"))."
        return "Last look · \(day). " + (
            scan.unread == 0 ? known
                : isReading ? "Folium is reading what is on it. \(counted(Int(scan.unread), "file")) to go."
                : connected ? "\(files) \(scan.unread == 1 ? "has" : "have") not been read yet."
                : "\(files) \(scan.unread == 1 ? "has" : "have") not been read yet. Folium goes on when the drive is back.")
    }

    /// What "Verified" means for the files that Folium knows only from the drive.
    public static func verified(found: UInt64) -> String {
        found == 0 ? "Read back and matched"
            : "Read back and matched. \(counted(Int(found), "file is", "files are")) known only from the drive, with nothing to match"
    }

    /// Files that do not get to the archive by themselves.
    public var trouble: UInt64 { missing + attention }

    /// Files that get to the archive, or count again, by themselves.
    public var underway: UInt64 { queued + unchecked }

    /// "30 verified · 13 queued". Queued files wait for the drive, for their card or for their
    /// source. What needs the photographer goes before what comes by itself.
    public var queue: String {
        if trouble > 0 { return "\(verified) verified · \(trouble) \(trouble == 1 ? "needs" : "need") attention" }
        if queued > 0 { return "\(verified) verified · \(queued) queued" }
        return unchecked == 0 ? "\(verified) verified" : "\(verified) verified · \(unchecked) to check"
    }

    /// What to say where no photo lacks a copy. Files that have not come from their card or
    /// source yet have no photo to show.
    public var nothingListed: (title: String, detail: String) {
        let waiting = underway + trouble
        guard waiting > 0 else {
            let files = departed + deletedUnread > 0 ? "Every file that was not deleted at its source" : "Every file Folium knows about"
            return ("Nothing is missing", "\(files) has a verified copy on the archive.")
        }
        return ("Files are still waiting",
                "\(counted(Int(waiting), "file")) \(waiting == 1 ? "has" : "have") no verified copy on the archive yet, and no photo to show here. Archive status says where they are.")
    }

    /// What was deleted at a source and is nowhere else, for its line. Nil if there is nothing.
    public var gone: (detail: String, count: String)? {
        guard departed > 0 else {
            return deletedUnread == 0 ? nil : ("Deleted or moved before Folium could read them", counted(Int(deletedUnread), "file"))
        }
        var parts: [String] = []
        let lost = departed - departedInPart - replaced
        if lost > 0 { parts.append("\(lost) \(lost == 1 ? "has" : "have") no file left") }
        if departedInPart > 0 { parts.append("\(departedInPart) still \(departedInPart == 1 ? "has" : "have") another file") }
        if replaced > 0 { parts.append("\(replaced) \(replaced == 1 ? "has" : "have") a newer version") }
        if deletedUnread > 0 {
            parts.append("\(counted(Int(deletedUnread), "more file was", "more files were")) deleted or moved before Folium could read \(deletedUnread == 1 ? "it" : "them")")
        }
        return (parts.joined(separator: ". "), counted(Int(departed), "photo"))
    }

    /// All of it, for a tooltip and for VoiceOver.
    public var account: String {
        var parts = ["\(counted(Int(verified), "file")) verified"]
        if queued > 0 { parts.append("\(queued) queued") }
        if unchecked > 0 { parts.append("\(unchecked) to be read again") }
        if missing > 0 { parts.append("\(missing) not found on the drive") }
        if attention > 0 { parts.append("\(attention) stopped") }
        return parts.joined(separator: ", ")
    }

    /// How much of everything that is known has reached the archive.
    public var share: Double {
        let all = verified + underway + trouble
        return all == 0 ? 0 : Double(verified) / Double(all)
    }

    /// What the scans have not established.
    public var gaps: [String] {
        guard let scan else { return ["Folium has not looked at this drive yet."] }
        var gaps: [String] = []
        if scan.interrupted { gaps.append("The latest look at the drive did not finish.") }
        if scan.missing > 0 { gaps.append("\(counted(Int(scan.missing), "known copy", "known copies")) not found.") }
        if !scan.unreadable.isEmpty {
            let named = Array(scan.unreadable.prefix(3))
            let more = scan.unreadable.count - named.count
            let all = named + (more > 0 ? ["\(more) more"] : [])
            gaps.append("Could not be read: \(all.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).")
        }
        return gaps
    }

    /// What happened on the drive that nobody asked about.
    public var remarks: [String] {
        var remarks: [String] = []
        if companions > 0 {
            remarks.append("\(counted(Int(companions), "companion file")), such as settings of other programs and voice notes, \(companions == 1 ? "is" : "are") in the catalog and not shown as \(companions == 1 ? "a photo" : "photos"). The filter Format finds \(companions == 1 ? "it" : "them").")
        }
        guard let scan else { return remarks }
        if scan.restored > 0 {
            remarks.append("\(counted(Int(scan.restored), "file")) that had gone from the drive \(scan.restored == 1 ? "was" : "were") copied to it again within the last 30 days.")
        }
        if !scan.libraries.isEmpty {
            let all = scan.libraries.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
            remarks.append("\(counted(scan.libraries.count, "photo library of another program is", "photo libraries of other programs are")) left out: \(all). Photos that are only in there are not in Folium.")
        }
        if scan.other > 0 {
            remarks.append("\(counted(Int(scan.other), "other file")) on it \(scan.other == 1 ? "is" : "are") hidden or of an unknown type, and left out.")
        }
        return remarks
    }
}

public func counted(_ count: Int, _ one: String, _ many: String) -> String {
    "\(count) \(count == 1 ? one : many)"
}

extension LibraryScope {
    /// What the header calls it. An album's name is not known here.
    public var title: String? {
        switch self {
        case .section(let section): section.title
        case .source(_, let label): label
        case .archive(let name): name
        case .folder(let period): DateMark(period: period, index: 0, captures: 0, videos: 0).title()
        case .rule(_, let name): name
        case .shoot(_, let card): "Import from \(card)"
        case .album: nil
        }
    }
}

extension LibraryOrder {
    public static let all: [LibraryOrder] = [.added, .newest, .oldest, .rating, .name, .safety]

    public var title: String {
        switch self {
        case .added: "Date added"
        case .newest: "Newest first"
        case .oldest: "Oldest first"
        case .rating: "Highest rated"
        case .name: "File name"
        case .safety: "Archive status"
        }
    }
}

extension GridFilters {
    /// What each filter in effect is called.
    public var chips: [(name: String, off: @Sendable (inout GridFilters) -> Void)] {
        var chips: [(String, @Sendable (inout GridFilters) -> Void)] = []
        if let format { chips.append((format.rawValue, { $0.format = nil })) }
        if let camera { chips.append((camera, { $0.camera = nil })) }
        if let stars { chips.append((stars == 5 ? "5★" : "\(stars)★ & up", { $0.stars = nil })) }
        if leavesRejectedOut { chips.append(("Rejected left out", { $0.leavesRejectedOut = false })) }
        if let archive { chips.append((archive.rawValue, { $0.archive = nil })) }
        if let period {
            let title = DateMark(period: period, index: 0, captures: 0, videos: 0).title()
            chips.append((title, { $0.period = nil }))
        }
        for finding in findings {
            let more = finding.page == .places && includesNearInTime ? " + nearby" : ""
            chips.append((finding.title + more, { $0.choose(nil, on: finding.page) }))
        }
        return chips
    }
}

extension LibraryModel {
    /// "Aug 17 – Oct 11, 2025", from the first to the last photo with a date.
    public var span: String? {
        let dated = marks.filter { !$0.period.isEmpty }
        guard let one = dated.first, let other = dated.last else { return nil }
        let (last, first) = one.period >= other.period ? (one, other) : (other, one)
        // One day is told apart by its hours, and is still one day.
        if first.period.count > 10 { return DateMark(period: String(first.period.prefix(10)), index: 0, captures: 0, videos: 0).title() }
        if first == last { return first.title() }
        let sameYear = first.period.prefix(4) == last.period.prefix(4) && first.period.count == 10
        return "\(sameYear ? first.stamp() : first.title()) – \(last.title())"
    }
}
