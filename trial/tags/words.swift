import AppKit
import Vision

@main struct Words {
    static func main() async throws {
        let request = ClassifyImageRequest()
        print("REVISION", request.revision, "WORDS", request.supportedIdentifiers.count)
        print("ALL", request.supportedIdentifiers.joined(separator: ","))
        for long in [320, 1024, 2400] {
            var took: [Double] = []
            for s in scenes {
                let image = picture(s, long), clock = ContinuousClock(), start = clock.now
                let found = try await request.perform(on: image); took.append(ms(clock.now - start))
                func list(_ f: [ClassificationObservation]) -> String { f.sorted { $0.confidence > $1.confidence }.prefix(10).map { "\($0.identifier) \(String(format: "%.2f", $0.confidence))" }.joined(separator: ", ") }
                print("\(long) | \(s.name) | sure(0.9): \(list(found.filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) })) | fairly(0.7): \(list(found.filter { $0.hasMinimumRecall(0.01, forPrecision: 0.7) })) | top: \(list(Array(found.sorted { $0.confidence > $1.confidence }.prefix(4))))")
            }
            print("TIME \(long): first \(Int(took[0])) ms, median \(String(format: "%.1f", took.sorted()[took.count / 2])) ms, max of the rest \(Int(took.dropFirst().max()!)) ms")
        }
        let images = scenes.map { picture($0, 1024) }, clock = ContinuousClock()
        for width in [1, 2, 4] {
            let start = clock.now
            try await withThrowingTaskGroup(of: Void.self) { g in
                for lane in 0..<width { g.addTask { for i in stride(from: lane, to: 200, by: width) { _ = try await ClassifyImageRequest().perform(on: images[i % images.count]) } } }
                try await g.waitForAll()
            }
            print("SPEED \(width) at once: \(String(format: "%.1f", ms(clock.now - start) / 200)) ms for each of 200")
        }
        var u = rusage(); getrusage(RUSAGE_SELF, &u); print("MEMORY at most \(u.ru_maxrss / 1_048_576) MB, processor \(u.ru_utime.tv_sec) s")
    }
}
