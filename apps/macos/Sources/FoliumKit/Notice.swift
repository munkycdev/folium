/// A short message that something was done. It goes away by itself.
public struct Notice: Equatable, Sendable {
    public let text: String
    /// When it was said, to find the latest of several.
    public let at = ContinuousClock.now

    init(_ text: String) { self.text = text }
}
