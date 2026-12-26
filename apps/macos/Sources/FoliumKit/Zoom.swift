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
        let half = CGSize(width: frame.width / size.width / 2, height: frame.height / size.height / 2)
        // A drag starts from what is shown, not from what another photo could show.
        let seen = Self.within(start, half)
        middle = Self.within(CGPoint(x: seen.x - way.width / size.width, y: seen.y - way.height / size.height), half)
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
    /// The picture of a photo in its actual size, and which one it is, or why only a preview
    /// can be shown.
    public enum ActualSize: Equatable, Sendable {
        case picture(Data, String)
        case preview(String)
    }

    /// Reads the original from the archive. Nothing of it is kept.
    public func actualSize(_ capture: Int64) async -> ActualSize {
        let folium = folium
        let drive = archive?.name ?? "the archive"
        return await Task.detached {
            switch try? folium.readOriginal(capture: capture) {
            case .read(let name, let isInside, let image):
                .picture(image, isInside ? "Actual size · Camera’s JPEG inside \(name)" : "Actual size · \(name)")
            case .noDrive: .preview("This is a preview. Connect \(drive) to see the actual size.")
            case .notArchived: .preview("This is a preview. The archive has no copy to show in its actual size.")
            case .unreadable, nil: .preview("This is a preview. The original cannot be shown.")
            }
        }.value
    }
}
