import FoliumKit
import NaturalLanguage
import Synchronization

/// Asks the list of word meanings that is part of macOS how near two words are, and nothing else (ADR 043). It gets single
/// words, works without network and keeps nothing. The guard keeps this file by its checksum, because the same framework can
/// load models and fetch them.
final class MacMeanings: WordMeanings {
    private let list = Mutex<NLEmbedding?>(nil)

    func distances(from word: String, to others: [String]) -> [Double?] {
        list.withLock { list in
            // It takes a moment to open, so it waits for the first search that needs it.
            if list == nil { list = NLEmbedding.wordEmbedding(for: .english) }
            guard let list, list.contains(word) else { return others.map { _ in nil } }
            return others.map { list.contains($0) ? list.distance(between: word, and: $0) : nil }
        }
    }
}
