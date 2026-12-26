import Observation

/// What was changed last, photos or an album, so that taking back never reaches past it.
/// Both models write their way back with every change, even where there is none.
@MainActor
@Observable
public final class LastChange {
    private enum Subject { case photos, albums }

    /// Nil before the first change, and after one was taken back.
    private var subject: Subject?
    private let library: LibraryModel
    private let albums: AlbumsModel

    public init(library: LibraryModel, albums: AlbumsModel) {
        (self.library, self.albums) = (library, albums)
        watch(.photos)
        watch(.albums)
    }

    private func watch(_ watched: Subject) {
        withObservationTracking {
            switch watched {
            case .photos: _ = library.undo
            case .albums: _ = albums.undo
            }
        } onChange: { [weak self] in
            // Both models write on the main thread. It counts from here, before any answer.
            MainActor.assumeIsolated { self?.subject = watched }
            Task { @MainActor in self?.watch(watched) }
        }
    }

    /// What taking it back is called, or nil if that is not possible.
    public var title: String? {
        switch subject {
        case .photos: library.undo?.title
        case .albums: albums.undo?.title
        case nil: nil
        }
    }

    public var isAboutAlbums: Bool { subject == .albums }

    /// Takes the last change back, or says why not.
    public func takeBack() async {
        // A key that came just before may still be at work.
        await library.finish()
        guard title != nil else {
            return library.say(subject == nil ? "There is nothing to take back." : "The last change cannot be taken back.")
        }
        if isAboutAlbums { await albums.undoLast() } else { await library.undoLast() }
        // If it failed, it can still be tried again.
        if title == nil { subject = nil }
    }
}
