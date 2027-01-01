import AppKit
import FoundationModels

@available(macOS 27.0, *)
@Generable struct Tags { @Guide(description: "3 to 8 short English keywords, singular nouns, lower case, only for what is clearly visible") var tags: [String] }

@main struct Model {
    static func main() async throws {
        guard #available(macOS 27.0, *) else { print("needs macOS 27"); return }
        print("AVAILABILITY", SystemLanguageModel.default.availability)
        guard case .available = SystemLanguageModel.default.availability else { return }
        for s in scenes {
            let image = picture(s, 1024), clock = ContinuousClock(), start = clock.now
            do {
                let session = LanguageModelSession(instructions: "You give keywords to photographs for a photo catalog.")
                let answer = try await session.respond(generating: Tags.self) { "Give keywords for this photo."; Attachment(image) }
                print("\(s.name) | \(Int(ms(clock.now - start))) ms | \(answer.content.tags.joined(separator: ", "))")
            } catch { print("\(s.name) | \(Int(ms(clock.now - start))) ms | ERROR \(error)") }
        }
    }
}
