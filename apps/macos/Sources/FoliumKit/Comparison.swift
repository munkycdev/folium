import Foundation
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

    /// Whether every photo has had its turn. The keys then mark the winner, and Return does nothing.
    public private(set) var isDecided = false

    /// Whether a winner was picked here.
    public var hasWinner: Bool { !picks.isEmpty || isDecided }

    private let library: LibraryModel
    /// The photos that lost to another one. They do not come again by themselves.
    private var lost: Set<Int64> = []

<<<<<<< HEAD
    /// A pick that can be taken back, and the last change to a mark before it.
    private struct Pick {
        let kept, challenger: Int64
        let isNew: Bool
        let after: Change.ID?
=======
    /// A pick that can be taken back.
    private struct Pick: Identifiable {
        let id = UUID()
        let kept, challenger: Int64
        let lost: Set<Int64>
        /// The last change to a mark before it. A mark may still be on its way when it is made.
        var after: Change.ID??
>>>>>>> claude/sorting-tools
    }
    private var picks: [Pick] = []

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
    private func following(_ photo: Int64, _ step: Int, without left: Set<Int64> = []) -> Int64? {
        guard var index = photos.firstIndex(of: photo) else { return nil }
        repeat { index += step } while photos.indices.contains(index)
            && (photos[index] == kept || left.contains(photos[index]))
        return photos.indices.contains(index) ? photos[index] : nil
    }

    /// Whether another photo can challenge the kept one.
    public func canStep(_ step: Int) -> Bool { following(challenger, step) != nil }

    /// Lets the next or the previous photo challenge the kept one. After the last one, the
    /// kept one has won.
    public func step(_ step: Int) {
        if let next = following(challenger, step) {
            (challenger, side, isDecided) = (next, .challenger, false)
        } else if step > 0 {
            end()
        } else {
<<<<<<< HEAD
            side = .challenger
=======
            (side, isDecided) = (.challenger, false)
>>>>>>> claude/sorting-tools
            library.say("That was the first photo to compare.")
        }
    }

    /// What Return does. Pressed once too often, it changes nothing.
    public func pick() {
        if isDecided { end() } else { keepChallenger() }
    }

    /// The photo on the right takes the place of the kept one, and the next one that has not
    /// lost yet challenges it. After the last one, the two change places.
    public func keepChallenger() {
        let (winner, loser) = (challenger, kept)
<<<<<<< HEAD
        picks.append(Pick(kept: kept, challenger: challenger, isNew: lost.insert(loser).inserted,
                          after: library.changes.last?.id))
        lost.remove(winner)
        kept = winner
        if let next = following(winner, 1, without: lost) {
            (challenger, side, isDecided) = (next, .challenger, false)
        } else {
            challenger = loser
            end()
=======
        let pick = Pick(kept: kept, challenger: challenger, lost: lost)
        picks.append(pick)
        // Marks take their turn in the same way.
        Task { [library] in
            await library.inTurn {
                if let index = self.picks.firstIndex(where: { $0.id == pick.id }) { self.picks[index].after = .some(library.changes.last?.id) }
            }
>>>>>>> claude/sorting-tools
        }
        library.hideUndo()
        lost.insert(loser)
        lost.remove(winner)
        kept = winner
        if let next = following(winner, 1, without: lost) {
            (challenger, side, isDecided) = (next, .challenger, false)
        } else {
            challenger = loser
            end()
        }
    }

    private func end() {
        (side, isDecided) = (.kept, true)
        library.say("That was the last photo to compare. The winner is on the left.")
    }

    /// Takes the last pick back, unless a mark was changed since. Returns whether it did.
    func takeBack() -> Bool {
        guard let last = picks.last, last.after.map({ $0 == library.changes.last?.id }) ?? true else { return false }
        picks.removeLast()
        (kept, challenger, lost) = (last.kept, last.challenger, last.lost)
        (side, isDecided) = (.challenger, false)
        library.say("Taken back: the pick")
        return true
    }

    private func end() {
        (side, isDecided) = (.kept, true)
        library.say("That was the last photo to compare. The winner is on the left.")
    }

    /// Takes the last pick back, unless a mark was changed since. Returns whether it did.
    func takeBack() -> Bool {
        guard let last = picks.last, last.after == library.changes.last?.id else { return false }
        picks.removeLast()
        if last.isNew { lost.remove(last.kept) }
        (kept, challenger, side, isDecided) = (last.kept, last.challenger, .challenger, false)
        library.say("Taken back: the pick")
        return true
    }

    // MARK: Marks

    /// Marks the photo that is on a side now. The arrows can bring another one there before
    /// the mark is written.
    @discardableResult
    private func mark(_ side: Side?, _ work: @escaping @MainActor (LibraryModel, Int64) async -> Void) -> Task<Void, Never> {
        let photo = self[side ?? self.side]
        return Task { [library] in await work(library, photo) }
    }

    @discardableResult
    public func rate(_ stars: Int, _ side: Side? = nil) -> Task<Void, Never> {
        mark(side) { await $0.rate(stars, photo: $1) }
    }

    @discardableResult
    public func toggleFlag(_ side: Side? = nil) -> Task<Void, Never> { mark(side) { await $0.toggleFlag(of: $1) } }

    @discardableResult
    public func toggleRejection(_ side: Side? = nil) -> Task<Void, Never> {
        mark(side) { await $0.toggleRejection(of: $1) }
    }

    @discardableResult
    public func toggleLightbox() -> Task<Void, Never> { mark(nil) { await $0.toggleLightbox(of: $1) } }
}
