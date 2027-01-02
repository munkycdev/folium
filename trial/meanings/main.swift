import Foundation
import NaturalLanguage

// How near single words are to each other in the list of word meanings of macOS. No photo, no model, no file.
// For words that somebody may search, it prints the nearest of those that photos may have, with the distance and the
// place among all neighbours of the word.
let has = """
airplane airport alley animal apple architecture arch art autumn baby backpack balcony ball balloon band bark barn baseball basket basketball bathroom beach bear bed bedroom bee beer bench berry bicycle bird birthday blanket boat book bottle bowl box branch bread breakfast brick bridge building bus bush butterfly cabin cactus cafe cake camera camp campfire candle canoe canyon car carpet castle cat cathedral cave ceiling chair chicken child church city cliff clock cloud coast coffee computer concert corn cow crab crowd cup curtain dance deer desert desk dessert dinner dirt dock dog dolphin door dress drink drum duck eagle elephant factory farm fence fern ferry festival field fire fireplace fireworks fish fishing flag flower fog food football forest fork fountain fox frog fruit furniture game garage garden gate giraffe glass goat golf grape grass guitar harbor hat hiking hill hockey horse hospital hotel house hut ice iceberg insect island jacket kayak kitchen lake lamp laptop leaf library light lighthouse lightning lion lizard log lunch map market meadow meal meat microphone mirror monkey monument moon moss motorcycle mountain mural museum mushroom music night ocean office orchard owl painting palm parade park parking path pen person phone piano picnic pier pig pillow pine pizza plant plate playground pond pool pumpkin rabbit rail rain rainbow reflection restaurant rice river road rock roof rope rose rug ruins running sailboat salad sand sandwich school sculpture sea seagull seal shadow sheep ship shoe shop sign silhouette skating skiing sky skyline skyscraper sled smoke snake snow snowboard sofa soup spider squirrel stadium stage stairs star station statue storm stove stream street strawberry suitcase sun sunflower sunrise sunset surfing swan swimming table tank tea telescope temple tennis tent theater tiger toy tractor traffic trail train tree truck tulip tunnel turtle umbrella valley vase vegetable vehicle village vineyard violin volcano wall water waterfall wave wedding whale wheel window windmill wine winter wolf wood zebra
""".split(whereSeparator: \.isWhitespace).map(String.init)
let asked = """
puppy hound kitten pony foal lamb yacht automobile bike cycling cyclist ocean seaside shore woods woodland peak peaks snowy snowfall camping campsite dusk dawn evening blossom blossoms party celebration concert gig skyscrapers town downtown highway lorry plane jet aircraft church chapel graveyard statue fall autumnal meal supper noodles cocktail toddler kids family grandma hike climbing waterfalls creek brook thunder misty foggy bird parrot sparrow raptor bug moth reptile amphibian cattle bull playing sleeping jumping swim swimmers surfer boarding skis christmas halloween easter holiday vacation trip couch armchair novel paper guitarist orchestra painting graffiti ruin castle fortress beech rose anna paris toyota red small happy old the camera selfie portrait
penguin submarine helicopter ostrich volleyball dentist igloo chess surgery rocket accordion skeleton trampoline hammock scooter sauna crocodile tornado ballet microscope
""".split(whereSeparator: \.isWhitespace).map(String.init)
guard let list = NLEmbedding.wordEmbedding(for: .english) else { print("NOT VERIFIED: no list"); exit(1) }
print("revision \(list.revision), \(list.vocabularySize) words. Unknown of the photos' words: \(has.filter { !list.contains($0) })")
var start = ContinuousClock.now
var times: [Duration] = []
for word in asked {
    guard list.contains(word) else { print("\(word): unknown"); continue }
    start = .now
    let all = list.neighbors(for: word, maximumCount: 3000)
    times.append(start.duration(to: .now))
    let places = Dictionary(all.enumerated().map { ($1.0, $0 + 1) }, uniquingKeysWith: min)
    let near = has.map { ($0, list.distance(between: word, and: $0)) }.sorted { $0.1 < $1.1 }.prefix(9)
    print("\(word): " + near.map { "\($0.0) \(String(format: "%.2f", $0.1))#\(places[$0.0].map(String.init) ?? "-")" }.joined(separator: ", "))
}
print("3000 neighbours: \(times.sorted()[times.count / 2]) for the middle one, \(times.max()!) at most")
start = .now
var sum = 0.0
for word in asked.prefix(20) { for other in has { sum += list.distance(between: word, and: other) } }
print("\(20 * has.count) distances: \(start.duration(to: .now)) \(sum > 0)")
