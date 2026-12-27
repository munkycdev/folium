import FoliumBindings
import FoliumKit

extension Folium {
    /// Looks at the drive and reads what is new on it, with nothing else going on.
    func scanAndRead() throws {
        _ = try scanArchive()
        _ = try readDrive()
    }
}

extension LibraryModel {
    func scanAndRead() async {
        await scanArchive()
        let folium = folium
        _ = await Task.detached { try? folium.readDrive() }.value
        await reload()
        await makeThumbnails()
    }
}
