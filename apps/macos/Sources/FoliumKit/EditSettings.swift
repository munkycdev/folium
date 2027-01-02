import Foundation

/// One slider of the Edit page.
public struct Setting: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    /// How far it goes.
    public let limits: ClosedRange<Int>
    /// What it is while nobody has set it.
    public let nothing: Int
    /// Its name among the parts of the page. What is shown in the same place has the same.
    public let part: String
    let value: WritableKeyPath<Adjustments, Int> & Sendable
    private let unit: Unit

    enum Unit { case none, stops, tenths, degrees }

    init(_ id: String, _ title: String? = nil, _ limits: ClosedRange<Int> = -100...100, unit: Unit = .none, part: String? = nil,
         nothing: Int = 0, value: WritableKeyPath<Adjustments, Int> & Sendable) {
        (self.id, self.title, self.limits, self.unit) = (id, title ?? id.capitalized, limits, unit)
        (self.part, self.nothing, self.value) = (part ?? id, nothing, value)
    }

    /// With the title, the range and the words of another one.
    init(_ id: String, like other: Setting, part: String, value: WritableKeyPath<Adjustments, Int> & Sendable) {
        self.init(id, other.title, other.limits, unit: other.unit, part: part, value: value)
    }

    public static func == (one: Setting, other: Setting) -> Bool { one.id == other.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static let exposure = Setting("exposure", nil, -200...200, unit: .stops, value: \.exposure)
    public static let contrast = Setting("contrast", value: \.contrast)
    public static let highlights = Setting("highlights", value: \.highlights)
    public static let shadows = Setting("shadows", value: \.shadows)
    public static let temperature = Setting("temperature", value: \.temperature)
    public static let tint = Setting("tint", value: \.tint)
    public static let saturation = Setting("saturation", value: \.saturation)
    public static let angle = Setting("angle", "Straighten", -150...150, unit: .tenths, value: \.angle)
    public static let whites = Setting("whites", value: \.whites)
    public static let blacks = Setting("blacks", value: \.blacks)
    public static let balance = Setting("balance", value: \.grading.balance)
    public static let sharpness = Setting("sharpness", "Sharpening", value: \.sharpness)
    /// Less than its camera made of a picture there is not.
    public static let sharpnessOfPicture = Setting("sharpness", "Sharpening", 0...100, value: \.sharpness)
    public static let noise = Setting("noise", "Noise reduction", 0...100, value: \.noise)

    public static let light: [Setting] = [.exposure, .contrast, .highlights, .shadows]
    public static let colour: [Setting] = [.temperature, .tint, .saturation]
    public static let ends: [Setting] = [.whites, .blacks]
    /// Those that are always somewhere in the panel.
    public static let allCases: [Setting] = light + colour + ends + [Setting.angle, .balance, .sharpness, .noise]

    public static func of(_ band: Adjustments.Ranges.Band) -> [Setting] {
        [Setting("range-\(band)-hue", "Hue", part: "range-hue", value: \.ranges[band].hue),
         Setting("range-\(band)-saturation", "Saturation", part: "range-saturation", value: \.ranges[band].saturation),
         Setting("range-\(band)-brightness", "Brightness", part: "range-brightness", value: \.ranges[band].brightness)]
    }

    public static func of(_ part: Adjustments.Grading.Part) -> [Setting] {
        [Setting("grading-\(part)-hue", "Hue", 0...359, unit: .degrees, part: "grading-hue", value: \.grading[part].hue),
         Setting("grading-\(part)-strength", "Strength", 0...100, part: "grading-strength", value: \.grading[part].strength)]
    }

    /// "+0.55" for the stops of an exposure, "-1.5°" for an angle, "210°" for a hue and "-12" for everything
    /// else. What only goes one way has no sign.
    public func text(_ value: Int) -> String {
        let sign = value > 0 && limits.lowerBound < 0 ? "+" : value < 0 ? "-" : ""
        let size = abs(value)
        return switch unit {
        case .none: sign + String(size)
        case .stops: "\(sign)\(size / 100).\(size % 100 < 10 ? "0" : "")\(size % 100)"
        case .tenths: "\(sign)\(size / 10).\(size % 10)°"
        case .degrees: "\(size)°"
        }
    }
}

extension Adjustments {
    /// The latest version of these values that this Folium can read.
    static let newest: UInt32 = 4
    /// The lowest one that can say these. So an older Folium goes on reading what it knows (ADR 035).
    var format: UInt32 {
        if !masks.isEmpty { return 4 }
        if (whites, blacks, sharpness, noise) != (0, 0, 0, 0) || curves != Curves() || ranges != Ranges() || grading != Grading() { return 3 }
        return turns != 0 || angle != 0 || crop != nil || ratio == .free ? 2 : 1
    }

    /// Whether nothing is set that can be seen.
    public var isPlain: Bool { withoutIdle == Adjustments() }

    /// Without hues that have no strength, points that lie on a straight line, and masks that change nothing.
    private var withoutIdle: Adjustments {
        var set = self
        for channel in Curves.Channel.allCases where curves[channel].isIdle { set.curves[channel] = Curve() }
        if grading.isNothing { set.grading = Grading() }
        set.masks.removeAll(where: \.isIdle)
        return set
    }

    public subscript(slider: Setting) -> Int {
        get { self[keyPath: slider.value] }
        set { self[keyPath: slider.value] = max(slider.limits.lowerBound, min(newValue, slider.limits.upperBound)) }
    }

    /// The shape, the crop, the turns and the angle of other values, and everything else of these.
    func framed(as other: Adjustments) -> Adjustments {
        var set = self
        (set.ratio, set.crop, set.turns, set.angle) = (other.ratio, other.crop, other.turns, other.angle)
        return set
    }

    /// The same without the crop, the turns and the angle.
    var unframed: Adjustments { framed(as: Adjustments()) }

    /// The light and the colours of a preset, with the crop, the detail and the masks of these. How sharp a
    /// photo is and how much noise it has is no matter of taste, and a mask belongs to one photo.
    func applying(_ preset: Preset) -> Adjustments {
        var set = preset.set.framed(as: self)
        (set.sharpness, set.noise, set.masks) = (sharpness, noise, masks)
        if !preset.setsExposure { set.exposure = exposure }
        if !preset.setsBalance { (set.temperature, set.tint) = (temperature, tint) }
        return set
    }

    /// Whether this is what a preset makes of a photo.
    func isLook(of preset: Preset) -> Bool { withoutIdle == applying(preset).withoutIdle }

    /// As it is stored.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// What was stored, or nil if a newer Folium has written it.
    init?(format: UInt32, text: String) {
        guard (1...Self.newest).contains(format),
              let set = try? JSONDecoder().decode(Adjustments.self, from: Data(text.utf8)) else { return nil }
        self = set
    }
}

extension Adjustments.Ratio: CaseIterable {
    /// Those that have a button of their own in the panel. A free one comes from the frame.
    public static let allCases: [Adjustments.Ratio] = [.asShot, .square, .fourFive, .wide]

    /// Width to height, where the name says it.
    var shape: Double? {
        switch self {
        case .asShot, .free: nil
        case .square: 1
        case .fourFive: 0.8
        case .wide: 16.0 / 9
        }
    }

    public var title: String {
        switch self {
        case .asShot: "As shot"
        case .square: "1:1"
        case .fourFive: "4:5"
        case .wide: "16:9"
        case .free: "Free shape"
        }
    }
}

/// Values that go together. A preset leaves the crop as it is.
public struct Preset: Identifiable, Sendable {
    public let name: String
    public let set: Adjustments
    /// One of one's own may leave the exposure, or the temperature and the tint, as the photo has them (ADR 037).
    public var setsExposure = true, setsBalance = true
    public let id: String

    /// The same values keep their small picture, also under another name.
    init(own key: String, _ name: String, _ set: Adjustments, setsExposure: Bool, setsBalance: Bool) {
        (self.name, self.set, id) = (name, set, "own \(key)")
        (self.setsExposure, self.setsBalance) = (setsExposure, setsBalance)
    }

    private init(_ name: String, _ change: (inout Adjustments) -> Void) {
        var set = Adjustments()
        change(&set)
        (self.name, self.set, id) = (name, set, name)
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

    /// Looks at up to a quarter million pixels, which are enough for a drawing this small. Around a whole
    /// photo that leans everything is black, and that does not count.
    init(_ picture: Developed, isWhole: Bool = false) {
        var counts = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 3)
        let step = max(1, picture.width * picture.height / 250_000) * 3
        picture.pixels.withUnsafeBytes { pixels in
            for at in stride(from: 0, to: pixels.count - 2, by: step) {
                if isWhole, pixels[at] == 0, pixels[at + 1] == 0, pixels[at + 2] == 0 { continue }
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
