import Foundation

/// What a model made of a picture.
public enum Sight: Equatable, Sendable {
    /// These words, perhaps none.
    case words([String])
    /// It does not talk about what is in the picture.
    case refused
    /// It cannot do this one. Another picture may go well.
    case failed
    /// It was busy, loading or failed. That says nothing about the picture.
    case later
}

/// Why this Mac has no model that could look at pictures.
public enum TaggingObstacle: Equatable, Sendable {
    /// Folium was built for, or runs on, a macOS whose model cannot see.
    case oldSystem
    case unsuitableMac
    case switchedOff
    /// macOS is still getting it.
    case notReady
    case unknown
}

/// Looks at pictures (ADR 034). It gets nothing else of a photo, so that another model can take its place.
public protocol Tagger: Sendable {
    /// Which model, system and instructions. It is kept with the words, so that they can be compared later.
    var name: String { get }
    /// Why it cannot look at anything now.
    func obstacle() -> TaggingObstacle?
    /// What it sees in a JPEG, and the longer side of the picture that it saw.
    func look(at jpeg: Data) async -> (sight: Sight, side: Int)
}
