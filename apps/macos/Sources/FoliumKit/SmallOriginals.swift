import FoliumBindings
import Foundation

/// Small originals let a photo be edited while the drive with its file is away (ADR 038). They hold what the helper needs for
/// light and color, and are no copies of anything.
extension EditModel {
    /// Once nothing moves for a while, the photo on the page gets one.
    func shrinkAtRest() {
        guard state == .ready, !isSmall, shrinking == nil, let darkroom, let opened, let asset = file?.asset,
              !shrunk.contains(asset) || damaged.contains(asset) else { return }
        let mine = generation
        shrinking = Task {
            repeat { try? await Task.sleep(for: pause) } while !Task.isCancelled && (isBusy || isMoving)
            guard !Task.isCancelled, mine == generation, state == .ready else { return }
            if await keepSmall(asset, opened, from: darkroom) { shrunk.insert(asset) }
            if mine == generation { shrinking = nil }
        }
    }

    /// Returns false if it may work another time.
    private func keepSmall(_ asset: Int64, _ opened: Int, from darkroom: Darkroom) async -> Bool {
        let (folium, room) = (folium, room)
        let has = await Task.detached { try? folium.smallOriginal(asset: asset, release: Darkroom.release) != nil }.value
        guard has == false || damaged.contains(asset) else { return has == true }
        let small: Data?
        do { small = try await darkroom.shrink(opened) } catch DarkroomError.needsOriginal { small = nil } catch { return false }
        let isKept = await Task.detached {
            (try? folium.keepSmallOriginal(asset: asset, release: Darkroom.release, small: small, free: room())) != nil
        }.value
        if isKept { damaged.remove(asset) }
        return isKept
    }

    /// Makes those of the photos in the Lightbox, of picks, and of those with many stars or edits, one after the other, until
    /// its task is cancelled. It does nothing while Edit is open or the Mac has better things to do.
    public func keepMakingSmallOriginals(isFree: @escaping @MainActor () -> Bool) async {
        var passed: [Int64] = []
        var tries: [Int64: Int] = [:]
        var nothingLeft: (revision: UInt64, at: ContinuousClock.Instant)?
        while !Task.isCancelled {
            let (folium, room, revision) = (folium, room, folium.libraryRevision())
            if helper != nil, state == .closed, !isFinishing, lent == 0, isFree(),
               nothingLeft.map({ $0.revision != revision || .now - $0.at > .seconds(30) }) ?? true {
                let tried = passed
                let next = await Task.detached {
                    try? folium.nextSmallOriginal(release: Darkroom.release, passed: tried, free: room())
                }.value
                if let next {
                    whenChosen?()
                    let work = Task { await fill(next) }
                    filling = work
                    let isKept = await work.value
                    filling = nil
                    // One that was interrupted has another turn. So has one whose drive has just left, but not for ever.
                    if isKept == nil, !work.isCancelled { tries[next.asset, default: 0] += 1 }
                    if isKept == false && !work.isCancelled || tries[next.asset, default: 0] >= 5 { passed.append(next.asset) }
                    try? await Task.sleep(for: isKept == nil ? pause : pause / 5)
                    continue
                }
                nothingLeft = (revision, .now)
            }
            try? await Task.sleep(for: pause * 2)
        }
    }

    /// Nil if the file could not be read now, or somebody needs the helper.
    private func fill(_ next: WithoutSmallOriginal) async -> Bool? {
        await alone { [self] darkroom in
            let folium = folium
            let content = await Task.detached { try? folium.readToEdit(capture: next.capture, asset: next.asset) }.value
            guard !Task.isCancelled, state == .closed else { return nil }
            switch content {
            case .away: return nil
            case .read(let bytes):
                guard let opened = try? await darkroom.open(bytes, isRaw: next.isRaw) else { return false }
                // Somebody may have asked for the helper just before it was there.
                guard !Task.isCancelled else { return nil }
                return await keepSmall(next.asset, opened, from: darkroom)
            default: return false
            }
        }
    }
}
