import FoliumBindings
import Foundation
import Observation

/// The RAW file of a photo and its other picture, side by side and without any changes. Both are developed from
/// the files themselves: what macOS or a preview shows of a RAW file is mostly the picture that the camera has put into it.
@MainActor
@Observable
public final class FilesBeside {
    /// A picture of a file.
    public struct Shown: Identifiable, Sendable {
        public let id = UUID()
        public let picture: Developed
        /// Whether it has every pixel, or is a quick one.
        public let isWhole: Bool
    }

    public struct Side: Identifiable, Sendable {
        public let file: EditablePhoto
        public fileprivate(set) var shown: Shown?
        /// Why there is no picture.
        public fileprivate(set) var trouble: String?
        public var id: Int64 { file.asset }

        /// "RAW · 6240 × 4160 pixels · without your changes"
        public var words: String {
            let size = shown.flatMap { $0.isWhole ? "\($0.picture.width) × \($0.picture.height) pixels" : nil }
            return [file.isRaw ? "RAW, as Folium develops it" : "As the file is", size, file.hasEdits ? "without your changes" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    public let photo: Int64
    /// The RAW file on the left.
    public private(set) var sides: [Side]
    /// Whether a picture is still on its way. One that waits for its drive is not.
    public private(set) var isBusy = true

    private static let quickSide = 1600
    private let folium: Folium

    /// Nil if the photo has no RAW file with another picture beside it.
    init?(photo: Int64, files: [EditablePhoto], folium: Folium) {
        guard let raw = files.first(where: \.isRaw), let other = files.first(where: { !$0.isRaw }) else { return nil }
        (self.photo, self.folium) = (photo, folium)
        sides = [Side(file: raw), Side(file: other)]
    }

    /// Makes both pictures, and waits for a drive that is away. It ends early when its task is cancelled.
    func develop(with helper: Darkroom.Helper?) async {
        defer { isBusy = false }
        guard let helper else {
            for index in sides.indices { sides[index].trouble = "This build cannot develop photos." }
            return
        }
        let darkroom = Darkroom(helper)
        await withTaskCancellationHandler {
            // A RAW file takes longer, so the other one comes first.
            var open = Array(sides.indices.reversed())
            while !open.isEmpty, !Task.isCancelled {
                isBusy = true
                var away: [Int] = []
                for index in open where !Task.isCancelled {
                    if await !develop(index, in: darkroom) { away.append(index) }
                }
                open = away
                isBusy = false
                if !open.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            }
            await darkroom.close()
        } onCancel: {
            Task { await darkroom.close() }
        }
    }

    /// Returns false if the file is away.
    private func develop(_ index: Int, in darkroom: Darkroom) async -> Bool {
        let (folium, photo, file) = (folium, photo, sides[index].file)
        let content = try? await Task.detached { try folium.readToEdit(capture: photo, asset: file.asset) }.value
        switch content {
        case .read(let bytes):
            sides[index].trouble = nil
            do {
                try await darkroom.open(bytes, isRaw: file.isRaw)
                if let quick = try await darkroom.show(Adjustments(), longSide: Self.quickSide) {
                    sides[index].shown = Shown(picture: quick, isWhole: false)
                }
                sides[index].shown = Shown(picture: try await darkroom.finish(Adjustments()), isWhole: true)
            } catch {
                (sides[index].shown, sides[index].trouble) = (nil, "\(file.name) cannot be developed. Its type or its camera is not known yet, or the file is damaged.")
            }
        case .away:
            sides[index].trouble = file.at == .nowhere ? "\(file.name) is not on the archive drive yet."
                : "Connect the archive drive to see \(file.name)."
            return false
        case .changed:
            sides[index].trouble = "\(file.name) is not the file that Folium knows. Another program may have changed it. Folium has not touched it."
        case .unreadable, nil:
            sides[index].trouble = "\(file.name) could not be read."
        }
        return true
    }
}

extension EditModel {
    /// The RAW file of a photo and its other picture, or nil if it does not have both.
    public func filesBeside(of photo: Int64) async -> FilesBeside? {
        let folium = folium
        let files = try? await Task.detached { try folium.filesToEdit(capture: photo) }.value
        return files.flatMap { FilesBeside(photo: photo, files: $0, folium: folium) }
    }

    /// Makes the pictures of both files. No version is finished meanwhile, because two helpers would share the memory.
    public func develop(_ beside: FilesBeside) async {
        lent += 1
        stopFinishing()
        await beside.develop(with: helper)
        lent -= 1
        finishVersions()
    }
}
