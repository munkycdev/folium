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
let more = [
    over("dog on the beach", "beach", [("🐕", 0.35, 0.35, 0.05)]), over("dog in the forest", "forest", [("🐕", 0.35, 0.4, 0.02)]),
    over("bicycle at sunset", "sunset over the sea", [("🚲", 0.4, 0.15, 0.1)]), over("sailing boat at sunset", "sunset over the sea", [("⛵️", 0.3, 0.6, 0.35)]),
    over("car in the city at night", "city at night", [("🚗", 0.3, 0.3, 0.02)]), over("tent in the mountains", "mountains with snow", [("⛺️", 0.35, 0.4, 0.05)]),
]
let all = scenes.filter { !["nothing but black", "noise", "page of text"].contains($0.name) } + more
// Other words than the scene's name, as somebody remembers it.
let queries = [
    ("the puppy playing by the ocean", "dog on the beach"), ("hound between the trees", "dog in the forest"), ("bike in the evening light", "bicycle at sunset"),
    ("yacht with an orange sky", "sailing boat at sunset"), ("automobile with skyscrapers after dark", "car in the city at night"), ("camping below snowy peaks", "tent in the mountains"),
    ("kitten in a meadow", "cat"), ("birthday dessert", "cake"), ("parents with their kid", "family"), ("blossoms in spring", "flowers"), ("tropical holiday with palm trees", "beach"), ("woods of pine", "forest"),
]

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
    let (tags, first) = await ask(Tags.self, scene, "Give keywords for this photo.")
    let (both, second) = await ask(Both.self, scene, "Give keywords for this photo, and describe it.")
    let (alone, third) = await ask(Alone.self, scene, "Describe this photo.")
    times["tags", default: []].append(first); times["both", default: []].append(second); times["sentence", default: []].append(third)
    seen.append((scene.name, both?.tags ?? [], both?.sentence ?? ""))
    print("\(scene.name)\n  tags:  \(tags?.tags ?? ["-"])\n  both:  \(both?.tags ?? ["-"]) | \(both?.sentence ?? "-")\n  alone: \(alone?.sentence ?? "-")")
}
for (name, all) in times.sorted(by: { $0.key < $1.key }) { let all = all.sorted(); print("\(name): \(all[all.count / 2]) for the middle one, \(all.last!) at most") }

let words = NLEmbedding.wordEmbedding(for: .english), sentences = NLEmbedding.sentenceEmbedding(for: .english)
print("word vectors: \(words.map { "\($0.dimension), \($0.vocabularySize) words" } ?? "none") | sentence vectors: \(sentences.map { "\($0.dimension)" } ?? "none")")
func parts(_ text: String) -> [String] {
    let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass]); tagger.string = text.lowercased()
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
var hits: [String: [Int]] = [:]
for (query, right) in queries {
    var line = "\(query) → \(right):"
    for (way, score) in [
        ("sentence vectors", { (s: (String, [String], String)) in sentences?.distance(between: query, and: s.2.lowercased()) ?? 9 }),
        ("words of sentence and tags", { s in byWords(query, parts(s.2) + s.1.flatMap(parts)) }),
        ("words of tags", { s in byWords(query, s.1.flatMap(parts)) }),
    ] as [(String, ((String, [String], String)) -> Double)] {
        let order = seen.sorted { score($0) < score($1) }
        let place = (order.firstIndex { $0.0 == right } ?? 98) + 1
        hits[way, default: []].append(place)
        line += "  \(way) \(place)."
    }
    print(line + "  [\(parts(query))]")
}
for (way, places) in hits.sorted(by: { $0.key < $1.key }) { print("\(way): first \(places.filter { $0 == 1 }.count), among three \(places.filter { $0 <= 3 }.count) of \(places.count)") }
for word in ["dog", "ocean", "dramatic", "boat"] { print("near \(word): \(words?.neighbors(for: word, maximumCount: 8).map { "\($0.0) \(String(format: "%.2f", $0.1))" } ?? [])") }
let start = ContinuousClock.now
for _ in 0..<200 { _ = sentences?.vector(for: "a brown dog runs along the beach below a dark and dramatic sky") }
print("200 sentence vectors: \(start.duration(to: .now))")
