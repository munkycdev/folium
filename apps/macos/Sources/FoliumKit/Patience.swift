import Foundation

/// The state of the Mac, as far as looking at thousands of pictures depends on it.
public struct MacState: Equatable, Sendable {
    public var isPluggedIn: Bool
    public var savesPower: Bool
    public var isHot: Bool

    public init(isPluggedIn: Bool = true, savesPower: Bool = false, isHot: Bool = false) {
        (self.isPluggedIn, self.savesPower, self.isHot) = (isPluggedIn, savesPower, isHot)
    }
}

/// How long work in the background waits after something has failed.
struct Patience {
    /// How often a picture is tried before the others go on without it.
    private static let tries = 3
    private var failures: [Int64: Int] = [:]
    private var inARow = 0

    /// Each failure makes the next wait longer, up to ten minutes.
    mutating func failed() -> Duration {
        inARow += 1
        return .seconds(min(600, 5 << min(inARow - 1, 7)))
    }

    /// It may be this picture. Then it is put off, and the others should not wait for it.
    mutating func failed(at picture: Int64) -> (pause: Duration, putsOff: Bool) {
        failures[picture, default: 0] += 1
        let (pause, putsOff) = (failed(), failures[picture, default: 0] >= Self.tries)
        if putsOff { inARow = 0 }
        return (pause, putsOff)
    }

    mutating func worked() { inARow = 0 }
}
