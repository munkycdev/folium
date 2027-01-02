import AppKit
import FoundationModels
import NaturalLanguage

// A trial for searching by a description. It draws pictures, asks the model on this Mac for words and a sentence, and
// tries three ways to find a picture by other words. It opens no photo and no file.

@available(macOS 27, *) @Generable struct Tags {
    @Guide(description: "3 to 8 English keywords for what is clearly visible: things, animals, the kind of place, the activity. Singular nouns. No colors. Nothing about how people look.", .maximumCount(8))
    var tags: [String]
}
@available(macOS 27, *) @Generable struct Both {
    @Guide(description: "3 to 8 English keywords for what is clearly visible: things, animals, the kind of place, the activity. Singular nouns. No colors. Nothing about how people look.", .maximumCount(8))
    var tags: [String]
    @Guide(description: "One plain English sentence of at most 25 words: what is there, where, the light, the weather and the sky. Only what is clearly visible. Nothing about how people look.")
    var sentence: String
}
@available(macOS 27, *) @Generable struct Alone {
    @Guide(description: "One plain English sentence of at most 25 words: what is there, where, the light, the weather and the sky. Only what is clearly visible. Nothing about how people look.")
    var sentence: String
}

func over(_ name: String, _ place: String, _ things: [(String, CGFloat, CGFloat, CGFloat)]) -> Scene {
    let back = scenes.first { $0.name == place }!
    return Scene(name: name, hoped: []) { c, w, h in back.draw(c, w, h); for (sign_, size, x, y) in things { sign(sign_, h * size, w * x, h * y) } }
}
// Every thing at every place, so that a question has near misses.
let things = [("dog", "🐕"), ("cat", "🐈"), ("horse", "🐎"), ("car", "🚗"), ("bicycle", "🚲"), ("tent", "⛺️"), ("sailing boat", "⛵️"), ("cake", "🎂")]
let places = ["beach", "forest", "mountains with snow", "city at night", "sunset over the sea"]
let all = places.flatMap { place in things.map { over("\($0.0) / \(place)", place, [($0.1, 0.38, 0.35, 0.05)]) } }
// Other words than the scene's name, as somebody remembers it.
let queries = [
    ("the puppy playing by the ocean", "dog / beach"), ("hound between the trees", "dog / forest"), ("bike in the evening light", "bicycle / sunset over the sea"),
    ("yacht with an orange sky", "sailing boat / sunset over the sea"), ("automobile with skyscrapers after dark", "car / city at night"),
    ("camping below snowy peaks", "tent / mountains with snow"), ("kitten in the woods", "cat / forest"), ("birthday party at the seaside", "cake / beach"),
    ("pony in the hills", "horse / mountains with snow"), ("dog beach", "dog / beach"), ("cycling in town at night", "bicycle / city at night"),
    ("vehicle among pine trees", "car / forest"), ("a horse at dusk", "horse / sunset over the sea"), ("dessert in the forest", "cake / forest"),
]
@available(macOS 27, *) @Generable struct Alike {
    @Guide(description: "The word of the search, as it stands there.") var word: String
    @Guide(description: "Up to 8 other English words that a description of a fitting photo could use in its place: the same thing, its kind, what it is part of. Singular.", .maximumCount(8)) var others: [String]
}
@available(macOS 27, *) @Generable struct Meant {
    @Guide(description: "One entry for each word of the search that names something visible. No entry for little words.", .maximumCount(6)) var words: [Alike]
}

guard #available(macOS 27, *), case .available = SystemLanguageModel.default.availability else { print("NOT VERIFIED: no model"); exit(1) }
func jpeg(_ scene: Scene) -> CGImage { picture(scene, 1024) }
func ask<T: Generable>(_ kind: T.Type, _ scene: Scene, _ question: String) async -> (T?, Duration) {
    let start = ContinuousClock.now
    let session = LanguageModelSession(instructions: "You describe photographs for a photo catalog.")
    let answer = try? await session.respond(generating: kind, options: GenerationOptions(samplingMode: .greedy)) { question; Attachment(jpeg(scene)) }
    return (answer?.content, start.duration(to: .now))
}
var (times, seen): ([String: [Duration]], [(String, [String], String)]) = ([:], [])
for scene in all {
    let (both, second) = await ask(Both.self, scene, "Give keywords for this photo, and describe it.")
    times["both", default: []].append(second)
    seen.append((scene.name, both?.tags ?? [], both?.sentence ?? ""))
    print("\(scene.name): \(both?.tags ?? ["-"]) | \(both?.sentence ?? "-")")
}
for (name, all) in times.sorted(by: { $0.key < $1.key }) { let all = all.sorted(); print("\(name): \(all[all.count / 2]) for the middle one, \(all.last!) at most") }

let words = NLEmbedding.wordEmbedding(for: .english), sentences = NLEmbedding.sentenceEmbedding(for: .english)
print("word vectors: \(words.map { "\($0.dimension), \($0.vocabularySize) words" } ?? "none") | sentence vectors: \(sentences.map { "\($0.dimension)" } ?? "none")")
func parts(_ text: String) -> [String] {
    let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass]); tagger.string = text.lowercased()
    tagger.setLanguage(.english, range: tagger.string!.startIndex..<tagger.string!.endIndex)
    var found: [String] = []
    tagger.enumerateTags(in: tagger.string!.startIndex..<tagger.string!.endIndex, unit: .word, scheme: .lemma, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
        let kind = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass).0
        if [.noun, .verb, .adjective].contains(kind) { found.append(tag.map(\.rawValue) ?? String(tagger.string![range])) }
        return true
    }
    return found
}
// How near a photo is by words: for each word of the question the nearest word of the photo.
func byWords(_ query: String, _ own: [String]) -> Double {
    guard let words else { return 0 }
    let asked = parts(query)
    return asked.map { word in own.map { $0 == word ? 0 : words.distance(between: word, and: $0) }.min() ?? 2 }.reduce(0, +) / Double(max(asked.count, 1))
}
let owns = seen.map { ($0.0, Set(parts($0.2) + $0.1.flatMap(parts))) }
// A word that most photos have says little.
func weight(_ near: [Bool]) -> Double { log(Double(owns.count + 1) / Double(near.filter { $0 }.count + 1)) + 0.1 }
func ranked(_ asked: [String], _ distance: (String, String) -> Double, near: Double) -> [String] {
    var score = [Double](repeating: 0, count: owns.count)
    for word in asked {
        let all = owns.map { own in own.1.map { distance(word, $0) }.min() ?? 1.3 }
        let heavy = weight(all.map { $0 <= near })
        for i in all.indices { score[i] += heavy * min(all[i], 1.3) }
    }
    return score.indices.sorted { (score[$0], $0) < (score[$1], $1) }.map { owns[$0].0 }
}
func vectors(_ a: String, _ b: String) -> Double { a == b ? 0 : words?.distance(between: a, and: b) ?? 2 }
var hits: [String: [Int]] = [:], waits: [Duration] = []
for (query, right) in queries {
    let asked = parts(query)
    let start = ContinuousClock.now
    let session = LanguageModelSession(instructions: "You help somebody to find a photo in a photo catalog by its description.")
    let meant = try? await session.respond(to: "The search: \(query)", generating: Meant.self, options: GenerationOptions(samplingMode: .greedy)).content
    waits.append(start.duration(to: .now))
    var alike: [String: [String]] = [:]
    for entry in meant?.words ?? [] { for word in parts(entry.word) { alike[word, default: []] += entry.others.flatMap(parts) } }
    func model(_ a: String, _ b: String) -> Double { a == b ? 0 : alike[a]?.contains(b) == true ? 0.4 : 1.3 }
    var line = "\(query) → \(right):"
    for (way, order) in [
        ("vectors, all alike", owns.sorted { byWords(query, Array($0.1)) < byWords(query, Array($1.1)) }.map(\.0)),
        ("vectors, rare words count more", ranked(asked, vectors, near: 0.95)),
        ("the model's other words", ranked(asked, model, near: 0.5)),
        ("both", ranked(asked, { min(vectors($0, $1), model($0, $1)) }, near: 0.95)),
        ("only the same words", ranked(asked, { $0 == $1 ? 0 : 1.3 }, near: 0)),
    ] {
        let place = (order.firstIndex(of: right) ?? 98) + 1
        hits[way, default: []].append(place)
        line += "  \(way) \(place)."
    }
    print(line + "\n    \(asked) \(alike)")
}
print("asking the model about a search: \(waits.sorted()[waits.count / 2]) for the middle one, \(waits.max()!) at most")
for (way, places) in hits.sorted(by: { $0.key < $1.key }) { print("\(way): first \(places.filter { $0 == 1 }.count), among three \(places.filter { $0 <= 3 }.count) of \(places.count)") }
for word in ["dog", "ocean", "dramatic", "boat"] { print("near \(word): \(words?.neighbors(for: word, maximumCount: 8).map { "\($0.0) \(String(format: "%.2f", $0.1))" } ?? [])") }
let start = ContinuousClock.now
for _ in 0..<200 { _ = sentences?.vector(for: "a brown dog runs along the beach below a dark and dramatic sky") }
print("200 sentence vectors: \(start.duration(to: .now))")
