import Foundation

extension LibraryModel {
    /// The preview of a mark. Pictures of new photos come later than the photos, so it asks
    /// again until there is one, or until nobody waits for it any more.
    public func previewWhenReady(of mark: DateMark, every pause: Duration = .milliseconds(500)) async -> [Data] {
        while !Task.isCancelled {
            let pictures = await preview(of: mark)
            if !pictures.isEmpty { return pictures }
            try? await Task.sleep(for: pause)
        }
        return []
    }
}
