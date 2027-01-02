import FoliumKit
import Foundation

// Asks macOS's list of word meanings through Folium's own file about words that were measured before (ADR 043).
let meanings = MacMeanings()
let library = ["dog", "cat", "sea", "sailboat", "snow", "road", "table", "xqzzy"]
var ok = true
for (word, nearest) in [("puppy", "dog"), ("kitten", "cat"), ("ocean", "sea"), ("yacht", "sailboat"), ("snowfall", "snow"), ("highway", "road")] {
    let far = meanings.distances(from: word, to: library)
    let first = zip(library, far).compactMap { other, far in far.map { (other, $0) } }.min { $0.1 < $1.1 }
    let isRight = first?.0 == nearest && first!.1 <= 0.93 && far.last! == nil
    ok = ok && isRight
    print("\(isRight ? "pass" : "FAIL") \(word): \(first.map { "\($0.0) \(String(format: "%.2f", $0.1))" } ?? "nothing")")
}
let unknown = meanings.distances(from: "xqzzy", to: library).allSatisfy { $0 == nil }
print("\(unknown ? "pass" : "FAIL") a word that is none")
let began = ContinuousClock.now
_ = meanings.distances(from: "puppy", to: (0..<5000).map { library[$0 % library.count] })
print("5,000 distances: \(began.duration(to: .now))")
exit(ok && unknown ? 0 : 1)
