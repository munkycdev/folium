import CoreGraphics
import FoliumKit
import Foundation
import ImageIO

#if compiler(>=6.4)
    import FoundationModels

    /// What the model fills in.
    @available(macOS 27, *)
    @Generable
    struct SeenInPicture {
        @Guide(description: "3 to 8 English keywords for what is clearly visible: things, animals, the kind of place, the activity. Singular nouns. No colors. No words that are written in the picture. Nothing about how people look.",
               .maximumCount(8))
        var tags: [String]
    }
#endif

/// The language model that macOS has on this Mac (ADR 034). This is the one file that may use it, and the guard keeps it by
/// its checksum (Dave, 1 January 2027). It gets a small picture and nothing else about a photo. The picture stays on this
/// Mac: the model of the same maker that runs on servers is another class, and the guard refuses its name everywhere.
struct BuiltInTagger: Tagger {
    /// Goes up when the question changes, because other words come then.
    private static let edition = 1
    private static let side = 1024

    var name: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let macOS = "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        #if compiler(>=6.4)
            if #available(macOS 27, *) { return "\(SystemLanguageModel.default.variant.displayName), \(macOS), question \(Self.edition)" }
        #endif
        return macOS
    }

    func obstacle() -> TaggingObstacle? {
        #if compiler(>=6.4)
            guard #available(macOS 27, *) else { return .oldSystem }
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return .unsuitableMac
            case .unavailable(.appleIntelligenceNotEnabled): return .switchedOff
            case .unavailable(.modelNotReady): return .notReady
            case .unavailable: return .unknown
            }
        #else
            return .oldSystem
        #endif
    }

    func look(at jpeg: Data) async -> (sight: Sight, side: Int) {
        #if compiler(>=6.4)
            guard #available(macOS 27, *) else { return (.later, 0) }
            guard let picture = Self.picture(jpeg) else { return (.failed, 0) }
            let side = max(picture.width, picture.height)
            do {
                // A session of its own, so that no picture has a say about the next.
                let session = LanguageModelSession(instructions: "You give keywords to photographs for a photo catalog.")
                let answer = try await session.respond(generating: SeenInPicture.self, options: GenerationOptions(samplingMode: .greedy)) {
                    "Give keywords for this photo."
                    Attachment(picture)
                }
                return (.words(answer.content.tags), side)
            } catch LanguageModelError.guardrailViolation, LanguageModelError.refusal {
                return (.refused, side)
            } catch LanguageModelError.contextSizeExceeded, LanguageModelError.unsupportedTranscriptContent {
                return (.failed, side)
            } catch {
                return (.later, side)
            }
        #else
            return (.later, 0)
        #endif
    }

    private static func picture(_ jpeg: Data) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }
}
