import FoliumBindings
import Foundation
import Synchronization

/// Where the shared albums of somebody's own are kept, and who takes them to the site (ADR 030). Checks have their own.
public struct SharesSystem: Sendable {
    /// The name of their place. All folders have it in common.
    public static let name = "Shared albums"

    var open: @Sendable (Folium) -> SharesKept
    var restore: @Sendable (Folium) -> SharesKept
    var beginAnew: @Sendable (Folium) -> SharesKept
    var known: @Sendable (Folium) -> SharesKnown = { (try? $0.sharesKnown()) ?? .init(needsReview: false, isUnsure: false, hasOthers: false) }
    var reviewed: @Sendable (Folium) throws -> Void = { try $0.sharesWereReviewed() }
    let line: any SiteLine

    public init(place: String, line: any SiteLine) {
        self.init(open: { $0.openSharedAlbums(place: place) }, restore: { $0.restoreSharedAlbums(place: place) },
                  beginAnew: { $0.beginSharedAlbumsAnew(place: place) }, line: line)
    }

    init(open: @escaping @Sendable (Folium) -> SharesKept, restore: @escaping @Sendable (Folium) -> SharesKept,
         beginAnew: @escaping @Sendable (Folium) -> SharesKept, line: any SiteLine) {
        (self.open, self.restore, self.beginAnew, self.line) = (open, restore, beginAnew, line)
    }
}

/// Shared albums of somebody's own that exist only in memory, for checks. They can be lost.
public final class PretendShares: SiteLine {
    private let state = Mutex((kept: SharesKept.open, needsReview: false, isAnew: false, isStranger: false, hasOthers: false, key: SiteKey.key("bm90IGEgcmVhbCBrZXk=")))

    public init() {}

    public var system: SharesSystem {
        let play: @Sendable (Folium) -> SharesKept = { folium in
            try? folium.simulateOwnSharing()
            if self.state.withLock({ $0.isStranger }) { folium.simulateSite(site: .refuses) }
            return .open
        }
        var system = SharesSystem(
            open: { folium in
                let kept = self.state.withLock { $0.kept }
                return kept == .open ? play(folium) : kept
            },
            restore: { folium in
                self.state.withLock { $0.needsReview = true }
                return play(folium)
            },
            beginAnew: { folium in
                self.state.withLock { $0.isAnew = true }
                defer { folium.lookAtSiteAgain() }
                return play(folium)
            }, line: self)
        system.known = { folium in
            let hasAnswered = folium.sendingTrouble() == nil
            return self.state.withLock { .init(needsReview: $0.needsReview, isUnsure: $0.isAnew && !hasAnswered, hasOthers: $0.hasOthers) }
        }
        system.reviewed = { _ in self.state.withLock { $0.needsReview = false } }
        return system
    }

    /// The site that plays along is asked by the engine itself.
    public func ask(_ question: SiteQuestion) async -> SiteReply? { nil }
    public func dropPicture() {}
    public func key() async -> SiteKey { state.withLock { $0.key } }

    /// What Folium finds when it looks for the shared albums.
    public func become(_ what: String) {
        state.withLock {
            switch what {
            case "copy": $0.kept = .lost(taken: 1_798_000_000)
            case "lost": $0.kept = .lost(taken: nil)
            case "taken": $0.kept = .closed(why: "Another Folium has your shared albums open.")
            case "no-chip": $0.key = .noChip
            case "others": $0.hasOthers = true
            // The site does not know this Mac when the shared albums are opened.
            case "stranger": $0.isStranger = true
            default: $0.kept = .open
            }
        }
    }
}
