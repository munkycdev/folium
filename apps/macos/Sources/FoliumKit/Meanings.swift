/// A list that says how near the meanings of two words are (ADR 043). It gets single words and nothing else.
public protocol WordMeanings: Sendable {
    /// How far a word is from each of the others. Nil for one that the list does not know.
    func distances(from word: String, to others: [String]) -> [Double?]
}
