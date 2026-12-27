import FoliumBindings
import Foundation

/// Identical files of one photo. Those that move, move together.
public struct IdenticalPhoto: Identifiable, Equatable, Sendable {
    public let capture: Int64
    public let groups: [IdenticalPictures]
    public var id: Int64 { capture }

    public init(capture: Int64, groups: [IdenticalPictures]) { (self.capture, self.groups) = (capture, groups) }

    public var others: [IdenticalFile] { groups.flatMap(\.others) }
    /// Its copies move only if none of them is to stay.
    public var keepsAll: Bool { groups.contains(where: \.keepAll) }
    /// "DSCF6002.JPG and DSCF6002.RAF".
    public var name: String { names(groups.map(\.stays.path)) }

    /// One line for each folder: which of its files stay or move, and their date.
    public func lines(locale: Locale = .current) -> [(stays: Bool, text: String)] {
        let days = Set((groups.map(\.stays) + others).map { shortDate($0.modified, false, locale) })
        // The day alone does not say which one is older if all of them have the same.
        let isTimed = days.count < 2
        return lines(groups.map(\.stays), "Stays", isTimed, locale).map { (true, $0) }
            + lines(others, "Moves", isTimed, locale).map { (false, $0) }
            + (isEven ? [(true, "They have the same date. The one in the folder of its day stays, or else the one with the shortest path.")] : [])
    }

    /// Whether the dates do not decide which file stays.
    private var isEven: Bool { groups.contains { group in group.others.contains { $0.modified == group.stays.modified } } }

    private func lines(_ files: [IdenticalFile], _ verb: String, _ isTimed: Bool, _ locale: Locale) -> [String] {
        var folders: [(name: String, oldest: Int64)] = []
        for file in files {
            let folder = folder(of: file.path)
            if let index = folders.firstIndex(where: { $0.name == folder }) {
                folders[index].oldest = min(folders[index].oldest, file.modified)
            } else {
                folders.append((folder, file.modified))
            }
        }
        return folders.map { "\(verb): \($0.name.isEmpty ? "the top of the drive" : $0.name) · file date \(shortDate($0.oldest, isTimed, locale))" }
    }

    static func photos(_ groups: [IdenticalPictures]) -> [IdenticalPhoto] {
        var photos: [Int64: [IdenticalPictures]] = [:]
        for group in groups { photos[group.capture, default: []].append(group) }
        return photos.map { IdenticalPhoto(capture: $0.key, groups: $0.value.sorted { $0.stays.path < $1.stays.path }) }
            .sorted { ($0.groups[0].stays.path, $0.capture) < ($1.groups[0].stays.path, $1.capture) }
    }
}

/// The files of one photo that moved together.
public struct FinishedPhoto: Identifiable, Equatable, Sendable {
    public let moves: [FinishedMove]
    public var id: Int64 { moves[0].id }
    public var isAside: Bool { moves[0].isAside }
    public var name: String { names(moves.map(\.to)) }
    /// "2025/2025-08-17 to Duplicates/2025/2025-08-17".
    public var way: String { "\(folder(of: moves[0].from)) to \(folder(of: moves[0].to))" }

    public static func photos(_ moves: [FinishedMove]) -> [FinishedPhoto] {
        var (order, photos): ([String], [String: [FinishedMove]]) = ([], [:])
        for move in moves {
            let photo = stem(move.from) + "\n" + stem(move.to)
            if photos[photo] == nil { order.append(photo) }
            photos[photo, default: []].append(move)
        }
        return order.compactMap { photos[$0].map { FinishedPhoto(moves: $0.sorted { $0.to < $1.to }) } }
    }
}

private func folder(of path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
private func place(of path: String) -> String { folder(of: path).isEmpty ? "the top of the drive" : folder(of: path) }
private func file(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

/// The folder and the name up to its first dot, so that settings go with their photo. Capitals do not count.
private func stem(_ path: String) -> String {
    (folder(of: path) + "/" + (file(path).split(separator: ".").first.map(String.init) ?? "")).lowercased()
}

private func names(_ paths: [String]) -> String {
    paths.map(file).sorted().formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
}

private func shortDate(_ seconds: Int64, _ isTimed: Bool, _ locale: Locale) -> String {
    let (date, day) = (Date(timeIntervalSince1970: TimeInterval(seconds)), Date.FormatStyle.dateTime.month(.abbreviated).day().year())
    return date.formatted((isTimed ? day.hour().minute().second() : day).locale(locale))
}

extension UndatedPhoto {
    public var name: String { names(paths) }

    /// Where its date is from, or why it does not move.
    public var explanation: String {
        if sharesSettings { return "Another photo has the same settings beside it. Give both the same date." }
        return switch origin {
        case .typed: waits ? "You typed it. The files move as soon as Folium can move them." : "You typed it."
        case .file: "From the file."
        case .name: "From the name of the file."
        case .sent: "From the name of the file. WhatsApp writes the day on which it sent or received the picture."
        case nil: "Folium found no date in the file or its name."
        }
    }

    /// What is not kept: the folder that it has in the folder for undated photos.
    public var folderNote: String? {
        let folders = Set(paths.map(folder)).subtracting(["Undated"]).sorted()
        guard let first = folders.first else { return nil }
        return "It is in \(first). The folder of its day does not show that."
    }

    /// Leaving it out is about the file alone.
    public var viewNote: String? { leftOut && isShown ? "Its file stays here. The Catalog shows the photo on this day." : nil }
}

extension MovesModel {
    /// Another photo in that folder has the same name. Only the photographer knows whether both
    /// are one.
    public func sameName(as photo: UndatedPhoto) -> String? {
        let stems = Set(photo.paths.map(stem))
        let other = undated.first { $0.capture != photo.capture && $0.paths != photo.paths && $0.paths.contains { stems.contains(stem($0)) } }
        return other.map { "\($0.name) has the same name. If both are one photo, give both the same date." }
    }

    /// What went wrong with a move, and what not to do.
    public func damage(aside: Bool) -> [(id: Int64, text: String)] {
        damaged.filter { ($0.isAside || $0.from.hasPrefix("Duplicates/")) == aside }.map { file in
            let what = file.isAside ? "is not a duplicate any more" : "is not what it was"
            var text = "\(file.to) \(what). Do not remove it. It came from \(place(of: file.from)). Right after its move it could not be read as it was before, so Folium stopped."
            if let stays = file.stays { text += " The identical file that stayed is \(stays)." }
            if isLeftBehind(by: file) { text += " Other files of the same photo are still in \(place(of: file.from))." }
            return (file.id, text + " The drive may be failing. Check it before you move anything else.")
        }
    }

    /// Whether files of the same photo did not move with this one.
    private func isLeftBehind(by file: FinishedMove) -> Bool {
        let paths = identical.flatMap { $0.groups.flatMap { [$0.stays] + $0.others }.map(\.path) } + undated.flatMap(\.paths)
        return paths.contains { $0 != file.from && stem($0) == stem(file.from) }
    }

    /// What is said below the lists about the way back.
    public var wayBack: String {
        "Lightroom and other programs will not find a file that has moved. "
            + (damaged.isEmpty ? "Every move" : "Every other move")
            + " can be put back, as long as the file is still where Folium put it."
    }

    /// What a date that somebody typed did to the files. `nil` if none of them was in Undated.
    public func outcome(of effect: DateEffect) -> String? {
        let files = Int(effect.files)
        guard files > 0 else { return nil }
        if let moved = state?.moved, moved > 0 { return account }
        let (they, them) = files == 1 ? ("The file", "stays") : ("The files", "stay")
        return switch state?.canMove {
        case nil: "\(they) will move out of Undated once the drive is connected."
        case true? where state?.asks == true: "\(they) will move out of Undated once you have answered the question about the drive."
        default: "\(they) \(them) in Undated."
        }
    }
}

extension NotOffered {
    public var explanation: String {
        switch self {
        case .livePhoto: "Part of a Live Photo, or a video of the same name is beside it."
        case .companions: "Settings or a voice note beside it would stay behind."
        case .apart: "The other files of the same photo would not go to the same place."
        case .name: "Its path would be too long, or cannot be written."
        case .library: "It is in the library of another program."
        }
    }
}

extension StayedFile {
    /// "x.JPG stayed. It has changed since this list was made."
    public var explanation: String {
        let reason = switch why {
        case .changed: "It, or the identical file, has changed since this list was made."
        case .nameTaken: "Another file has its old name now."
        case .newNameTaken: "Another file took its new name at that moment. It is offered again."
        case .parted: "Something got in the way after the other files of this photo had moved. Put those back to have them together again."
        case .noName: "No name is free for it."
        case .drive(let reason): "The drive says: \(reason)."
        }
        return "\(path) stayed where it is. \(reason)"
    }
}

extension MovesModel {
    /// Why nothing can move now, if that is so.
    public var obstacle: String? {
        if state?.canMove == true, state?.asks == true {
            return "Folium has a question about the drive. Nothing moves before you answer it in Archive status."
        }
        return switch state?.canMove {
        case nil: state == nil ? nil : "Connect the drive to move files."
        case false?: "Folium cannot move files safely on this drive, because of the way it is formatted. It could on APFS or Mac OS Extended, but changing the format erases everything on the drive."
        case true?: nil
        }
    }

    /// What a date does to the files, before somebody gives it.
    public func consequence(of effect: DateEffect) -> String {
        let (count, files) = (Int(effect.files), counted(Int(effect.files), "file"))
        if count == 0 {
            return effect.someStay ? "The files stay in Undated, because another photo has the same settings beside it. Give both the same date."
                : "The files stay where they are."
        }
        let rest = effect.someStay ? " Others stay there, because another photo has the same settings beside it." : ""
        return switch state?.canMove {
        case nil: "\(files) will move from Undated to the folder of that day as soon as the drive is connected." + rest
        case false?: "\(files) \(count == 1 ? "stays" : "stay") in Undated, because Folium cannot move files safely on this drive."
        case true? where state?.asks == true:
            "\(files) will move from Undated to the folder of that day once you have answered the question about the drive." + rest
        case true?: "\(files) will move from Undated to the folder of that day on your archive drive. You can put \(count == 1 ? "it" : "them") back." + rest
        }
    }

    /// What the folder for duplicates holds, before somebody cleans it.
    public var proof: String? {
        guard inDuplicates > 0 else { return nil }
        let known = inDuplicates - only.count - self.unread.count
        let unread = known - proven
        guard known > 0 else { return nil }
        let all = "For \(proven == inDuplicates ? "all \(counted(inDuplicates, "file"))" : "\(proven) of the \(counted(inDuplicates, "file"))") in Duplicates, Folium has read an identical file outside within the last day."
        return unread > 0 ? all + " It reads the others while the drive is connected and nothing else is to be done." : all
    }
}

/// A date that somebody typed, as `YYYY-MM-DD` and `HH:MM`.
public struct TypedDate: Equatable, Sendable {
    public let day: String
    public let time: String?

    /// `nil` if it is none. `7/5/2019` depends on the country, and everything else does not.
    public init?(day text: String, time: String = "", locale: Locale = .current) {
        guard let day = Self.day(text, locale) else { return nil }
        self.day = day
        let time = time.trimmingCharacters(in: .whitespaces)
        if time.isEmpty { self.time = nil } else {
            guard let read = Self.time(time) else { return nil }
            self.time = read
        }
    }

    /// "Friday, July 5, 2019", so that a mistake shows before anything moves.
    public func written(locale: Locale = .current) -> String {
        let style = Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: .gmt)
        let date = try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
        return (date?.formatted(style) ?? day) + (time.map { ", \($0)" } ?? "")
    }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                 "october", "november", "december"]

    private static func month(_ word: String) -> Int? {
        word.count < 3 ? nil : months.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
    }

    private static func day(_ text: String, _ locale: Locale) -> String? {
        let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap(Int.init)
        if let month = parts.lazy.compactMap(month).first, numbers.count == 2 {
            return numbers[0] > 31 ? date(numbers[0], month, numbers[1]) : date(numbers[1], month, numbers[0])
        }
        guard numbers.count == 3 else { return nil }
        if parts[0].count == 4 { return date(numbers[0], numbers[1], numbers[2]) }
        guard parts[2].count == 4 else { return nil }
        let pattern = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "M/d/y"
        let dayFirst = (pattern.firstIndex(of: "d") ?? pattern.endIndex) < (pattern.firstIndex(of: "M") ?? pattern.endIndex)
        return dayFirst ? date(numbers[2], numbers[1], numbers[0]) : date(numbers[2], numbers[0], numbers[1])
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let wanted = DateComponents(calendar: calendar, year: year, month: month, day: day)
        guard (1800...2999).contains(year), wanted.isValidDate else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// `15:30`, `9:05`, or `3:30 pm`.
    private static func time(_ text: String) -> String? {
        let text = text.lowercased()
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        let half = text.hasSuffix("pm") ? 12 : 0
        let isHalved = half > 0 || text.hasSuffix("am")
        guard numbers.count == 2 || isHalved && numbers.count == 1, let hour = numbers.first,
              text.filter(\.isLetter).isEmpty || isHalved, isHalved ? (1...12).contains(hour) : (0..<24).contains(hour) else { return nil }
        let minute = numbers.count == 2 ? numbers[1] : 0
        guard (0..<60).contains(minute) else { return nil }
        return String(format: "%02d:%02d", isHalved ? hour % 12 + half : hour, minute)
    }
}
