import FoliumBindings
import Foundation

extension OwnFolder {
    /// What the card in the sidebar says.
    public struct Summary: Equatable, Sendable {
        public let state: String
        public let line: String
        /// Whether everything is as it should be.
        public let isCalm: Bool
        /// How much of what is in the folder was read.
        public let share: Double
    }

    public func summary(_ report: ArchiveReport?, isListing: Bool, waiting: Waiting = .nothing) -> Summary {
        let scan = report?.scan
        let media = Double(scan?.media ?? 0)
        let share = media == 0 ? 0 : (media - Double(scan?.unread ?? 0)) / media
        switch seat {
        case .away: return Summary(state: "Not here", line: isClosed ? "Folium cannot open it" : "Is its disk connected?", isCalm: false, share: share)
        case .other: return Summary(state: "Not here", line: "Another folder is in its place", isCalm: false, share: share)
        case .here: break
        }
        if !isListing, waiting == .looksEmpty { return Summary(state: "Here", line: "It looks empty now", isCalm: false, share: share) }
        if !isListing, waiting == .cannotList { return Summary(state: "Here", line: "macOS does not open it", isCalm: false, share: share) }
        guard let scan, scan.finished != nil || scan.unread > 0 else {
            return Summary(state: "Reading", line: "Looking through it", isCalm: true, share: 0)
        }
        if scan.unread > 0 { return Summary(state: "Reading", line: "\(counted(Int(scan.unread), "file")) to read", isCalm: true, share: share) }
        let left = scan.leftOut.reduce(0) { $0 + $1.count }
        let read = "\(counted(Int(scan.media), "file")) read"
        return Summary(state: isListing ? "Reading" : "Here", line: left == 0 ? read : "\(read) · \(left.formatted()) left out", isCalm: true, share: share)
    }

    /// Why a folder that was picked is the known one or not.
    public var questionTitle: String? { question.map { "Is “\($0.picked)” the folder “\($0.known)” at a new place?" } }
    public static let questionText = "If it is, your stars, albums and edits go with it. If it is not, it begins with none. If you are not sure, say no. Choose it here once more to be asked again."

    /// What the page of the folder says about a look that found nothing.
    public static func trouble(_ waiting: Waiting) -> String? {
        switch waiting {
        case .looksEmpty: "The folder held photos before and shows none now. Folium keeps everything it knows about them and looks again by itself."
        case .cannotList: "macOS does not let Folium see what is in the folder. Choose it again to allow it."
        default: nil
        }
    }

    /// What somebody has to know who used another program before, or uses one beside Folium.
    public static let others = "Stars and keywords that another program gave your photos are not taken over. A photo that another program changes counts as a new one without stars, and the old one stays under Deleted at source."
    public static let reads = "Folium reads while its window is open, and goes on where it stopped when you start it again."
    public var nextText: String? { next.map { "“\($0)” opens when you start Folium again." } }
}

/// Files that Folium did not read, all for the same reason.
public struct LeftOut: Equatable, Identifiable, Sendable {
    public let why: String
    /// Some of them by name.
    public let what: String
    public let count: Int
    public var id: String { why }
}

extension ScanAccount {
    /// What is in the folder and not in Folium, the most frequent reason first.
    public var leftOut: [LeftOut] {
        var names: [String: [String]] = [:]
        for file in unreadable {
            // "2024/Notes.txt (it is hidden, left out)"
            let start = file.range(of: " (", options: .backwards)?.lowerBound ?? file.endIndex
            names[String(file[start...].dropFirst(2).dropLast()), default: []].append(String(file[..<start]))
        }
        var all = names.map { why, files in LeftOut(why: Self.sentence(why), what: Self.some(files), count: files.count) }
        if !libraries.isEmpty { all.append(LeftOut(why: "They are libraries of other programs", what: Self.some(libraries), count: libraries.count)) }
        if other > 0 { all.append(LeftOut(why: "Hidden files, and files that are no photos or videos", what: "Documents, settings of other programs and the like", count: Int(other))) }
        return all.sorted { ($1.count, $0.why) < ($0.count, $1.why) }
    }

    private static func sentence(_ why: String) -> String {
        let plain = why.replacingOccurrences(of: ", left out", with: "")
        return plain.isEmpty ? "Not read" : plain.prefix(1).uppercased() + plain.dropFirst()
    }

    private static func some(_ files: [String]) -> String {
        let named = files.prefix(3).map { ($0 as NSString).lastPathComponent }
        let rest = files.count - named.count
        return (named + (rest > 0 ? ["\(rest.formatted()) more"] : [])).joined(separator: ", ")
    }
}
