import FoliumBindings
import Foundation
import Observation

/// Files on the archive drive that can move: identical pictures, and photos without a date
/// (ADR 020). Nothing moves that the photographer has not seen here and asked for.
@MainActor
@Observable
public final class MovesModel {
    /// What is identical, by photo.
    public private(set) var identical: [IdenticalPhoto] = []
    /// What is identical and not offered.
    public private(set) var staying: [StayingFile] = []
    /// What is in the folder for duplicates.
    public private(set) var inDuplicates = 0
    /// For how many of those an identical file outside was read within the last day.
    public private(set) var proven = 0
    /// Those that are nowhere else on the drive.
    public private(set) var only: [OnlyInDuplicates] = []
    /// The photos in the folder for undated ones. Those with a date come first.
    public private(set) var undated: [UndatedPhoto] = []
    /// What can be put back, by photo, the latest first.
    public private(set) var finished: [FinishedPhoto] = []
    /// A file that is not what it was before it moved.
    public private(set) var damaged: [FinishedMove] = []
    public private(set) var state: MovesState?
    public private(set) var message: String?
    /// Whether something was asked for here and its end is not shown yet.
    public private(set) var isMoving = false
    public private(set) var isReading = false
    /// What was asked for last.
    private var asked = Asked.nothing
    private var turn: Task<Void, Never>?

    enum Asked { case nothing, aside, dated, back }

    public let folium: Folium
    private let importer: ImportModel

    public init(importer: ImportModel) {
        (self.importer, folium) = (importer, importer.folium)
    }

    // MARK: What there is

    private struct Lists: Sendable {
        let identical: IdenticalReport
        let undated: [UndatedPhoto]
        let finished: [FinishedMove]
        let state: MovesState
    }

    /// Reads the lists again. In a large library that takes a moment.
    public func refresh() async {
        isReading = true
        defer { isReading = false }
        let folium = folium
        let lists = await Task.detached {
            Result {
                Lists(identical: try folium.identicalPictures(), undated: try folium.undatedPhotos(),
                      finished: try folium.finishedMoves(), state: folium.movesState())
            }
        }.value
        switch lists {
        case .success(let lists):
            identical = IdenticalPhoto.photos(lists.identical.groups)
            (staying, only) = (lists.identical.staying, lists.identical.only)
            (inDuplicates, proven) = (Int(lists.identical.inDuplicates), Int(lists.identical.proven))
            undated = lists.undated.filter { $0.day != nil } + lists.undated.filter { $0.day == nil }
            finished = FinishedPhoto.photos(lists.finished.filter { !$0.damaged })
            damaged = lists.finished.filter(\.damaged)
            state = lists.state
        case .failure(let error): message = error.sentence
        }
    }

    /// Has the files read again that make those in the folder for duplicates superfluous. Reading
    /// waits for everything else, and `refresh` shows how far it is.
    public func check() {
        guard inDuplicates > proven + only.count else { return }
        folium.checkIdentical()
        importer.startWork()
    }

    /// The files that *Move* would move to the folder for duplicates.
    public var movable: [IdenticalFile] { identical.filter { !$0.keepsAll }.flatMap(\.others) }

    /// The photos that *Move* would move out of the folder for undated ones.
    public var datable: [UndatedPhoto] {
        undated.filter { $0.day != nil && !$0.leftOut && !$0.sharesSettings && $0.origin != .typed }
    }

    /// Whether anything can move now.
    public var canMove: Bool { state?.canMove == true && !isMoving }

    // MARK: What the photographer asks for

    /// Moves exactly the files that are shown.
    public func moveAside() async {
        let copies = movable.map(\.copy)
        guard canMove, !copies.isEmpty else { return }
        await ask(.aside) { try $0.moveAside(copies: copies) }
    }

    public func moveDated() async {
        let photos = datable.compactMap { photo in photo.day.map { DatedPhoto(capture: photo.capture, day: $0) } }
        guard canMove, !photos.isEmpty else { return }
        await ask(.dated) { try $0.moveDated(photos: photos) }
    }

    /// Puts the files of a photo back. They are not suggested again.
    public func putBack(_ photo: FinishedPhoto) async {
        guard canMove else { return }
        await ask(.back) { try $0.putBack(moves: photo.moves.map(\.id), stay: true) }
    }

    /// Puts everything of one kind back, as if nobody had asked for it.
    public func putAllBack(aside: Bool) async {
        let moves = finished.filter { $0.isAside == aside }.flatMap(\.moves).map(\.id)
        guard canMove, !moves.isEmpty else { return }
        await ask(.back) { try $0.putBack(moves: moves, stay: false) }
    }

    /// Puts a file back that is in the folder for duplicates and nowhere else.
    public func putBack(_ move: Int64) async {
        guard canMove else { return }
        await ask(.back) { try $0.putBack(moves: [move], stay: true) }
    }

    public func stop() { folium.stopMoves() }

    /// Lets all copies of a photo stay where they are, or offers them again.
    public func keepAll(_ photo: IdenticalPhoto, _ keep: Bool) async {
        await change { folium in for group in photo.groups { try folium.keepIdentical(asset: group.asset, keep: keep) } }
    }

    /// Says that the date Folium found is wrong, or takes that back.
    public func refuse(_ photo: UndatedPhoto, _ refuse: Bool) async {
        await change { try $0.refuseDate(capture: photo.capture, refuse: refuse) }
    }

    /// Says when photos were taken. Those in the folder for undated photos leave it at once, or
    /// as soon as the drive is here. Returns what is wrong with the date, if anything.
    public func addDate(_ typed: TypedDate, to photos: [Int64]) async -> String? {
        let folium = folium
        let result = await Task.detached {
            Result { try folium.addDate(captures: photos, day: typed.day, time: typed.time) }
        }.value
        if case .failure(let error) = result { return error.sentence }
        await ask(.dated) { _ in 1 }
        return nil
    }

    /// Which of these photos somebody can give a date.
    public func withoutDate(_ photos: [Int64]) -> [Int64] { (try? folium.canBeDated(captures: photos)) ?? [] }

    private func change(_ command: @escaping @Sendable (Folium) throws -> Void) async {
        let folium = folium
        let result = await Task.detached { Result { try command(folium) } }.value
        message = if case .failure(let error) = result { error.sentence } else { nil }
        await refresh()
    }

    private func ask(_ what: Asked, _ command: @escaping @Sendable (Folium) throws -> UInt32) async {
        let folium = folium
        (isMoving, asked, message) = (true, what, nil)
        defer { isMoving = false }
        let result = await Task.detached { Result { try command(folium) } }.value
        switch result {
        case .success(0): message = "The files have changed since this list was made. Please look again."
        case .success:
            importer.startWork()
            while importer.isWorking {
                state = folium.movesState()
                try? await Task.sleep(for: .milliseconds(100))
            }
        case .failure(let error): message = error.sentence
        }
        await refresh()
    }

    /// What has become of the last request, or how far it is.
    public var account: String? {
        guard let state, asked != .nothing else { return nil }
        let (moved, waiting) = (Int(state.moved), Int(state.waiting))
        if waiting > 0 {
            return state.canMove == nil ? "\(counted(waiting, "file")) \(waiting == 1 ? "waits" : "wait") for the drive."
                : "\(moved) of \(counted(moved + waiting, "file")) moved"
        }
        guard moved > 0 else { return nil }
        let files = counted(moved, "file")
        return switch asked {
        case .aside: "\(files) \(moved == 1 ? "has" : "have") moved to Duplicates."
        case .dated: "\(files) \(moved == 1 ? "has" : "have") moved to the \(moved == 1 ? "folder" : "folders") of \(moved == 1 ? "its" : "their") date."
        case .back: "\(files) \(moved == 1 ? "is" : "are") back."
        case .nothing: nil
        }
    }
}
