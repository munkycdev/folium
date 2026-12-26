import FoliumBindings
import Foundation

extension LibrarySection {
    public var title: String {
        switch self {
        case .all: "All Photos"
        case .raw: "RAW Files"
        case .videos: "Videos"
        case .notArchived: "Not Archived"
        }
    }
}

extension GridPhoto {
    /// "RAW", "RAW + JPG", "HEIC" or "Video".
    public var badge: String {
        let type = (name as NSString).pathExtension.uppercased()
        if hasVideo && !hasRaw && !hasImage { return "Video" }
        if hasRaw && hasImage { return "RAW + JPG" }
        return hasRaw ? "RAW" : type == "JPEG" ? "JPG" : type
    }
}

extension DateMark {
    /// "Oct 8, 2025", "October 2025", "2025" or "No date".
    public func title(locale: Locale = .current) -> String {
        let parts = period.split(separator: "-").compactMap { Int($0) }
        guard let year = parts.first else { return "No date" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(
            year: year, month: parts.count > 1 ? parts[1] : 1, day: parts.count > 2 ? parts[2] : 1))
        guard let date else { return period }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).year()
        if parts.count == 2 { style = style.month(.wide) }
        if parts.count == 3 { style = style.month(.abbreviated).day() }
        return date.formatted(style)
    }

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
        archived ? "Verified on the archive" : "Not on the archive"
    }
}

extension PlaceState {
    public var explanation: String {
        switch self {
        case .seen: "Seen"
        case .verified: "Verified"
        case .inProgress: "Being copied"
        case .unusable: "Unfinished or damaged copy, kept"
        case .missing: "Not found in the last scan"
        case .gone: "No longer there"
        }
    }
}

extension ScanOutcome {
    /// Says what the photographer might not expect. A finished scan speaks for itself.
    public var explanation: String? {
        switch self {
        case .finished: nil
        case .looksEmpty: "The archive looks empty. Nothing was changed. Check that the right drive is connected."
        case .noArchive: "The archive drive is not connected. The scan continues when it returns."
        case .wrongDrive: "This is not your archive drive. It was not read."
        case .failed: "The archive could not be read. The scan can be continued."
        }
    }
}

extension ArchiveReport {
    /// "112 of 113 files verified". It speaks for files Folium knows about.
    public var coverage: String {
        files == 0 ? "No files yet" : "\(verified) of \(counted(Int(files), "file")) verified"
    }

    /// What the scans have not established.
    public var gaps: [String] {
        guard let scan else { return ["This drive has not been scanned."] }
        var gaps: [String] = []
        if scan.finished == nil { gaps.append("The last scan did not finish.") }
        if scan.missing > 0 { gaps.append("\(counted(Int(scan.missing), "known copy", "known copies")) not found.") }
        if !scan.unreadable.isEmpty {
            gaps.append("\(counted(scan.unreadable.count, "item")) could not be read.")
        }
        return gaps
    }
}

public func counted(_ count: Int, _ one: String, _ many: String) -> String {
    "\(count) \(count == 1 ? one : many)"
}
