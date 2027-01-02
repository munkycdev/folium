import AppKit
import FoliumKit

// Shows drawn pictures to the model through the app's own file, in the two sizes that Folium keeps (ADR 034).
// It prints what came, and ends with 1 if the model is not there or misses too much.

func jpeg(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) ?? Data()
}

let tagger = BuiltInTagger()
print("plugged in: \(Plug.isIn)\nmodel: \(tagger.name)")
if let obstacle = tagger.obstacle() {
    print("NOT VERIFIED: \(obstacle)")
    exit(1)
}
var isGood = true
for size in [1024, 480] {
    var (hit, asked, times) = (0, 0, [Duration]())
    for scene in scenes {
        let picture = jpeg(picture(scene, size))
        let start = ContinuousClock.now
        let (sight, side) = await tagger.look(at: picture)
        times.append(start.duration(to: .now))
        let words: [String] = if case .words(let words) = sight { words } else { [] }
        let isHit = words.contains { word in scene.hoped.contains { word.lowercased().contains($0) } }
        if !scene.hoped.isEmpty { (asked, hit) = (asked + 1, hit + (isHit ? 1 : 0)) }
        print("\(size) | \(scene.name) | \(side) | \(scene.hoped.isEmpty ? "-" : isHit ? "yes" : "NO") | \(sight)")
    }
    times.sort()
    print("\(size): \(hit) of \(asked) named, \(times[times.count / 2]) for the middle one, \(times.last!) at most")
    isGood = isGood && hit * 5 >= asked * 4
}
let again = await (tagger.look(at: jpeg(picture(scenes[0], 480))).sight, tagger.look(at: jpeg(picture(scenes[0], 480))).sight)
print("the same words again: \(again.0 == again.1)")
print("no picture: \(await tagger.look(at: Data()).sight)")
print(isGood ? "RESULT: PASS" : "RESULT: FAIL")
exit(isGood ? 0 : 1)
