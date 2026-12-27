import FoliumBindings
import Foundation

extension SourceReport {
    /// How current the listing is. Reaching the source and having read all of it
    /// are different things.
    public func status(now: Date = .now) -> String {
        if !connected { return "Not followed any more" }
        if let failure { return "Cannot be used now: \(failure)" }
        if listing { return "Still being listed" }
        guard let checkedAt else { return "Not checked yet" }
        let checked = Date(timeIntervalSince1970: TimeInterval(checkedAt))
        if now.timeIntervalSince(checked) < 60 { return "Checked just now" }
        return "Checked \(checked.formatted(.relative(presentation: .numeric)))"
    }

    /// "19 of 20 files verified on the archive". It speaks for files Folium knows.
    public var coverage: String {
        files == 0 ? "No files known" : "\(verified) of \(counted(Int(files), "file")) verified on the archive"
    }

    /// What the numbers above cannot show.
    public var limits: [String] {
        var limits: [String] = []
        if listing { limits.append("Its list has not been read to the end. There may be more files.") }
        if waiting > 0 { limits.append("\(counted(Int(waiting), "file")) waiting to be copied.") }
        if gone > 0 {
            limits.append("\(counted(Int(gone), "file")) no longer there. The archive keeps what it has."
                + (listsEverything ? " Photos that Folium had read and that are nowhere else are listed under Deleted at source." : ""))
        }
        if !listsEverything {
            limits.append("Shows only what was exported or selected. Anything else has not been checked.")
        }
        return limits
    }

    /// Whether trying again could help.
    public var canRetry: Bool {
        gaps.contains { if case .stopped(_, let problem) = $0 { problem != .unusableName } else { false } }
    }
}

extension SourceGap {
    public var explanation: String {
        switch self {
        case .motionMissing(let name):
            "\(name) is a Live Photo, and its motion is missing."
        case .partsMissing(let delivery, let parts, let of):
            "\(delivery) is missing \(parts.count == 1 ? "part" : "parts") "
                + "\(parts.map(String.init).formatted(.list(type: .and))) of \(of)."
        case .originalWithheld(let name, let reason):
            "\(name) has no original here: \(reason)."
        case .typesUnknown(let names):
            "\(counted(names.count, "file")) \(names.count == 1 ? "was" : "were") not copied, because Folium does not "
                + "know the type: \(Self.few(names))."
        case .stopped(let name, let problem):
            "\(name): \(Self.reason(problem))"
        }
    }

    private static func few(_ names: [String]) -> String {
        let shown = names.count > 4 ? names.prefix(3) + ["\(names.count - 3) more"] : names
        return shown.formatted(.list(type: .and))
    }

    private static func reason(_ problem: Problem) -> String {
        switch problem {
        case .checksumMismatch: "the copy did not match and was not counted. It has been kept."
        case .sourceChanged: "it changed before it was copied. The next check picks it up."
        case .sourceMissing: "it was gone before it was copied."
        case .sourceUnreadable: "it could not be read."
        case .archiveFailed: "the archive reported an error."
        case .unusableName: "the archive cannot store this name."
        }
    }
}
