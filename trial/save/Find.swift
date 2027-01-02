// Where a word stands on a picture of the screen: x and y of its middle, the lowest one.
import AppKit
import Vision
let words = CommandLine.arguments
guard let picture = NSImage(contentsOfFile: words[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { exit(1) }
let look = VNRecognizeTextRequest()
look.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: picture).perform([look])
let size = CGDisplayBounds(CGMainDisplayID()).size
for word in words.dropFirst(2) {
    let found = (look.results ?? []).filter { $0.topCandidates(1).first?.string == word }.min { $0.boundingBox.midY < $1.boundingBox.midY }
    if let box = found?.boundingBox { print(word, Int(box.midX * size.width), Int((1 - box.midY) * size.height)); exit(0) }
}
