import AVFoundation
import ImageIO
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func trouble(_ e: Error) -> String { let n = e as NSError; return "\(n.domain) \(n.code) \(n.userInfo[NSUnderlyingErrorKey] ?? "")" }
for name in try! FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
    let file = folder.appendingPathComponent(name)
    if name.hasSuffix("exr") {
        let source = CGImageSourceCreateWithData(try! Data(contentsOf: file) as CFData, nil)!
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary
        let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        let whole = CGImageSourceCreateImageAtIndex(source, 0, nil)
        print("GOT", name, CGImageSourceGetStatus(source).rawValue, CGImageSourceGetType(source) ?? "no type" as CFString, "small:", small.map { "\($0.width) bits \($0.bitsPerComponent)" } ?? "none", "whole:", whole.map { "\($0.width) bits \($0.bitsPerComponent)" } ?? "none")
    } else if name.hasSuffix("avi") || name.hasSuffix("mov") {
        let asset = AVURLAsset(url: file)
        do {
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let generator = AVAssetImageGenerator(asset: asset)
            do { let p = try await generator.image(at: .zero).image; print("GOT", name, playable, tracks.count, "image", p.width) }
            catch { print("GOT", name, playable, tracks.count, trouble(error)) }
        } catch { print("GOT", name, trouble(error)) }
    }
}
