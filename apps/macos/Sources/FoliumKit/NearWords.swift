import FoliumBindings
import Foundation

/// A list that says how near the meanings of two words are (ADR 043). It gets single words and nothing else.
public protocol WordMeanings: Sendable {
    /// How far a word is from each of the others. Nil for one that the list does not know.
    func distances(from word: String, to others: [String]) -> [Double?]
}

/// What a search could find besides what has its words as they stand.
public struct Wider: Equatable, Sendable {
    /// The same search without the words that nothing in the library has.
    public struct Shorter: Equatable, Sendable {
        public let search: String
        public let photos: Int
    }

    /// The near words of all its words. Empty without any.
    public internal(set) var words: [NearWords] = []
    /// Offered if there is nothing else.
    public internal(set) var shorter: Shorter?

    public init() {}

    /// Looks for near words, and gives the view those that count. They are as few as possible: those for words that nothing has,
    /// then those for one other word, then all. Returns the days of what is found too, which have to be counted for this.
    static func look(_ view: inout LibraryView, in folium: Folium, by meanings: (any WordMeanings)?) throws -> (Wider, [LibraryDay]) {
        view.near = []
        var wider = Wider()
        let asItStands = try days(view, in: folium)
        let isFound = !asItStands.isEmpty
        // Without a list there is nothing to add to what was found.
        guard !view.search.isEmpty, !isFound || meanings != nil else { return (wider, asItStands) }
        let sought = try folium.librarySoughtWords(text: view.search)
        if let meanings, sought.contains(where: { !$0.isCertain }) {
            let library = try folium.libraryWords()
            let distances = sought.map { $0.isCertain ? [] : meanings.distances(from: $0.word, to: library) }
            wider.words = zip(sought, nearWords(search: sought.map(\.word), others: library, distances: distances))
                .compactMap { $1.isEmpty ? nil : NearWords(word: $0.word, near: $1) }
        }
        if view.widening == .added {
            view.near = wider.words
            let found = try days(view, in: folium)
            if !found.isEmpty { return (wider, found) }
        } else if isFound {
            return (wider, asItStands)
        }
        let unknown = Set(try sought.map(\.word).filter { try !folium.libraryHasWord(word: $0) })
        let helped = Set(wider.words.map(\.word))
        if view.widening == nil {
            let (needed, others) = (wider.words.filter { unknown.contains($0.word) }, wider.words.filter { !unknown.contains($0.word) })
            // Nothing helps a word that nothing has and nothing is near to.
            let steps = unknown.isSubset(of: helped) ? [needed] + others.map { needed + [$0] } + [wider.words] : []
            for near in steps where !near.isEmpty {
                try Task.checkCancellation()
                view.near = near
                let found = try days(view, in: folium)
                if !found.isEmpty { return (wider, found) }
            }
            // To add them by hand would find nothing either.
            (view.near, wider.words) = ([], [])
        }
        // First without what nothing is near to, and then without all that nothing has.
        let words = sought.map(\.word)
        for kept in [words.filter { !unknown.contains($0) || view.widening != .off && helped.contains($0) }, words.filter { !unknown.contains($0) }]
        where !kept.isEmpty && kept.count < words.count && wider.shorter == nil {
            try Task.checkCancellation()
            var shorter = LibraryView(view.scope)
            (shorter.search, shorter.filters) = (kept.joined(separator: " "), view.filters)
            let photos = try look(&shorter, in: folium, by: meanings).1.reduce(0) { $0 + Int($1.captures) }
            if photos > 0 { wider.shorter = Shorter(search: shorter.search, photos: photos) }
        }
        return (wider, [])
    }

    private static func days(_ view: LibraryView, in folium: Folium) throws -> [LibraryDay] { try folium.libraryDays(filter: view.filter) }
}

extension [NearWords] {
    /// "dog, cat for puppy".
    public var said: String { map { "\($0.near.joined(separator: ", ")) for \($0.word)" }.joined(separator: " · ") }
    /// "dog, cat".
    public var words: String { flatMap(\.near).joined(separator: ", ") }
}
