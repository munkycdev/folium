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
    }

    public struct Side: Identifiable, Sendable {
        public let file: EditablePhoto
        /// The whole photo with as many pixels as its frame needs.
        public fileprivate(set) var shown: Shown?
        /// The same with every pixel, for its actual size.
        public fileprivate(set) var whole: Shown?
        /// Why there is no picture.
        public fileprivate(set) var trouble: String?
        /// Whether it waits for a drive that is away.
        fileprivate var isAway = false
        public var id: Int64 { file.asset }
        fileprivate var isDone: Bool { whole != nil || trouble != nil && !isAway }

        /// "RAW, as Folium develops it · 6240 × 4160 pixels · without your changes"
        public var words: String {
            let size = whole.map { "\($0.picture.width) × \($0.picture.height) pixels" }
            return [file.isRaw ? "RAW, as Folium develops it" : "As the file is", size, file.hasEdits ? "without your changes" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    public let photo: Int64
    /// The RAW file on the left.
    public private(set) var sides: [Side]
    /// Whether a picture is on its way. One that waits for its drive is not.
    public private(set) var isBusy = true
    var isDone: Bool { sides.allSatisfy(\.isDone) }

    /// Two frames of Compare on a large screen have fewer.
    private static let side = 1600
    private let folium: Folium
    /// The side that the helper has open.
    private var open: Int?

    /// Nil if the photo has no RAW file with another picture beside it.
    init?(photo: Int64, files: [EditablePhoto], folium: Folium) {
        guard let raw = files.first(where: \.isRaw), let other = files.first(where: { !$0.isRaw }) else { return nil }
        (self.photo, self.folium) = (photo, folium)
        sides = [Side(file: raw), Side(file: other)]
    }

    /// Makes what is missing of both pictures, and gives the memory back. It ends early when its task is cancelled.
    func develop(with helper: Darkroom.Helper?) async {
        isBusy = true
        defer { isBusy = false }
        guard let helper else {
            for index in sides.indices { sides[index].trouble = "This build cannot develop photos." }
            return
        }
        let darkroom = Darkroom(helper)
        await withTaskCancellationHandler {
            // Both are there soon. The other file takes less time, and all pixels take the longest.
            for (index, isWhole) in [(1, false), (0, false), (0, true), (1, true)] {
                do { try await develop(index, isWhole: isWhole, in: darkroom) } catch {
                    if Task.isCancelled { break }
                    (sides[index].shown, sides[index].whole, open) = (nil, nil, nil)
                    sides[index].trouble = Self.sentence(error, sides[index].file.name)
                }
            }
            open = nil
            await darkroom.close()
        } onCancel: {
            Task { await darkroom.close() }
        }
    }

    /// Whether a file that was away can be read now.
    func isBack() async -> Bool {
        let (folium, photo) = (folium, photo)
        let away = Set(sides.filter(\.isAway).map(\.id))
        let files = try? await Task.detached { try folium.filesToEdit(capture: photo) }.value
        return files?.contains { away.contains($0.asset) && $0.at == .here } == true
    }

    private func develop(_ index: Int, isWhole: Bool, in darkroom: Darkroom) async throws {
        guard !sides[index].isDone, isWhole ? sides[index].shown != nil : sides[index].shown == nil else { return }
        // Whoever has closed the view must not find a helper that starts after that.
        try Task.checkCancellation()
        if open != index {
            guard let bytes = await read(index) else { return }
            try Task.checkCancellation()
            open = nil
            try await darkroom.open(bytes, isRaw: sides[index].file.isRaw)
            open = index
            try Task.checkCancellation()
        }
        if isWhole {
            sides[index].whole = Shown(picture: try await darkroom.finish(Adjustments()))
        } else if let picture = try await darkroom.settle(Adjustments(), longSide: Self.side) {
            sides[index].shown = Shown(picture: picture)
        }
    }

    /// The bytes of a file, or nil after saying why there are none.
    private func read(_ index: Int) async -> Data? {
        let (folium, photo, file) = (folium, photo, sides[index].file)
        let content = try? await Task.detached { try folium.readToEdit(capture: photo, asset: file.asset) }.value
        (sides[index].isAway, sides[index].trouble) = (false, nil)
        switch content {
        case .read(let bytes): return bytes
        case .away:
            sides[index].isAway = true
            sides[index].trouble = file.at == .nowhere ? "\(file.name) is not on the archive drive yet."
                : "Connect the archive drive to see \(file.name)."
        case .changed:
            sides[index].trouble = "\(file.name) is not the file that Folium knows. Another program may have changed it. Folium has not touched it."
        case .unreadable, nil:
            sides[index].trouble = "\(file.name) could not be read."
        }
        return nil
    }

    private static func sentence(_ error: any Error, _ name: String) -> String {
        switch error as? DarkroomError {
        case .stopped, .interrupted: "Developing has stopped with \(name). Close this and open it again to try once more. The file is as it was."
        default: "\(name) cannot be developed. Its type or its camera is not known yet, or the file is damaged."
        }
    }
}

extension EditModel {
    /// The RAW file of a photo and its other picture, or nil if it does not have both.
    public func filesBeside(of photo: Int64) async -> FilesBeside? {
        let folium = folium
        let files = try? await Task.detached { try folium.filesToEdit(capture: photo) }.value
        return files.flatMap { FilesBeside(photo: photo, files: $0, folium: folium) }
    }

    /// Makes the pictures of both files, and waits for a drive that is away. No version is finished while a file
    /// is developed, because two helpers would share the memory.
    public func develop(_ beside: FilesBeside) async {
        while !Task.isCancelled {
            lent += 1
            stopFinishing()
            await beside.develop(with: helper)
            lent -= 1
            finishVersions()
            if beside.isDone { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if await beside.isBack() { break }
            }
        }
    }
}
