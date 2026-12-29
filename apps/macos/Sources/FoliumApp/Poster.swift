import AVFoundation
import FoliumKit
import UniformTypeIdentifiers

/// The first picture of a video, as a small JPEG. Only the parts that AVFoundation
/// asks for are read, so the length of the video does not matter.
@Sendable func poster(_ movie: Movie, _ content: MovieContent) async -> Data? {
    guard let (asset, source) = MovieSource.asset(movie, content) else { return nil }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 480, height: 480)
    let picture = try? await generator.image(at: .zero).image
    // The loader does not hold on to its source.
    return withExtendedLifetime(source) { picture.flatMap { jpeg($0) } }
}

/// What kind of file AVFoundation is told that it reads. It believes the name, and does not know
/// those that cameras give to a usual kind.
private func movieType(_ ending: String) -> UTType? {
    switch ending.lowercased() {
    case "insv", "360": .mpeg4Movie
    case "mts", "m2ts", "m2t": .mpeg2TransportStream
    case "vob", "tod", "m1v": .mpeg
    case "divx": .avi
    default: UTType(filenameExtension: ending)
    }
}

/// Gives AVFoundation the content of a video that has no address on the disk.
final class MovieSource: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    let type: UTType
    let size: UInt64
    let content: MovieContent

    init(type: UTType, size: UInt64, content: MovieContent) {
        (self.type, self.size, self.content) = (type, size, content)
    }

    /// A video that is read through its source. The source has to be kept as long as the video is used.
    static func asset(_ movie: Movie, _ content: MovieContent) -> (AVURLAsset, MovieSource)? {
        let ending = (movie.path as NSString).pathExtension
        guard let type = movieType(ending), let place = URL(string: "folium-archive:///movie.\(ending)") else { return nil }
        let source = MovieSource(type: type, size: movie.size, content: content)
        // A video can name other files and web addresses to take its pictures from. None of them is asked.
        let asset = AVURLAsset(url: place, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        asset.resourceLoader.setDelegate(source, queue: DispatchQueue(label: "folium.movie"))
        return (asset, source)
    }

    func resourceLoader(_ loader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let about = request.contentInformationRequest {
            about.contentType = type.identifier
            about.contentLength = Int64(size)
            about.isByteRangeAccessSupported = true
        }
        guard let wanted = request.dataRequest else {
            request.finishLoading()
            return true
        }
        // Whoever drags the line asks for another place while this one is still read.
        nonisolated(unsafe) let (asked, answer) = (request, wanted)
        DispatchQueue.global(qos: .userInitiated).async { self.give(answer, to: asked) }
        return true
    }

    private func give(_ wanted: AVAssetResourceLoadingDataRequest, to request: AVAssetResourceLoadingRequest) {
        var place = UInt64(wanted.currentOffset)
        let end = wanted.requestsAllDataToEndOfResource
            ? size : min(size, UInt64(wanted.requestedOffset) + UInt64(wanted.requestedLength))
        // A request for everything is withdrawn once AVFoundation has seen enough.
        while place < end && !request.isCancelled {
            guard let part = content.read(at: place, count: Int(min(end - place, 1 << 18))) else {
                return request.finishLoading(with: URLError(.cannotOpenFile))
            }
            wanted.respond(with: part)
            place += UInt64(part.count)
        }
        if !request.isCancelled { request.finishLoading() }
    }
}
