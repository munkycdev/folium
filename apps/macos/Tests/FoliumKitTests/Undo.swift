import FoliumKit

/// The way back, as the window goes it, for tests that need only one of the two models.
extension LibraryModel {
    var undo: Change? { changes.last }

    func undoLast() async {
        await LastChange(library: self, albums: AlbumsModel(folium: folium, changes: changes)).takeBack()
    }
}

extension AlbumsModel {
    var undo: Change? { changes.last }

    func undoLast() async {
        await LastChange(library: LibraryModel(folium: folium, shrink: { $0 }, changes: changes), albums: self).takeBack()
    }
}
