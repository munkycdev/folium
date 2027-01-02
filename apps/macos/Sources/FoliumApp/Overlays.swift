import FoliumKit
import ImageIO
import SwiftUI

/// Something over the whole window. The window behind it is dim and blurred, and takes
/// no clicks.
struct Layer<Content: View>: View {
    /// What a click beside the content does, if anything.
    var beside: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color(0x060908).opacity(0.73)
                .contentShape(.rect)
                .onTapGesture { beside?() }
                .accessibilityHidden(true)
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

extension View {
    /// The box of a dialog or a viewer.
    func box(_ colour: Color) -> some View {
        background(colour)
            .clipShape(.rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.125)).allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.6), radius: 70, y: 30)
    }
}

/// The large views over the window: Quick Look, only its picture, Compare, and two files of one photo.
struct Viewer: View {
    let models: Models
    let share: () -> Void

    var body: some View {
        let navigator = models.navigator
        GeometryReader { space in
            let width = min(1290, space.size.width * 0.96)
            switch navigator.overlay {
            case .quickLook where navigator.isDark: DarkPicture(models: models)
            case .quickLook:
                Layer(beside: navigator.close) {
                    QuickLook(models: models, height: space.size.height * 0.65, share: share).frame(width: width)
                }
            case .compare:
                if let pair = navigator.comparison {
                    Layer(beside: navigator.close) {
                        CompareView(models: models, pair: pair, height: space.size.height * 0.51).frame(width: width)
                    }
                }
            case .files:
                if let beside = navigator.beside {
                    Layer(beside: navigator.close) {
                        BesideView(models: models, beside: beside, height: space.size.height * 0.51).frame(width: width)
                            // Another one is another view, and develops its own.
                            .id(ObjectIdentifier(beside))
                    }
                }
            case nil: EmptyView()
            }
        }
    }
}

/// The selected photo, large, with what can be done with it.
struct QuickLook: View {
    let models: Models
    /// The height of the picture.
    let height: CGFloat
    let share: () -> Void

    private var library: LibraryModel { models.library }
    private var navigator: Navigator { models.navigator }
    /// The version that the Catalog shows, if it is not the original.
    @State private var version: (photo: Int64, name: String?)?

    var body: some View {
        let item = library.selectedIndex.flatMap { library.item(at: $0) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(item?.name ?? library.details?.files.first?.name ?? "").font(.ui(15, .semibold)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(place(item)).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                Spacer()
                ZoomButton(zoom: navigator.zoom)
                IconButton(name: "Lights out · L", sign: .moon, size: 17, action: navigator.toggleDark)
                    .part("quick-look-dark")
                IconButton(name: "Close", sign: .close, size: 17, action: navigator.close).part("quick-look-close")
            }
            .padding(.leading, 19)
            .padding(.trailing, 20)
            .frame(height: 56)
            LargePicture(library: library, capture: library.selection, isVideo: item?.isVideo == true, zoom: navigator.zoom, player: models.player)
                .frame(height: height)
                .background(Palette.behind)
                .overlay(alignment: .leading) { step(-1, "Previous photo", .back).padding(.leading, 12) }
                .overlay(alignment: .trailing) { step(1, "Next photo", .forward).padding(.trailing, 12) }
                .part("quick-look-picture")
            HStack(spacing: 10) {
                Stars(rating: Int(library.details?.rating ?? 0), size: 19, width: 23, height: 26) { stars in
                    Task { await library.rate(stars) }
                }
                verdict("Flag · P", .flag, library.details?.flagged == true, "quick-look-flag") { await library.toggleFlag() }
                verdict("Reject · X", .close, library.details?.rejected == true, "quick-look-reject") {
                    await library.toggleRejection()
                }
                Text(library.details?.captured.map(PhotoTime.text) ?? "No date")
                    .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                Spacer()
                QuietButton(library.isInLightbox ? "In Lightbox" : "Lightbox", .lightbox, isOn: library.isInLightbox) {
                    Task { await library.toggleLightbox() }
                }
                .part("quick-look-lightbox")
                QuietButton("Whole day", .clock) { models.showDay() }
                    .disabled(library.details?.captured == nil)
                    .part("quick-look-day")
                Button(action: share) { Signed("Share", .share) }.buttonStyle(.folium).part("quick-look-share")
                if library.details?.isVideo != true {
                    Button { models.startEdit() } label: { Signed("Edit photo", .adjust) }
                        .buttonStyle(.foliumPrimary)
                }
            }
            .padding(.leading, 19)
            .padding(.trailing, 20)
            .frame(height: 58)
        }
        .padding(1)
        .box(Palette.viewer)
        .task(id: "\(library.selection ?? 0) \(library.revision ?? 0)") {
            guard let photo = library.selection else { return }
            let choice = await models.edit.choice(for: photo)
            // Until its picture is finished this is the original.
            if !Task.isCancelled { version = (photo, choice?.remark == nil ? choice?.name : nil) }
        }
        .part("quick-look")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Look")
    }

    private func verdict(_ name: String, _ sign: Glyph, _ isOn: Bool, _ part: String,
                         _ run: @escaping () async -> Void) -> some View {
        IconButton(name: name, sign: sign, isOn: isOn, width: 26, height: 26, size: 15) { Task { await run() } }
            .part(part)
    }

    /// "2 of 38 · Preview". Originals can be offline, so it says what this is.
    private func place(_ item: GridPhoto?) -> String {
        let number = library.selectedIndex.map { "\(($0 + 1).formatted()) of \(library.total.formatted())" }
        let kind = item.map { $0.isVideo ? (models.player.hasBar ? "Video" : "Video still") + " · \($0.badge)" : version.flatMap { $0.photo == library.selection ? $0.name : nil } ?? "Preview" }
        return [number, kind].compactMap { $0 }.joined(separator: " · ")
    }

    private func step(_ offset: Int, _ name: String, _ sign: Glyph) -> some View {
        RoundButton(name: name, sign: sign) { models.step(offset) }
        .part(offset < 0 ? "quick-look-previous" : "quick-look-next")
        .offset(y: 2.2)
    }
}

/// Only the picture. Nothing else is lit.
struct DarkPicture: View {
    let models: Models

    var body: some View {
        LargePicture(library: models.library, capture: models.library.selection,
                     isVideo: models.library.selectedIndex.flatMap { models.library.item(at: $0) }?.isVideo == true, zoom: models.navigator.zoom, player: models.player)
            .background(Color(0x080808))
            .overlay(alignment: .topTrailing) {
                IconButton(name: "Lights on · L", sign: .close, size: 17, action: models.navigator.close).padding(14)
            }
            .part("dark-picture")
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityLabel("Quick Look, lights out")
    }
}

/// Two photos beside each other. The left one is kept, the right one challenges it.
struct CompareView: View {
    let models: Models
    let pair: Comparison
    /// The height of the pictures.
    let height: CGFloat

    private var library: LibraryModel { models.library }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: models.navigator.zoom.isOn ? "Side by side · Actual size" : "Side by side · Previews", title: "Compare frames", close: models.navigator.close)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 10) {
                        Text("← → next frame   /   Return keeps the right one   /   Tab changes sides")
                            .font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                            .part("compare-keys")
                        ZoomButton(zoom: models.navigator.zoom)
                    }
                    .padding(.trailing, 42)
                }
            HStack(alignment: .top, spacing: 6) {
                ForEach(Comparison.Side.allCases, id: \.self) { side in
                    photo(side).part("compare-\(side.rawValue)")
                }
            }
        }
        .padding(25)
        .box(Palette.viewer)
        .part("compare-view")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare")
        .onChange(of: [pair[.kept], pair[.challenger], Int64(pair.side.rawValue)]) {
            // The copper frame says it to the eye only.
            let side = pair.side == .kept ? "Left" : "Right"
            AccessibilityNotification.Announcement("\(side) photo, \(pair.place(pair.side).map { "\($0) to compare" } ?? ""). Keys mark this one.").post()
        }
    }

    private func photo(_ side: Comparison.Side) -> some View {
        let capture = pair[side]
        // Read again after every mark.
        let details = library.revision.flatMap { _ in try? library.folium.libraryDetails(capture: capture) }
        let name = details?.files.first?.name ?? ""
        let isMarked = pair.side == side
        return VStack(spacing: 4.6) {
            LargePicture(library: library, capture: capture, isVideo: details?.isVideo == true,
                         zoom: models.navigator.zoom, part: "actual-\(side.rawValue)")
                .opacity(details?.rejected == true ? 0.35 : 1)
                .frame(height: height)
                .background(Palette.behind)
                .overlay { if isMarked { Rectangle().strokeBorder(Palette.copper, lineWidth: 2).part("compare-side-\(side.rawValue)") } }
                .overlay(alignment: .leading) { if side == .challenger { step(-1, "Previous frame", .back).padding(.leading, 12) } }
                .overlay(alignment: .trailing) { if side == .challenger { step(1, "Next frame", .forward).padding(.trailing, 12) } }
                .contentShape(.rect)
                .onTapGesture { pair.side = side }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.ui(14)).lineLimit(1).truncationMode(.middle)
                    Text([details?.captured.map(PhotoTime.text) ?? "No date", pair.place(side).map { "\($0) to compare" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit().lineLimit(1)
                }
                Spacer()
                Stars(rating: Int(details?.rating ?? 0), size: 16, width: 19, height: 26, part: "compare-\(side.rawValue)-star") { stars in
                    pair.rate(stars, side)
                }
                IconButton(name: "Flag · P", sign: .flag, isOn: details?.flagged == true, width: 26, height: 26, size: 15) {
                    pair.toggleFlag(side)
                }
                .part("compare-\(side.rawValue)-flag")
                IconButton(name: "Reject · X", sign: .close, isOn: details?.rejected == true, width: 26, height: 26, size: 14) {
                    pair.toggleRejection(side)
                }
                .part("compare-\(side.rawValue)-reject")
                if side == .challenger {
                    Button { pair.keepChallenger() } label: { Signed("Keep this one", .check) }
                        .buttonStyle(.folium)
                        .part("compare-keep")
                } else {
                    Button {
                        models.navigator.close()
                        library.select(capture: capture)
                        if let index = library.selectedIndex { library.reveal(index) }
                    } label: { Signed("Select", .check) }
                        .buttonStyle(.folium)
                        .accessibilityLabel("Select \(name)")
                        .part("compare-select")
                }
            }
            .frame(height: 39.4)
            .padding(12)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }

    private func step(_ offset: Int, _ name: String, _ sign: Glyph) -> some View {
        RoundButton(name: name, sign: sign) { pair.step(offset) }
            .part(offset < 0 ? "compare-previous" : "compare-next")
            .opacity(pair.canStep(offset) ? 1 : 0.35)
    }
}

/// Shows the actual size, or the whole photo again.
struct ZoomButton: View {
    let zoom: Zoom

    var body: some View {
        IconButton(name: zoom.isOn ? "Whole photo · Z" : "Actual size · Z", sign: .search, isOn: zoom.isOn, size: 17) {
            zoom.toggle()
        }
        .part("zoom")
    }
}

/// A round button on a picture.
struct RoundButton: View {
    let name: String
    let sign: Glyph
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(sign, 17)
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Color(0x111111).opacity(0.6), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// The best picture the catalog holds. Originals can be offline, so it says when it
/// is only a preview.
struct LargePicture: View {
    let library: LibraryModel
    let capture: Int64?
    var isVideo = false
    /// Nil where there is no way to ask for the actual size.
    var zoom: Zoom?
    /// The name of the picture in its actual size, for the acceptance checks.
    var part = "actual"
    /// Nil where nothing plays.
    var player: MoviePlayer?

    @Environment(EditModel.self) private var edit
    /// The version that was chosen for this photo, if there is one.
    @State private var choice: (capture: Int64, version: EditModel.Choice)?
    @State private var large: (capture: Int64, picture: LibraryModel.LargePicture)?
    @State private var actual: (capture: Int64, answer: ActualPicture.Answer)?
    /// The photo that Folium develops, because its camera has left only a small picture, and the one of which it develops every pixel.
    @State private var sharpening: Int64?
    @State private var completing: Int64?
    /// Those pixels, so that nobody waits twice for them.
    @State private var whole: (capture: Int64, answer: ActualPicture.Answer)?

    /// The picture of the grid stands in while the large one is read.
    private var data: Data? {
        guard let capture else { return nil }
        return large?.capture == capture ? large?.picture.data
            : library.thumbnails[capture] ?? (try? library.folium.thumbnail(capture: capture)).flatMap { $0 }
    }

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().accessibilityLabel("Preview")
                    .part(image.representations.first.map { "\(shows)-\($0.pixelsWide)x\($0.pixelsHigh)" })
            } else {
                VStack(spacing: 10) {
                    Icon(isVideo ? .video : .photo, 31).foregroundStyle(Palette.faint)
                    Text("No preview. macOS cannot show this type, the file is larger than 256 MB, or Folium could not read it yet.").foregroundStyle(Palette.quiet)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let zoom, zoom.isOn, let actual, actual.capture == capture, let picture = actual.answer.picture {
                ActualPicture(picture: picture, zoom: zoom, part: part)
            }
        }
        .overlay { if let player, !isZoomed, player.capture == capture { MovieStage(player: player) } }
        // The motion of a Live Photo can become known after its picture.
        .task(id: "\(capture ?? 0) \(library.revision ?? 0)") { await Parts.whileUnderway { await player?.show(capture) } }
        // The actual size is that of the still.
        .onChange(of: isZoomed) { if isZoomed { player?.stop() } }
        .overlay(alignment: .bottom) {
            // What the player says stands in the same place.
            if let remark, player?.remark == nil {
                Text(remark.text)
                    .font(.ui(12)).foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color(0x111111).opacity(0.6), in: .capsule)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
                    .part(remark.part)
            }
        }
        // Another version can be chosen, or finished, while this is on the screen.
        .task(id: "\(capture ?? 0) \(library.revision ?? 0)") {
            guard let capture else { return }
            let version = await edit.choice(for: capture)
            if !Task.isCancelled { choice = version.map { (capture, $0) } }
        }
        .task(id: "\(capture ?? 0) \(library.revision ?? 0)") {
            guard let capture, let picture = await library.largePicture(capture), !Task.isCancelled else { return }
            large = (capture, picture)
        }
        // A mark does not begin it again. Edit develops its photo itself.
        .task(id: zoom == nil || isVideo || isZoomed ? nil : capture) {
            guard zoom != nil, !isVideo, !isZoomed, let capture else { return }
            await Parts.whileUnderway {
                // Whoever holds an arrow key passes photos, and the picture of the camera comes first.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                _ = await library.largePicture(capture)
                guard await edit.isSoft(capture), !Task.isCancelled else { return }
                sharpening = capture
                let isSharp = await edit.sharpen(capture)
                if sharpening == capture { sharpening = nil }
                guard isSharp, let picture = await library.largePicture(capture), !Task.isCancelled else { return }
                large = (capture, picture)
            }
        }
        .task(id: isZoomed ? capture : nil) {
            guard isZoomed, let capture else { return actual = nil }
            // Of a video there is only a still.
            guard !isVideo else { return actual = (capture, .init(remark: "This is a still. A video has no actual size here.")) }
            if let whole, whole.capture == capture, await edit.showsOriginal(capture) { return actual = whole }
            // Whoever holds an arrow key passes photos without reading each of them.
            await Parts.whileUnderway {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                let answer = await ActualPicture.read(capture, library)
                guard !Task.isCancelled else { return }
                actual = (capture, answer)
                guard let name = answer.softRaw, await edit.canDevelop(capture, named: name), !Task.isCancelled else { return }
                completing = capture
                let made = await edit.everyPixel(capture, named: name)
                if completing == capture { completing = nil }
                guard await edit.showsOriginal(capture) else {
                    // The chosen version was finished meanwhile.
                    let version = await ActualPicture.read(capture, library)
                    if !Task.isCancelled { actual = (capture, version) }
                    return
                }
                guard let picture = made?.image, picture.longest > answer.picture?.longest ?? 0, !Task.isCancelled else { return }
                let full = ActualPicture.Answer(picture: picture, remark: "\(name) as Folium develops it · \(picture.width) × \(picture.height) pixels")
                (actual, whole) = ((capture, full), (capture, full))
            }
        }
    }

    private var isZoomed: Bool { zoom?.isOn == true }

    /// What the size of the picture is called for the acceptance checks.
    private var shows: String { part.replacing("actual", with: "large") }

    /// What this picture is, where that is not plain. It never passes for more than it is.
    private var remark: (text: String, part: String)? {
        let version = choice.flatMap { $0.capture == capture ? $0.version : nil }
        if isZoomed {
            guard let actual, actual.capture == capture else { return ("Reading the original…", "actual-reading") }
            let original = version == nil || actual.answer.isVersion ? "" : "The original without your changes. "
            if completing == capture { return (original + "The camera’s small picture. Folium is developing every pixel…", "sharpening") }
            return (original + actual.answer.remark, actual.answer.picture == nil ? "actual-missing" : "actual-remark")
        }
        if let remark = version?.remark { return (remark, "version-unfinished") }
        if sharpening == capture, capture != nil { return ("The camera’s small picture. Folium is developing a sharp one…", "sharpening") }
        guard let large, large.capture == capture, large.picture.isSmall, !isVideo else { return nil }
        return (Home(library.folium).smallPreview, "small-preview")
    }
}

/// A photo with one of its pixels on each pixel of the screen. A drag moves it.
struct ActualPicture: View {
    /// What was read for a photo.
    struct Answer: @unchecked Sendable {
        // An image never changes once it is made.
        var picture: CGImage?
        /// Whether it is the version that was chosen, and not the original.
        var isVersion = false
        /// The name of the file if this is a small picture, which is all that is inside some RAW files.
        var softRaw: String?
        let remark: String

        /// The same, and whether every pixel of the file has to be developed first.
        func of(_ file: String) -> Self {
            var answer = self
            if picture?.longest ?? 0 < 2000 { answer.softRaw = file }
            return answer
        }
    }

    let picture: CGImage
    let zoom: Zoom
    let part: String
    @State private var start: CGPoint?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let size = CGSize(width: CGFloat(picture.width) / scale, height: CGFloat(picture.height) / scale)
        GeometryReader { frame in
            let offset = zoom.offset(size: size, in: frame.size)
            Image(decorative: picture, scale: scale)
                .interpolation(.none)
                .fixedSize()
                .part(part)
                // Between two pixels everything would look soft.
                .position(x: whole(frame.size.width / 2 + offset.width - size.width / 2) + size.width / 2,
                          y: whole(frame.size.height / 2 + offset.height - size.height / 2) + size.height / 2)
                .onChange(of: [size, frame.size], initial: true) { zoom.show(part, size: size, in: frame.size) }
                .onDisappear { zoom.hide(part) }
        }
        .background(Palette.behind)
        .clipped()
        .contentShape(.rect)
        .overlay {
            GeometryReader { frame in
                Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                    let from = start ?? zoom.middle
                    start = from
                    zoom.drag(from: from, by: drag.translation, size: size, in: frame.size)
                }.onEnded { _ in start = nil })
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Actual size")
        .accessibilityAddTraits(.isImage)
    }

    private func whole(_ length: CGFloat) -> CGFloat { (length * scale).rounded() / scale }

    /// Reads the original and draws it. A photo that was left meanwhile is not drawn.
    static func read(_ capture: Int64, _ library: LibraryModel) async -> Answer {
        switch await library.actualSize(capture) {
        case .preview(let reason): Answer(remark: reason)
        case .picture(let data, let name):
            await draw(data) { name.words(shown: $0, whole: $1, isInside: $2) }.of(name.file)
        case .version(let data, let name): await draw(data, isVersion: true) { _, _, _ in "Actual size · \(name)" }
        }
    }

    @concurrent
    private nonisolated static func draw(_ data: Data, isVersion: Bool = false,
                                         _ words: @Sendable (_ shown: (width: Int, height: Int), _ whole: (width: Int, height: Int), _ isInside: Bool) -> String) async -> Answer {
        guard !Task.isCancelled, let (picture, whole, isInside) = decoded(data) else {
            return Answer(remark: "This is a preview. macOS cannot show the original.")
        }
        return Answer(picture: picture, isVersion: isVersion, remark: words((picture.width, picture.height), whole, isInside))
    }

    /// All pixels of an image, turned the right way up, how many it says it has, and whether it is the picture that lies
    /// inside a RAW file. macOS cannot open every RAW file, and of some it shows only the stamp at their beginning.
    private nonisolated static func decoded(_ data: Data) -> (CGImage, (width: Int, height: Int), Bool)? {
        let own = ownPixels(data)
        // A picture of this size is no stamp, and to look for another in it takes time.
        if let own, own.0.longest >= 4000 { return (own.0, own.1, false) }
        if let inside = drawnInside(data), inside.longest > own?.0.longest ?? 0 { return (inside, (inside.width, inside.height), true) }
        return own.map { ($0.0, $0.1, false) }
    }

    private nonisolated static func ownPixels(_ data: Data) -> (CGImage, (width: Int, height: Int))? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int,
              let height = facts[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { ($0, (width, height)) }
    }
}
