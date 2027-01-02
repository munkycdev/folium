#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the part of the installed app that makes a new file (ADR 039, part two). First somebody picks a
    /// place in the window of macOS, then Folium says whether that is a good one, and only then the file is made. Each of
    /// these programs does that once and ends.
    @objc public protocol SaveService {
        /// Opens the window. The reply is the whole path that was picked, or why there is none.
        func pick(_ picture: Data, checksum: String, name: String, start: String, _ reply: @escaping @Sendable (String?, SaveFault.RawValue) -> Void)
        /// Makes the file at that place, if its folder still has these numbers.
        func write(disk: UInt64, folder: UInt64, _ reply: @escaping @Sendable (SaveFault.RawValue) -> Void)
    }

    /// Why there is no good new file. Only with `broken` something was made.
    @objc public enum SaveFault: Int, Sendable {
        case none, cancelled, damaged, noWindow, taken, moved, link, full, refused, other, broken
    }
#endif
