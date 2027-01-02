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
    /// then those for one other word, then all.
    static func look(_ view: inout LibraryView, in folium: Folium, by meanings: (any WordMeanings)?) throws -> Wider {
        view.near = []
        var wider = Wider()
        guard !view.search.isEmpty else { return wider }
        let sought = try folium.librarySoughtWords(text: view.search)
        if let meanings, sought.contains(where: { !$0.isCertain }) {
            let library = try folium.libraryWords()
            wider.words = sought.filter { !$0.isCertain }.compactMap { one in
                let near = nearWords(word: one.word, others: library, distances: meanings.distances(from: one.word, to: library))
                return near.isEmpty ? nil : NearWords(word: one.word, near: near)
            }
        }
        let unknown = Set(sought.lazy.filter { !$0.isKnown }.map(\.word))
        switch view.widening {
        case .added: view.near = wider.words
        case .off: break
        case nil:
            guard try count(view, in: folium) == 0 else { return wider }
            let (needed, others) = (wider.words.filter { unknown.contains($0.word) }, wider.words.filter { !unknown.contains($0.word) })
            // Nothing helps a word that nothing has and nothing is near to.
            guard needed.count == unknown.count else { break }
            for near in [needed] + others.map({ needed + [$0] }) + [wider.words] where !near.isEmpty {
                view.near = near
                if try count(view, in: folium) > 0 { return wider }
            }
            view.near = []
        }
        let known = sought.filter(\.isKnown).map(\.word)
        if !known.isEmpty, !unknown.isEmpty, try count(view, in: folium) == 0 {
            var shorter = LibraryView(view.scope)
            (shorter.search, shorter.filters) = (known.joined(separator: " "), view.filters)
            let photos = try count(shorter, in: folium)
            if photos > 0 { wider.shorter = Shorter(search: shorter.search, photos: photos) }
        }
        return wider
    }

    private static func count(_ view: LibraryView, in folium: Folium) throws -> Int {
        try folium.libraryDays(filter: view.filter).reduce(0) { $0 + Int($1.captures) }
    }
}

extension [NearWords] {
    /// "dog, cat for puppy".
    public var said: String { map { "\($0.near.joined(separator: ", ")) for \($0.word)" }.joined(separator: " · ") }
    /// "dog, cat".
    public var words: String { flatMap(\.near).joined(separator: ", ") }
}
