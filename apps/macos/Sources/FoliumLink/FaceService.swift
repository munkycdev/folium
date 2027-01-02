#if canImport(ObjectiveC)
    import Foundation

    /// What Folium may ask of the part of the installed app that looks for faces (ADR 045). macOS keeps what it needs to compare
    /// faces in the place of that part, where nobody else can read it. It learns no name, no path and no date. One thing at a time.
    @objc public protocol FaceService {
        /// What its collection is called. A new or emptied one has a new name.
        func begin(_ reply: @escaping @Sendable (String?, FaceFault.RawValue) -> Void)
        /// Looks for faces in a JPEG. `name` is how macOS knows the picture, and a picture of the same name takes the place of
        /// the earlier one. The answer is a `SightedFaces`.
        func look(_ picture: Data, name: String, _ reply: @escaping @Sendable (Data?, FaceFault.RawValue) -> Void)
        /// Puts the faces of one person together. The answer is a list of `GroupedFace` with all faces of the collection.
        func group(_ reply: @escaping @Sendable (Data?, FaceFault.RawValue) -> Void)
        /// Empties the collection for good. No photo is touched by that, and no name.
        func forget(_ reply: @escaping @Sendable (FaceFault.RawValue) -> Void)
    }

    /// Why there is no answer.
    @objc public enum FaceFault: Int, Sendable {
        case none
        /// Folium was built for, or runs on, a macOS that cannot do it.
        case oldSystem
        /// This is not a whole picture, or macOS can do nothing with it.
        case picture
        /// It went wrong, or something else is not finished. Another time it may go well.
        case later
    }
#endif

/// The faces in one picture, in ten-thousandths of it from its upper left corner.
public struct SightedFaces: Codable, Equatable, Sendable {
    public struct Face: Codable, Equatable, Sendable {
        public var number: String
        public var x, y, width, height: UInt32

        public init(number: String, x: UInt32, y: UInt32, width: UInt32, height: UInt32) {
            (self.number, self.x, self.y, self.width, self.height) = (number, x, y, width, height)
        }
    }

    /// The size of the picture.
    public var wide, high: UInt32
    public var faces: [Face]

    public init(wide: UInt32, high: UInt32, faces: [Face]) { (self.wide, self.high, self.faces) = (wide, high, faces) }
}

/// A face and its group, if it has one.
public struct GroupedFace: Codable, Equatable, Sendable {
    public var number: String
    public var group: String?

    public init(number: String, group: String?) { (self.number, self.group) = (number, group) }
}
