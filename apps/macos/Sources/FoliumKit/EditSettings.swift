import Foundation

/// One slider of the Edit page.
public enum Setting: String, CaseIterable, Identifiable, Sendable {
    case exposure, contrast, highlights, shadows, temperature, tint, saturation
    public var id: Self { self }

    public static let light: [Setting] = [.exposure, .contrast, .highlights, .shadows]
    public static let colour: [Setting] = [.temperature, .tint, .saturation]

    public var title: String { rawValue.capitalized }
    /// How far it goes either way.
    public var limit: Int { self == .exposure ? 200 : 100 }

    var value: WritableKeyPath<Adjustments, Int> {
        switch self {
        case .exposure: \.exposure
        case .contrast: \.contrast
        case .highlights: \.highlights
        case .shadows: \.shadows
        case .temperature: \.temperature
        case .tint: \.tint
        case .saturation: \.saturation
        }
    }

    /// "+0.55" for the stops of an exposure, "-12" for everything else.
    public func text(_ value: Int) -> String {
        let sign = value > 0 ? "+" : value < 0 ? "-" : ""
        let size = abs(value)
        guard self == .exposure else { return sign + String(size) }
        return "\(sign)\(size / 100).\(size % 100 < 10 ? "0" : "")\(size % 100)"
    }
}

extension Adjustments {
    /// The version of these values as they are stored.
    static let format: UInt32 = 1

    /// Whether nothing is set.
    public var isPlain: Bool { self == Adjustments() }

    public subscript(slider: Setting) -> Int {
        get { self[keyPath: slider.value] }
        set { self[keyPath: slider.value] = max(-slider.limit, min(newValue, slider.limit)) }
    }

    /// The same without the crop.
    var uncropped: Adjustments {
        var set = self
        set.ratio = .asShot
        return set
    }

    /// As it is stored.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// What was stored, or nil if a newer Folium has written it.
    init?(format: UInt32, text: String) {
        guard format == Self.format,
              let set = try? JSONDecoder().decode(Adjustments.self, from: Data(text.utf8)) else { return nil }
        self = set
    }
}

extension Adjustments.Ratio: CaseIterable {
    public static let allCases: [Adjustments.Ratio] = [.asShot, .square, .fourFive, .wide]

    public var title: String {
        switch self {
        case .asShot: "As shot"
        case .square: "1:1"
        case .fourFive: "4:5"
        case .wide: "16:9"
        }
    }
}

/// Values that go together. A preset leaves the crop as it is.
public struct Preset: Identifiable, Sendable {
    public let name: String
    public let set: Adjustments
    public var id: String { name }

    private init(_ name: String, _ change: (inout Adjustments) -> Void) {
        var set = Adjustments()
        change(&set)
        (self.name, self.set) = (name, set)
    }

    public static let all = [
        Preset("As shot") { _ in },
        Preset("Pacific mist") {
            ($0.exposure, $0.contrast, $0.temperature, $0.shadows, $0.saturation) = (12, -12, -12, 25, -15)
        },
        Preset("Golden hour") {
            ($0.temperature, $0.tint, $0.highlights, $0.saturation, $0.contrast, $0.shadows) = (24, 5, -18, 12, 8, 12)
        },
        Preset("Deep greens") {
            ($0.temperature, $0.tint, $0.shadows, $0.saturation, $0.contrast) = (-9, -19, 14, 14, 12)
        },
        Preset("Silver print") { ($0.saturation, $0.contrast, $0.highlights, $0.shadows) = (-100, 23, -15, 12) },
    ]
}

/// How often each brightness occurs in a picture, for red, green and blue.
public struct Histogram: Equatable, Sendable {
    /// 256 heights from 0 to 1 for each colour. Both ends count like the rest and do not set the scale,
    /// so that a white sky does not flatten everything else.
    public let colours: [[Double]]

    /// Looks at up to a quarter million pixels, which are enough for a drawing this small.
    init(_ picture: Developed) {
        var counts = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 3)
        let step = max(1, picture.width * picture.height / 250_000) * 3
        picture.pixels.withUnsafeBytes { pixels in
            for at in stride(from: 0, to: pixels.count - 2, by: step) {
                for colour in 0..<3 { counts[colour][Int(pixels[at + colour])] += 1 }
            }
        }
        let highest = max(1, counts.flatMap { $0[1..<255] }.max() ?? 1)
        colours = counts.map { bins in
            bins.indices.map { at in
                let near = bins[at] + (at > 0 ? bins[at - 1] : 0) + (at < 255 ? bins[at + 1] : 0)
                return min(1, (near / 3 / highest).squareRoot())
            }
        }
    }
}
