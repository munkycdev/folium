import AppKit
import FoundationModels
import ImageIO
import NaturalLanguage
import SwiftUI
import Vision

/// Shows what macOS says about photos in a folder that a person picks. macOS lets this program read only that folder, write
/// nothing there and use no network (look.plist). It keeps nothing: what it shows is gone when its window closes.

@Generable struct Tags {
    @Guide(description: "3 to 8 English keywords for what is clearly visible: things, animals, the kind of place, the activity. Singular nouns. No colors.")
    var tags: [String]
}

struct Row: Identifiable {
    let id: Int, name: String, image: CGImage
    var quick: [String] = [], careful: [String]?, note = ""
}

enum Found { case photo(URL), other, cloud }

/// What a file is, from its entry alone. A file whose content is still in a cloud is never opened, because that would load it.
func kind(_ url: URL) -> Found? {
    var s = stat()
    guard lstat(url.path, &s) == 0 else { return .other }
    if s.st_mode & S_IFMT == S_IFDIR { return nil }
    guard s.st_mode & S_IFMT == S_IFREG else { return .other }
    if s.st_flags & 0x4000_0000 != 0 { return .cloud }
    let known = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "dng", "arw", "nef", "raf", "cr2", "cr3", "orf", "rw2"]
    return known.contains(url.pathExtension.lowercased()) ? .photo(url) : .other
}

/// At most `limit` photos from all over the folder, and how many files were left alone.
func photos(in folder: URL, limit: Int) -> (chosen: [URL], all: Int, other: Int, cloud: Int) {
    var all: [URL] = [], other = 0, cloud = 0, seen = 0
    let list = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
    while let url = list?.nextObject() as? URL, seen < 20_000 {
        seen += 1
        switch kind(url) { case .photo(let u): all.append(u); case .other: other += 1; case .cloud: cloud += 1; case nil: break }
    }
    all.sort { $0.path < $1.path }
    let step = max(1, Double(all.count) / Double(limit))
    return (stride(from: 0, to: Double(all.count), by: step).prefix(limit).map { all[Int($0)] }, all.count, other, cloud)
}

/// The picture at most 1024 pixels long, turned upright.
func read(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
}

func quick(_ image: CGImage) async throws -> [String] {
    try await ClassifyImageRequest().perform(on: image)
        .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.8) && $0.confidence >= 0.2 }
        .sorted { $0.confidence > $1.confidence }.prefix(8).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
}

let colors: Set<String> = ["black", "white", "red", "green", "blue", "yellow", "orange", "purple", "pink", "brown", "gray", "grey", "gold", "silver"]
/// One form for each word, so that "trees" and "tree" are one tag.
func plain(_ words: [String]) -> [String] {
    var out: [String] = []
    for word in words {
        let text = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text; tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        var parts: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma, options: [.omitWhitespace]) { tag, range in parts.append(tag?.rawValue ?? String(text[range])); return true }
        // Only the last word of "palm trees" has a plural.
        let one = parts.isEmpty ? text : (text.split(separator: " ").dropLast().map(String.init) + [parts.last!]).joined(separator: " ")
        if !one.isEmpty, !colors.contains(one), !out.contains(one) { out.append(one) }
    }
    return Array(out.prefix(8))
}

func careful(_ image: CGImage) async throws -> [String] {
    let session = LanguageModelSession(instructions: "You give keywords to photographs for a photo catalog.")
    let answer = try await session.respond(generating: Tags.self, options: GenerationOptions(sampling: .greedy)) { "Give keywords for this photo."; Attachment(image) }
    return plain(answer.content.tags)
}

func seconds(_ d: Duration) -> Double { ms(d) / 1000 }

@MainActor @Observable final class Look {
    var rows: [Row] = []
    var line = ""
    var quickTime = 0.0
    var carefulTime = 0.0
    var running = false
    var asked = 0
    var ready: String? { if case .available = SystemLanguageModel.default.availability { nil } else { "The careful way is not available: \(SystemLanguageModel.default.availability)" } }

    func run(_ folder: URL?) async {
        running = true; rows = []; quickTime = 0; carefulTime = 0; asked = 0
        defer { running = false }
        var bad = 0
        if let folder {
            let opened = folder.startAccessingSecurityScopedResource()
            defer { if opened { folder.stopAccessingSecurityScopedResource() } }
            line = "Looking for photos…"
            let found = await Task.detached { photos(in: folder, limit: 60) }.value
            for url in found.chosen {
                if let image = await Task.detached(operation: { read(url) }).value { await add(url.lastPathComponent, image) } else { bad += 1 }
                line = "\(rows.count) of \(found.chosen.count) photos"
            }
            line = "\(rows.count) photos shown, spread over \(found.all) in the folder."
            if bad > 0 { line += " \(bad) could not be read." }
            if found.other > 0 { line += " \(found.other) other files were left out." }
            if found.cloud > 0 { line += " \(found.cloud) files are still in a cloud and were not opened." }
        } else {
            for s in scenes { await add(s.name, picture(s, 1024)) }
            line = "\(rows.count) drawn pictures"
        }
        for i in rows.indices where ready == nil {
            let start = ContinuousClock.now, image = rows[i].image
            do { rows[i].careful = try await careful(image) } catch { rows[i].careful = []; rows[i].note = "macOS gave no answer" }
            carefulTime += seconds(.now - start); asked += 1
        }
    }

    private func add(_ name: String, _ image: CGImage) async {
        var row = Row(id: rows.count, name: name, image: image)
        let start = ContinuousClock.now
        do { row.quick = try await quick(image) } catch { row.note = "The quick way failed" }
        quickTime += seconds(.now - start); rows.append(row)
    }
}

struct Chips: View {
    let title: String, words: [String]?, note: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(words.map { $0.isEmpty ? (note.isEmpty ? "nothing it is sure of" : note) : $0.joined(separator: "  ·  ") } ?? "…").font(.title3).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct Page: View {
    @State var look = Look()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Choose a folder of photos…") { choose() }.buttonStyle(.borderedProminent)
                Button("Show drawn pictures") { Task { await look.run(nil) } }
                if look.running { ProgressView().controlSize(.small) }
                Text(look.line).foregroundStyle(.secondary)
                Spacer()
            }.disabled(look.running)
            Text("This window can only read the folder you choose. It has no network, changes nothing and keeps nothing once you close it.").font(.callout).foregroundStyle(.secondary)
            if let missing = look.ready { Text(missing).foregroundStyle(.orange) }
            if !look.rows.isEmpty {
                Text("Quick: \(String(format: "%.0f", look.quickTime / Double(look.rows.count) * 1000)) ms a photo" + (look.asked > 0 ? "    Careful: \(String(format: "%.1f", look.carefulTime / Double(look.asked))) s a photo, \(look.asked) of \(look.rows.count) done" : "")).font(.callout.monospacedDigit())
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(look.rows) { row in
                        HStack(alignment: .top, spacing: 18) {
                            VStack(alignment: .leading, spacing: 4) {
                                Image(decorative: row.image, scale: 1).resizable().scaledToFit().frame(width: 240, height: 180)
                                Text(row.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 240, alignment: .leading)
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                Chips(title: "QUICK", words: row.quick, note: row.note)
                                Chips(title: "CAREFUL", words: look.ready == nil ? row.careful : [], note: look.ready == nil ? row.note : "not available")
                            }
                        }
                        Divider()
                    }
                }
            }
        }.padding(20).frame(minWidth: 820, minHeight: 560)
            .task { if CommandLine.arguments.contains("--drawn") { await look.run(nil); print("DRAWN", look.rows.count, look.asked) } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.message = "Folium's trial only reads in this folder."; panel.prompt = "Look"
        if panel.runModal() == .OK, let url = panel.url { Task { await look.run(url) } }
    }
}

@main struct Start {
    // Not async: the window would then run inside a job of the main queue, and nothing else there would ever get its turn.
    @MainActor static func main() {
        // What is only in a cloud stays there: reading it fails, and nothing is fetched.
        guard setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else { exit(1) }
        // For the trial with made up files, without a window: look --print FOLDER
        if let at = CommandLine.arguments.firstIndex(of: "--print"), CommandLine.arguments.count > at + 1 {
            Task {
            let found = photos(in: URL(fileURLWithPath: CommandLine.arguments[at + 1]), limit: 60)
            print("FOUND \(found.chosen.count) of \(found.all), other \(found.other), cloud \(found.cloud)")
            for url in found.chosen {
                guard let image = read(url) else { print(url.lastPathComponent, "| cannot be read"); continue }
                let a = (try? await quick(image)) ?? ["failed"], b: [String]
                do { b = try await careful(image) } catch { b = ["no answer"] }
                print("\(url.lastPathComponent) | \(image.width)x\(image.height) | \(a.joined(separator: ", ")) | \(b.joined(separator: ", "))")
            }
            exit(0)
            }
            dispatchMain()
        } else { Looking.main() }
    }
}

struct Looking: App { var body: some SwiftUI.Scene { Window("What macOS recognises", id: "look") { Page() } } }
