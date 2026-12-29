import FoliumBindings
import Foundation
import Observation

/// Whether photos are shown in their actual size, and which part of them. Photos beside
/// each other share it, and so do those that come one after another.
@MainActor
@Observable
public final class Zoom {
    public private(set) var isOn = false
    /// The part in the middle, as a share of the width and the height.
    public private(set) var middle = Zoom.centre
    public nonisolated static let centre = CGPoint(x: 0.5, y: 0.5)

    /// Half of what the frames show of each photo that is drawn.
    @ObservationIgnored private var halves: [String: CGSize] = [:]
    /// That of the largest one. The others follow it as far as they can.
    private var half: CGSize {
        CGSize(width: halves.values.map(\.width).min() ?? 0.5, height: halves.values.map(\.height).min() ?? 0.5)
    }

    public init() {}

    /// Shows the actual size around a place, or the whole photo again.
    public func toggle(at place: CGPoint = Zoom.centre) {
        isOn.toggle()
        if isOn { middle = Self.within(place, CGSize(width: 0, height: 0)) }
    }

    public func end() { isOn = false }

    /// Moves a photo of this size in its frame, as a drag does.
    public func drag(from start: CGPoint, by way: CGSize, size: CGSize, in frame: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        // A smaller photo beside a larger one does not hold it back.
        let shared = half
        let half = CGSize(width: min(shared.width, frame.width / size.width / 2), height: min(shared.height, frame.height / size.height / 2))
        // A drag starts from what is shown, not from what another photo could show.
        let seen = Self.within(start, half)
        middle = Self.within(CGPoint(x: seen.x - way.width / size.width, y: seen.y - way.height / size.height), half)
    }

    /// Says how large a photo and its frame are, so that keys know how far to move it.
    public func show(_ part: String, size: CGSize, in frame: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        halves[part] = CGSize(width: frame.width / size.width / 2, height: frame.height / size.height / 2)
    }

    public func hide(_ part: String) { halves[part] = nil }

    /// Moves on by half of what is shown: 1 to the right or down, -1 to the left or up.
    public func move(right: Double = 0, down: Double = 0) {
        let seen = Self.within(middle, half)
        middle = Self.within(CGPoint(x: seen.x + right * half.width, y: seen.y + down * half.height), half)
    }

    /// How far the middle of a photo is from the middle of its frame.
    public func offset(size: CGSize, in frame: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let shown = Self.within(middle, CGSize(width: frame.width / size.width / 2, height: frame.height / size.height / 2))
        return CGSize(width: (0.5 - shown.x) * size.width, height: (0.5 - shown.y) * size.height)
    }

    /// The nearest middle that leaves no empty edge. What fits stays in the middle.
    private static func within(_ place: CGPoint, _ half: CGSize) -> CGPoint {
        func near(_ value: Double, _ half: Double) -> Double { half >= 0.5 ? 0.5 : min(max(value, half), 1 - half) }
        return CGPoint(x: near(place.x, half.width), y: near(place.y, half.height))
    }
}

extension LibraryModel {
    /// The picture of a photo in its actual size, or why only a preview can be shown.
    public enum ActualSize: Equatable, Sendable {
        case picture(Data, ActualName)
        /// The finished picture of the version with this name, which the Catalog shows.
        case version(Data, String)
        case preview(String)
    }

    /// What is shown in its actual size.
    public struct ActualName: Equatable, Sendable {
        public let file: String
        /// Whether it is only the JPEG that a camera has put inside its RAW file. That can have
        /// fewer pixels than the photo, and it is sharpened by the camera.
        public let isInside: Bool

        /// What the window says about it. `shown` is what was drawn, `whole` is what the
        /// picture says it has, and `isInside` that only the picture inside a RAW file could be read. Nothing smaller passes for the original (ADR 007).
        public func words(shown: (width: Int, height: Int), whole: (width: Int, height: Int), isInside: Bool = false) -> String {
            let size = "\(shown.width) × \(shown.height) pixels"
            if self.isInside || isInside { return "Camera’s JPEG inside \(file) · \(size)" }
            // A photo on its side has its width and height the other way round.
            guard max(shown.width, shown.height) >= max(whole.width, whole.height) else {
                return "This is a preview of \(file) · \(size)"
            }
            return "Actual size · \(file)"
        }
    }

    /// Reads the version that is shown, or else the original from the archive, away from the main
    /// thread. Nothing of the original is kept.
    public func actualSize(_ capture: Int64) async -> ActualSize {
        await Self.read(capture, folium, drive: archive?.name)
    }

    @concurrent
    private nonisolated static func read(_ capture: Int64, _ folium: Folium, drive: String?) async -> ActualSize {
        if let shown = (try? folium.shownEdit(capture: capture)).flatMap({ $0 }) {
            return .version(shown.jpeg, shown.edit.name ?? "The version that you chose")
        }
        return switch try? folium.readOriginal(capture: capture) {
        case .read(let name, let isInside, let image): .picture(image, ActualName(file: name, isInside: isInside))
        case .noDrive: .preview("This is a preview. " + Home(folium).noOriginal(isAway: true, drive: drive))
        case .notArchived: .preview("This is a preview. " + Home(folium).noOriginal(isAway: false, drive: drive))
        case .unreadable, nil: .preview("This is a preview. The original cannot be shown.")
        }
    }
}
