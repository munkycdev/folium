import FoliumBindings

extension ImportSummary {
    /// Whether another try could help. A file that changed on the card or has an
    /// unusable name needs a new choice instead.
    public var canTryAgain: Bool {
        problems.contains { ![.sourceChanged, .unusableName].contains($0.problem) }
    }

    /// "134 photos · 3 videos". A RAW and JPEG with one name count as one photo.
    public var shoot: String {
        let photos = Int(pairs + singlePhotos)
        var parts: [String] = []
        if photos > 0 { parts.append(counted(photos, "photo")) }
        if videos > 0 { parts.append(counted(Int(videos), "video")) }
        return parts.isEmpty ? counted(Int(files), "file") : parts.joined(separator: " · ")
    }

    /// The account of the copies. It speaks for this card and nothing else.
    public var account: String {
        // Until everything is verified, "copied" would leave out copies that failed.
        guard complete else { return "\(verified) of \(counted(Int(files), "file")) verified on the archive." }
        return "\(counted(Int(copied), "file")) copied, \(alreadyArchived) already on the archive."
            + (files == 1 ? " It is verified." : " All \(files) files verified.")
    }

    /// Facts that would otherwise be easy to miss.
    public var notes: [String] {
        var notes: [String] = []
        if undated > 0 {
            notes.append("\(counted(Int(undated), "file")) without a capture date, kept under Undated.")
        }
        if !unrecognised.isEmpty {
            notes.append("\(counted(unrecognised.count, "file")) of an unknown type left on the card.")
        }
        return notes
    }
}

extension NeededCard {
    /// Which card has to be kept, or that it is too late. One of several is enough.
    public var warning: String {
        let (count, label) = (photos + videos + others, cards.joined(separator: " or "))
        return there ? "Not archived yet: \(what). Keep \(label)."
            : "\(what) \(count == 1 ? "is" : "are") not archived, and \(count == 1 ? "was" : "were") not on \(label) when \(cards.count == 1 ? "it was" : "they were") last read."
    }

    /// "12 photos and videos", or "3 photos and 1 other file".
    private var what: String {
        let seen = photos + videos
        let named = videos == 0 ? counted(Int(photos), "photo") : photos == 0 ? counted(Int(videos), "video")
            : "\(seen) photos and videos"
        guard others > 0 else { return named }
        return seen == 0 ? counted(Int(others), "file") : "\(named) and \(counted(Int(others), "other file"))"
    }
}

extension Problem {
    public var explanation: String {
        switch self {
        case .checksumMismatch: "The archive returned different data. The copy is kept and not counted."
        case .sourceChanged: "The file on the card is not the one you approved. Import new takes it as it is now."
        case .sourceMissing: "The file is no longer on the card."
        case .sourceUnreadable: "The card could not be read."
        case .archiveFailed: "The archive reported an error."
        case .unusableName: "The archive cannot store this file name."
        }
    }
}

extension Inspection {
    public var explanation: String? {
        switch self {
        case .nothing: nil
        case .listing: "Folium is looking at what the drive holds. Copying begins after that."
        case .checking: "Folium is reading files on the drive that have moved or changed."
        }
    }
}

extension Waiting {
    public var explanation: String {
        switch self {
        case .nothing: ""
        case .archive: "Connect the archive drive to continue."
        case .wrongDrive: "This is not your archive drive. Nothing will be written to it."
        case .space: "The archive is full. Nothing was removed."
        case .looksEmpty:
            "The drive shows no files, although it held some before. It may be damaged, or not be there at all. Folium writes nothing to it."
        case .cannotList:
            "The drive is connected, but it does not say which files it holds. Folium writes nothing to it."
        case .manyGone(let files):
            "\(counted(Int(files), "file")) that Folium knows \(files == 1 ? "is" : "are") gone from the drive, or not what they were. If it is damaged, new copies could destroy what can still be rescued. Folium writes nothing to it until you go on."
        case .closed(let places):
            "\(counted(Int(places), "place")) on the drive cannot be opened. Photos in there may be copied a second time. Folium writes nothing to the drive until you go on."
        }
    }

    /// Whether only the photographer can end it, by looking at the drive and going on.
    public var isQuestion: Bool {
        switch self {
        case .looksEmpty, .cannotList, .manyGone, .closed: true
        case .nothing, .archive, .wrongDrive, .space: false
        }
    }

    /// What the button beside a question says. A drive that shows nothing is never written to.
    public var answer: String {
        switch self {
        case .looksEmpty, .cannotList: "Look again"
        default: "Go on"
        }
    }
}

extension Error {
    /// What went wrong, as a sentence for the photographer. The description that comes with
    /// an error of the engine is code.
    public var sentence: String {
        let message: String
        switch self as? FoliumError {
        case .Refused(let said), .Damaged(let said): message = said
        case nil: return localizedDescription
        }
        // The engine says which part of it refused. That helps nobody here.
        let text = message.hasPrefix("catalog: ") ? String(message.dropFirst(9)) : message
        let ended = text.last.map { ".!?".contains($0) } ?? true ? text : text + "."
        return ended.prefix(1).uppercased() + ended.dropFirst()
    }
}

public func counted(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}
