import FoliumBindings
import Foundation

/// Where the originals are: on the archive drive, or in a folder that Folium only reads. It knows what is said about that
/// place, because a word about an archive would promise a copy that nobody has made.
public enum Home: Equatable, Sendable {
    case archive
    /// A folder of somebody's own, or the image of a first look, by its name.
    case folder(String)

    public init(_ folium: Folium) { self = folium.folderName().map(Self.folder) ?? .archive }

    public var isFolder: Bool { self != .archive }

    /// Why a photo is only there as a preview.
    func noOriginal(isAway: Bool, drive: String?) -> String {
        switch self {
        case .archive: isAway ? "Connect \(drive ?? "the archive") to see the actual size." : "The archive has no copy to show in its actual size."
        case .folder(let name): isAway ? "“\(name)” is not here to show the actual size." : "The file cannot be read now to show its actual size."
        }
    }

    var notHere: String {
        switch self {
        case .archive: "Connect the archive drive"
        case .folder(let name): "“\(name)” is not here"
        }
    }

    /// Why Edit has no photo, and what helps.
    func away(_ file: String) -> EditModel.Trouble {
        .init(title: notHere, text: isFolder ? "\(file) is in it, and developing needs the whole file. It opens by itself when the folder is back."
            : "\(file) is on it, and developing needs the whole file. It opens by itself then.")
    }

    /// What Edit says above a smaller copy.
    func smaller(isHere: Bool) -> String {
        if isHere { return "The original is here." }
        return switch self {
        case .archive: "The drive is away. You are editing a smaller copy."
        case .folder(let name): "“\(name)” is away. You are editing a smaller copy."
        }
    }

    func nowhere(_ file: String) -> EditModel.Trouble {
        switch self {
        case .archive: .init(title: "\(file) is not on the archive drive", text: "Folium edits files that it has archived. It opens by itself once it is there.")
        case .folder(let name): .init(title: "\(file) cannot be read now", text: "Folium did not find it in “\(name)” when it looked, or it is only in a cloud, or it has just been changed. It opens by itself once it can be read.")
        }
    }

    func changed(_ file: String) -> EditModel.Trouble {
        .init(title: "\(file) is not the file that Folium knows",
              text: "Another program may have changed it since \(isFolder ? "Folium read it" : "it was archived"). Folium has not touched it.")
    }

    /// Why one of two files side by side is not there.
    func missing(_ file: String, isNowhere: Bool) -> String {
        switch self {
        case .archive: isNowhere ? "\(file) is not on the archive drive yet." : "Connect the archive drive to see \(file)."
        case .folder(let name): isNowhere ? "\(file) cannot be read in “\(name)” now." : "“\(name)” is not here. \(file) appears when it is back."
        }
    }

    public func toPlay(_ what: String, drive: String?) -> String {
        switch self {
        case .archive: "Connect \(drive ?? "the archive") to play \(what)."
        case .folder(let name): "“\(name)” is not here. Connect its disk to play \(what)."
        }
    }

    public var smallPreview: String {
        switch self {
        case .archive: "Small preview. A sharp one is made when the archive is connected."
        case .folder(let name): "Small preview. A sharp one is made when “\(name)” is here."
        }
    }

    public var positionUnknown: String {
        "Folium has not read yet where this was taken, or could not. It reads new files by itself while the \(isFolder ? "folder is here" : "archive drive is connected")."
    }

    /// Above the photos that lost a file.
    public var departed: String {
        isFolder ? "Deleted or replaced in the folder. Folium has no whole copy of what is gone, and at most a preview. Your stars and albums stay with the photo, and it comes back when its file does."
            : "Deleted or replaced at their source before the archive had them. Folium has no whole copy of what is gone, and at most a small picture. A photo comes back when Folium reads the file again: at a source, on the drive, or from a card that you import."
    }

    public var nothingDeparted: String {
        isFolder ? "A photo that is deleted in the folder appears here." : "A photo that is deleted at its source before the archive has it appears here."
    }

    /// Why the Catalog shows nothing at all.
    public func empty(_ report: ArchiveReport?) -> String {
        guard case .folder(let name) = self else { return "Import a card, or scan an archive drive that already holds photos." }
        guard report?.connected == true else { return "“\(name)” is not here. Folium reads it by itself when it is back." }
        guard let scan = report?.scan, scan.finished != nil, scan.unread == 0 else { return "Folium is reading “\(name)”. The first photos appear in a moment." }
        let left = scan.leftOut.reduce(0) { $0 + $1.count }
        return "“\(name)” holds no photo or video that Folium can read." + (left == 0 ? "" : " It left out \(counted(left, "item")). Click the folder at the bottom left to see why.")
    }
}
