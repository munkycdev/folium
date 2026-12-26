/// A short message that something was done, or that it could not be. It goes away by itself.
public struct Notice: Equatable, Sendable {
    public let text: String
    /// Whether something went wrong. It should stay long enough to be read twice.
    public let isTrouble: Bool
    /// When it was said, to find the latest of several.
    public let at = ContinuousClock.now

    init(_ text: String, isTrouble: Bool = false) { (self.text, self.isTrouble) = (text, isTrouble) }
}
