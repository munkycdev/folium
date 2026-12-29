import FoliumKit
import ImageIO
import SwiftUI

extension EnvironmentValues {
    /// Whether the photos are the copies of a first look, which nobody may take for archived ones.
    @Entry var isFirstLook = false
}

/// Starts Folium on a disk image that `tools/first_look.py` has mounted, for reading only (ADR 024).
@MainActor
enum FirstLookStart {
    /// The folder of the trial, after `--first-look`.
    static let folder: String? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--first-look") else { return nil }
        return flag + 1 < arguments.count ? arguments[flag + 1] : ""
    }()

    private static let start = ContinuousClock.now

    /// Opens the image. What does not fit ends the app, in words that hold no name.
    static func open(_ folder: String) -> Folium {
        _ = start
        do {
            let folium = try Folium.firstLook(folder: folder)
            // These take pictures of the window and print what is in it. A scene would add photos that somebody made up.
            let isWatched = Acceptance.requested != nil || Snapshot.isRequested || CommandLine.arguments.contains("--accept")
            guard !CommandLine.arguments.contains("--show"), !isWatched || folium.isAllSynthetic() else {
                stop("A check may not look at real photos.")
            }
            return folium
        } catch {
            stop(error.sentence)
        }
    }

    private static func stop(_ why: String) -> Never {
        print("FOLIUM-FIRST-LOOK REFUSED " + why)
        exit(1)
    }

    /// Reads the image, makes all pictures, and prints what was read rightly.
    static func play(on models: Models) async {
        let library = models.library
        // A Mac that nobody touches for some minutes would go to sleep in the middle.
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "A first look at photos")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        models.importer.startWork()
        await models.importer.settleDrive()
        await library.reload()
        repeat {
            await library.makeThumbnails()
            try? await Task.sleep(for: .milliseconds(20))
        } while library.isMakingThumbnails
        let pictures = ContinuousClock.now - start
        await library.reload()
        guard Acceptance.requested == nil else { return }
        await library.makePreviews()
        // Without the pools, 50 large pictures could stay in memory together.
        let look = FirstLook(folium: library.folium, helper: .ofThisApp, examine: { data in autoreleasepool { facts(data) } },
                             enlarge: { data in autoreleasepool { shrink(data, to: 2560) } })
        let isComplete = await Task.detached {
            do {
                try await look.report(picturesAfter: pictures) { done, all in
                    print("FOLIUM-FIRST-LOOK-AT \(done) \(all)")
                    fflush(stdout)
                } say: { lines in
                    for line in lines { print("FOLIUM-FIRST-LOOK " + line) }
                    fflush(stdout)
                }
                return true
            } catch {
                return false
            }
        }.value
        guard isComplete else {
            print("FOLIUM-FIRST-LOOK The table could not be finished. Quit Folium with Command-Q, and the copies are compared once more.")
            fflush(stdout)
            return
        }
        print("FOLIUM-FIRST-LOOK-DONE")
        fflush(stdout)
        library.say("The first look is complete. Its table is in the window where you started it.")
    }

    /// What macOS reads from a picture.
    nonisolated static func facts(_ data: Data) -> SystemFacts? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = all[kCGImagePropertyPixelWidth] as? Int, let height = all[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = all[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        // "2026:12:20 07:00:00"
        let parts = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)?.split(separator: " ") ?? []
        let captured = parts.count == 2 ? parts[0].replacingOccurrences(of: ":", with: "-") + "T" + parts[1] : nil
        var place: SIMD2<Double>?
        if let north = gps[kCGImagePropertyGPSLatitude] as? Double, let east = gps[kCGImagePropertyGPSLongitude] as? Double {
            place = SIMD2(gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -north : north,
                          gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -east : east)
        }
        func text(_ value: Any?) -> String? {
            (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).nonEmpty
        }
        // From five on, the camera was held on its side.
        let isTurned = (all[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return SystemFacts(captured: captured, camera: text(tiff[kCGImagePropertyTIFFModel]),
                           lens: text(exif[kCGImagePropertyExifLensModel]), place: place,
                           shape: .init(width: isTurned ? height : width, height: isTurned ? width : height), longest: max(width, height))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Stays under every page of a first look.
struct FirstLookLine: View {
    static let words = "Temporary copies. Nothing here is archived. Keep your originals."

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Palette.copper).frame(width: 6, height: 6)
            Text("First look").font(.ui(12, .semibold))
            Text(Self.words).font(.ui(12)).foregroundStyle(Palette.soft)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(Palette.drive)
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
        .accessibilityElement(children: .combine)
        .part("first-look")
    }
}

extension Asking {
    /// What a first look does not have, because it only reads its image.
    var isNotInFirstLook: Bool {
        switch self {
        case .sources, .archive, .identical, .undated, .export, .map: true
        default: false
        }
    }
}

/// Opens in place of everything that a first look does not have.
struct FirstLookDialog: View {
    let asking: Asking
    let close: () -> Void

    var body: some View {
        DialogHead(eyebrow: "First look", title: "Folium only reads here", close: close)
        if case .map = asking {
            Words("A first look stays offline, so it takes no MapTiler key. You can enter it in the normal Folium.").padding(.top, 12)
        }
        Words(FirstLookLine.words + " Stars, albums and edits stay in the catalog of this first look.").padding(.top, 12)
        Words("Import, sources, archive, export and the online map are not part of a first look.").padding(.top, 8)
        Finish(title: "Done", sign: .check, action: close).padding(.top, 20)
    }
}
