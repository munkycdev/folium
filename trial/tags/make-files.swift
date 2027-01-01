import AppKit
import ImageIO

/// Writes made up files into a new folder, to try how look.swift reads a folder.
@main struct Files {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1]), more = folder.appendingPathComponent("more")
        try FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        func save(_ s: Int, _ name: String, _ type: String, turned: Int = 1) {
            let to = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, type as CFString, 1, nil)!
            CGImageDestinationAddImage(to, picture(scenes[s], 2400), [kCGImagePropertyOrientation: turned] as CFDictionary); print(name, CGImageDestinationFinalize(to))
        }
        save(0, "dog.jpg", "public.jpeg"); save(5, "bicycle.heic", "public.heic"); save(7, "more/pizza.PNG", "public.png"); save(6, "more/flowers turned.jpg", "public.jpeg", turned: 6); save(13, "forest.tiff", "public.tiff")
        try Data("not a picture".utf8).write(to: folder.appendingPathComponent("broken.jpg")); try Data("x".utf8).write(to: folder.appendingPathComponent("clip.mov"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.jpg"), withDestinationURL: folder.appendingPathComponent("dog.jpg"))
    }
}
