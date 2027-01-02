import FoliumBindings
import Foundation

extension PhotoColour {
    /// In the order of the mockup. It has no violet.
    public static let all: [PhotoColour] = [.amber, .terracotta, .moss, .teal, .blue, .violet, .slate]

    public var title: String {
        switch self {
        case .amber: "Amber"
        case .terracotta: "Terracotta"
        case .moss: "Moss"
        case .teal: "Teal"
        case .blue: "Blue"
        case .violet: "Violet"
        case .slate: "Slate"
        }
    }

    /// What it is shown with, as red, green and blue.
    public var paint: Int {
        switch self {
        case .amber: 0xD5A266
        case .terracotta: 0xB4654F
        case .moss: 0x829456
        case .teal: 0x57938F
        case .blue: 0x5E7D9E
        case .violet: 0x85749F
        case .slate: 0x9FA7AE
        }
    }

    public var rule: SmartRule { .condition(criterion: .colour(colour: self)) }
}

/// A small picture with red, green, blue and an unused byte for each pixel.
public struct OpenedPixels: Sendable {
    let pixels: Data
    let width: Int

    public init(pixels: Data, width: Int) { (self.pixels, self.width) = (pixels, width) }
}

extension LibraryModel {
    /// Measures the colours of the small pictures that are there, and what they look like. The window hears of it now and then,
    /// because every time it asks for all its photos again.
    public func measureColours() async {
        guard let open, !isMeasuring else { return }
        isMeasuring = true
        defer { isMeasuring = false }
        let (folium, began) = (folium, ContinuousClock.now)
        while !Task.isCancelled {
            let isMore = await Task.detached(priority: .utility) {
                guard let pictures = try? folium.picturesToMeasure(), !pictures.isEmpty else { return false }
                let opened = pictures.map { picture in
                    let seen = open(picture.jpeg)
                    return OpenedPicture(asset: picture.asset, pixels: seen?.pixels, width: UInt32(seen?.width ?? 0))
                }
                return (try? folium.measureColours(pictures: opened)) != nil
            }.value
            if isMore { hasUntoldColours = true }
            let isDue = (coloursTold ?? began).duration(to: .now) > coloursPause || coloursTold == nil && !isMore
            if hasUntoldColours && isDue { tellOfColours() }
            guard isMore else { return }
        }
    }

    /// Lets the window hear of what was measured. The pause before the next time grows, as the engine has
    /// it for the positions of photos.
    public func tellOfColours() {
        folium.tellOfColours()
        (hasUntoldColours, coloursTold, coloursPause) = (false, .now, min(coloursPause * 2, .seconds(60)))
    }
}

extension AlbumsModel {
    /// How many photos may still turn up on the page of colours.
    public func photosWithoutColours() async -> Int {
        let folium = folium
        return await Task.detached { Int((try? folium.photosWithoutColours()) ?? 0) }.value
    }
}
