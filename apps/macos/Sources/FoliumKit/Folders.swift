import FoliumBindings

extension LibraryModel {
    /// The days of a year that have photos, the latest first, whatever is shown now.
    public func days(inYear year: String) async -> [LibraryDay] {
        let (folium, filter) = (folium, LibraryView(.folder(year)).filter)
        return await Task.detached { (try? folium.libraryDays(filter: filter)) ?? [] }.value
    }
}
