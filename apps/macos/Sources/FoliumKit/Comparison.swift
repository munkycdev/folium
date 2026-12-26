import Observation

/// Two photos beside each other. The one on the left is kept for now, and the one on the
/// right challenges it. Nothing here says anything about a photo by itself: only a mark does.
@MainActor
@Observable
public final class Comparison {
    public enum Side: Int, CaseIterable, Sendable {
        case kept, challenger

        public var other: Side { self == .kept ? .challenger : .kept }
    }

    /// The photos that take part, in the order of the grid. A photo that leaves the view
    /// because of a mark still takes part.
    public let photos: [Int64]
    public private(set) var kept: Int64
    public private(set) var challenger: Int64
    /// The side that keys give a mark to.
    public var side = Side.challenger

    private let library: LibraryModel

    /// The first two of `pair` stand beside each other at first.
    init(library: LibraryModel, pair: [Int64], among photos: [Int64]) {
        self.library = library
        self.photos = photos
        (kept, challenger) = (pair[0], pair[1])
    }

    public subscript(side: Side) -> Int64 { side == .kept ? kept : challenger }

    /// "3 of 5", by the order of the grid.
    public func place(_ side: Side) -> String? {
        photos.firstIndex(of: self[side]).map { "\(($0 + 1).formatted()) of \(photos.count.formatted())" }
    }

    /// The next photo in a direction that is not the kept one.
    private func following(_ photo: Int64, _ step: Int) -> Int64? {
        guard var index = photos.firstIndex(of: photo) else { return nil }
        repeat { index += step } while photos.indices.contains(index) && photos[index] == kept
        return photos.indices.contains(index) ? photos[index] : nil
    }

    /// Whether another photo can challenge the kept one.
    public func canStep(_ step: Int) -> Bool { following(challenger, step) != nil }

    /// Lets the next or the previous photo challenge the kept one.
    public func step(_ step: Int) {
        side = .challenger
        guard let next = following(challenger, step) else {
            return library.say(step > 0 ? "That was the last photo to compare." : "That was the first photo to compare.")
        }
        challenger = next
    }

    /// The photo on the right takes the place of the kept one, and the next one challenges it.
    /// After the last one, the two change places, and the keys mark the winner.
    public func keepChallenger() {
        let (winner, loser) = (challenger, kept)
        kept = winner
        if let next = following(winner, 1) {
            (challenger, side) = (next, .challenger)
        } else {
            (challenger, side) = (loser, .kept)
            library.say("That was the last photo to compare. The winner is on the left.")
        }
    }

    // MARK: Marks

    public func rate(_ stars: Int, _ side: Side? = nil) async { await library.rate(stars, photo: self[side ?? self.side]) }
    public func toggleFlag(_ side: Side? = nil) async { await library.toggleFlag(of: self[side ?? self.side]) }
    public func toggleRejection(_ side: Side? = nil) async { await library.toggleRejection(of: self[side ?? self.side]) }
    public func toggleLightbox() async { await library.toggleLightbox(of: self[side]) }
}
