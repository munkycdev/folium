import Foundation
import FoliumBindings
import Observation

/// A change that can be taken back, and what to call that.
public struct Change: Identifiable, Sendable {
    public let id = UUID()
    /// What the menu calls taking it back, such as "Undo Rating".
    public let title: String
    /// What the message calls it afterwards.
    var words: String { "Taken back: " + (title.hasPrefix("Undo ") ? String(title.dropFirst(5)) : title) }
    /// The photo it was about, if there was only one. Taking the change back returns to it.
    var photo: Int64?
    var isAboutAlbums = false
    let run: @Sendable (Folium) throws -> Void
}

/// What was changed, photos and albums alike, in the order in which it was done.
@MainActor
@Observable
public final class ChangeLog {
    /// How many steps back there are at most.
    public static let kept = 100

    private(set) var changes: [Change] = []
    /// Why the last change has no way back, if it has none.
    private(set) var obstacle: String?

    public init() {}

    public var last: Change? { changes.last }

    /// Every change is written down. One without a way back ends the list, so that nobody
    /// takes back an older one and believes it was the last.
    func add(_ change: Change?) {
        guard let change else { return cut("The last change cannot be taken back.") }
        changes = changes.suffix(Self.kept - 1) + [change]
        obstacle = nil
    }

    /// The last change has no way back from here.
    func cut(_ obstacle: String) { (changes, self.obstacle) = ([], obstacle) }

    func takeLast() -> Change? { changes.popLast() }

    /// Taking it back has failed. It can be tried again.
    func putBack(_ change: Change) { changes.append(change) }
}

/// Goes back through what was changed, step by step.
@MainActor
public struct LastChange {
    private let library: LibraryModel
    private let albums: AlbumsModel
    private var log: ChangeLog { library.changes }

    /// Both models have to write to the same log.
    public init(library: LibraryModel, albums: AlbumsModel) {
        precondition(library.changes === albums.changes)
        (self.library, self.albums) = (library, albums)
    }

    /// What taking it back is called, or nil if that is not possible.
    public var title: String? { log.last?.title }

    /// Takes the last change back, or says why not. In Compare that can be a pick.
    public func takeBack(in comparison: Comparison? = nil) async {
        // A key that came just before may still be at work.
        await library.inTurn { [library, albums, log] in
            if comparison?.takeBack() == true { return }
            guard let change = log.takeLast() else {
                return library.say(log.obstacle ?? "There is nothing to take back.")
            }
            if change.isAboutAlbums { await albums.takeBack(change) } else { await library.takeBack(change) }
        }
    }
}
