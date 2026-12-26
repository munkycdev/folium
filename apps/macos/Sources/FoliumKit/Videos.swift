import FoliumBindings

// A Live Photo has a video too, but it is a photo.

extension GridPhoto {
    /// Whether it is a video and nothing else.
    public var isVideo: Bool { hasVideo && !hasImage && !hasRaw }
}

extension LibraryDetails {
    /// Whether it is a video and nothing else.
    public var isVideo: Bool {
        files.contains { $0.kind == .video } && !files.contains { $0.kind == .raw || $0.kind == .image }
    }
}
