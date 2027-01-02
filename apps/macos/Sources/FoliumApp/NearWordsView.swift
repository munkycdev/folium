import FoliumBindings
import FoliumKit
import SwiftUI

/// Knows a few words for the checks, which are then the same on every Mac.
struct PretendMeanings: WordMeanings {
    private static let near: [Set<String>: Double] = [["puppy", "dog"]: 0.79, ["waves", "sea"]: 0.9, ["dog", "sea"]: 0.92]

    /// What this start of Folium asks. Everybody else gets the list of macOS.
    @MainActor static var forThisStart: any WordMeanings {
        Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested ? PretendMeanings() : MacMeanings()
    }

    func distances(from word: String, to others: [String]) -> [Double?] { others.map { Self.near[[word, $0]] ?? 1.2 } }
}

/// What a search found besides its own words, or could find, behind the chip of the search.
struct NearWordsChip<Chip: View>: View {
    let models: Models
    let chip: (_ name: String, _ part: String, _ off: @escaping () -> Void) -> Chip

    private var library: LibraryModel { models.library }

    var body: some View {
        Group { content }
            // While another view is read, this belongs to the one before.
            .allowsHitTesting(library.isCurrent)
    }

    @ViewBuilder private var content: some View {
        let near = library.nearShown
        if !near.isEmpty {
            // Which words stood in matters more than the sentence behind it, which gives way first.
            chip(near.said, "near") { Task { await library.narrow { $0.widening = .off } } }
                .help(near.said)
                .layoutPriority(1)
            if library.view.widening == nil {
                Text("Nothing here had all of these words").font(.ui(12)).lineLimit(1).padding(.leading, 6)
                    .help("These photos have a word that is near in meaning.")
                    .part("near-note")
                    .layoutPriority(-1)
            }
            if library.matchesGone > 0 {
                Button { Task { await models.navigator.show(library.view.amongGone) } } label: {
                    Signed("\(counted(library.matchesGone, "match", "matches")) in Deleted at source", .forward)
                        .font(.ui(12)).lineLimit(1).frame(height: 27).contentShape(.rect)
                }
                .padding(.leading, 6)
                .part("near-gone")
            }
        } else if !library.wider.words.isEmpty {
            Button { Task { await library.narrow { $0.widening = .added } } } label: {
                HStack(spacing: 5) {
                    Icon(.plus, 12)
                    Text("Also \(library.wider.words.words)").font(.ui(12)).lineLimit(1)
                }
                .padding(.horizontal, 6).frame(height: 27).contentShape(.rect)
            }
            .help("Adds photos that have a word near in meaning")
            .part("near-add")
        }
    }
}
