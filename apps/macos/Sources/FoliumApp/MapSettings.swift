import FoliumKit
import FoliumMapTiler
import ImageIO
import Synchronization
import SwiftUI

typealias MapTilerMap = OnlineMap<CGImage>

extension OnlineMap where Picture == CGImage {
    /// The map of MapTiler for this start of the app.
    static func forThisStart(isFirstLook: Bool) -> MapTilerMap {
        let isChecked = Acceptance.requested != nil || Showcase.requested != nil || Snapshot.isRequested
        if InstalledApp.isThis {
            // Also in a rehearsal, which is there to try exactly this. The app cannot go online, and its service can.
            let service = InstalledApp.mapService
            return make(MapKeyLink(service: service), .standard) { MapLink(service: service, key: $0) }
        }
        // A first look stays offline, and does not even ask whether there is a key.
        if isFirstLook { return make(PaintedMap.Pocket(), Snapshot.settings) { _ in nil } }
        // While somebody checks the app, its pictures are painted here, and neither the network nor the Keychain is used.
        if isChecked { return make(PaintedMap.Pocket(), Snapshot.settings) { PaintedMap(key: $0) } }
        return make(MapKeychain(), Snapshot.settings) { MapTiler(key: $0) }
    }

    private static func make(_ place: any MapKeyPlace, _ settings: UserDefaults,
                             connect: @escaping @Sendable (String) -> (any MapPictures)?) -> MapTilerMap {
        MapTilerMap(place: place, settings: settings, connect: connect) { data in
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
        }
    }
}

/// Where the key for MapTiler is typed, and where the offline map is chosen again.
struct MapSettingsDialog: View {
    let map: MapTilerMap
    let close: () -> Void
    @State private var key = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        DialogHead(eyebrow: "Explore · Places", title: "Folium · MapTiler", close: close)
        Words("Use your custom Folium map with your pins, or keep browsing the offline map. So far your map shows only land and water, in the colors of your style.").padding(.top, 11)
        Words("The live map sends your key and the area you look at to MapTiler. Your photos, filenames and tags stay here. The key is kept in the Keychain of this Mac.")
            .padding(.top, 15)
        Words("The map opens where most of your photos were taken, so MapTiler learns roughly where that is.").padding(.top, 8)
        HStack(spacing: 10) {
            link("Map in MapTiler Cloud", .map, "map-link-map")
            Text("·").foregroundStyle(Palette.quiet)
            link("MapTiler keys", .keys, "map-link-keys")
        }
        .padding(.top, 15)
        Words("A key that is locked to a website does not work in Folium.").padding(.top, 8)
        if let problem = map.problem {
            Text(problem.explanation)
                .foregroundStyle(Palette.copper)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .background(Palette.well, in: .rect(cornerRadius: 7))
                .part("map-dialog-problem")
                .padding(.top, 15)
        }
        Field(name: "MapTiler API key",
              prompt: !map.hasKey ? "Paste your API key" : map.isOn ? "Enter a replacement key" : "Leave this empty to use the kept key",
              text: $key, isSecret: true, done: use)
            .padding(.top, 15)
        HStack(spacing: 8) {
            // It may be there although macOS did not hand it out.
            if map.hasKey || map.problem == .notRead {
                Button("Remove key") { Task { await map.forget() } }.buttonStyle(.folium).part("map-forget")
            }
            Spacer()
            if map.isOn {
                Button("Use offline map") {
                    map.turnOff()
                    close()
                }
                .buttonStyle(.folium)
                .part("map-offline")
            }
            Button(action: use) { Signed(map.isTrying ? "Asking MapTiler…" : map.isOn ? "Update key" : "Use Folium", .map) }
                .buttonStyle(.foliumPrimary)
                .disabled(map.isTrying)
                .part("dialog-done")
        }
        .padding(.top, 36)
        .task { await map.readKey() }
        .onDisappear { map.endTyping() }
    }

    private func use() {
        guard !map.isTrying, !(key.isEmpty && map.isOn) else { return }
        Task { if await map.use(key) { close() } }
    }

    private func link(_ title: String, _ page: MapTiler.Page, _ part: String) -> some View {
        Button { MapTiler.open(page) { openURL($0) } } label: {
            Text(title).underline().foregroundStyle(Palette.lit).frame(height: 21.7).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
        .help("Opens your browser")
        .part(part)
    }
}

/// Whom the map belongs to. MapTiler and OpenStreetMap ask that this can always be seen.
struct MapCredits: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .bottom) {
            Button { MapTiler.open(.maker) { openURL($0) } } label: {
                MapTilerLogo().frame(height: 23).contentShape(.rect)
            }
            .help("MapTiler")
            .accessibilityLabel("MapTiler")
            .part("map-logo")
            Spacer()
            HStack(spacing: 3) {
                credit("© MapTiler", .copyright)
                Text("·")
                credit("© OpenStreetMap contributors", .openStreetMap)
            }
            .font(.ui(10))
            .foregroundStyle(Color(0x21342B))
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(.white.opacity(0.867), in: .rect(cornerRadius: 3))
            .part("map-credits")
        }
        .buttonStyle(.plain)
        .padding(.leading, 9).padding(.trailing, 5).padding(.bottom, 5)
    }

    private func credit(_ title: String, _ page: MapTiler.Page) -> some View {
        Button { MapTiler.open(page) { openURL($0) } } label: { Text(title).underline().frame(height: 13).contentShape(.rect) }
            .accessibilityAddTraits(.isLink)
            .help("Opens your browser")
    }
}

// MARK: For checks

/// Paints squares instead of asking MapTiler, for checks of the window. Each has the same colour and a red mark
/// at three spots of the world, so that a square in the wrong place shows. Some keys stand for trouble.
final class PaintedMap: MapPictures {
    /// Keeps the key as long as the app runs.
    final class Pocket: MapKeyPlace {
        private let key = Mutex<String?>(nil)
        func read() -> String? { key.withLock { $0 } }
        func keep(_ key: String) { self.key.withLock { $0 = key } }
        func forget() { key.withLock { $0 = nil } }
    }

    /// How many squares were asked for since the start.
    static let asked = Mutex(0)
    private static let wasAway = Mutex(false)
    private static let marks = [(48.0, -124.45), (47.88, -123.6), (47.96, -124.02)]

    private let trouble: MapTilerProblem?
    private let left: Mutex<Int>

    /// What cannot be a key is turned down as MapTiler's own part does it.
    init?(key: String) {
        guard MapTiler.isKey(key) else { return nil }
        switch key {
        case "refusedkey": trouble = .refused
        case "limitedkey": trouble = .limited
        case "usedupkey": trouble = .tooMany
        case "unreachable":
            // The second try works.
            trouble = Self.wasAway.withLock { was in
                defer { was = true }
                return was ? nil : .away
            }
        default: trouble = nil
        }
        left = Mutex(key == "usedupkey" ? 6 : 0)
    }

    func close() {}

    func picture(of tile: MapTile) async throws(MapTilerProblem) -> Data {
        Self.asked.withLock { $0 += 1 }
        if let trouble {
            let isGood = left.withLock { left in
                left -= 1
                return left >= 0
            }
            if !isGood { throw trouble }
        }
        guard let picture = Self.paint(tile) else { throw .nothingThere }
        return picture
    }

    private static func paint(_ tile: MapTile) -> Data? {
        let side = Double(MapDrawing.side)
        /// The formula of the tiles, on its own, so that it proves the one of the map.
        func place(_ latitude: Double, _ longitude: Double) -> MapDrawing.Point {
            let angle = latitude * .pi / 180
            let across = (longitude + 180) / 360 * pow(2, Double(tile.zoom)) - Double(tile.column)
            let down = (1 - log(tan(angle) + 1 / cos(angle)) / .pi) / 2 * pow(2, Double(tile.zoom)) - Double(tile.row)
            return .init(across * side, down * side)
        }
        // A sea with an island and a lake on it, drawn by the same code as the real map.
        let sea = [MapDrawing.Point(0, 0), .init(side, 0), .init(side, side), .init(0, side)]
        let island = [place(48.04, -123.68), place(47.92, -123.68), place(47.92, -123.52), place(48.04, -123.52)]
        let lake = [place(48, -123.62), place(48, -123.58), place(47.97, -123.58), place(47.97, -123.62)]
        let drawing = MapDrawing(land: .init(red: 0x8A / 255, green: 0x9A / 255, blue: 0x5B / 255),
                                 water: .init(red: 0x51 / 255, green: 0x74 / 255, blue: 0x8C / 255), shores: [sea, island, lake])
        guard let ground = drawing.png().flatMap({ CGImageSourceCreateWithData($0 as CFData, nil) }).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(ground, in: CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(srgbRed: 0xC2 / 255, green: 0x36 / 255, blue: 0x2B / 255, alpha: 1))
        for (latitude, longitude) in marks {
            let middle = place(latitude, longitude)
            // Pictures count from the lower left corner here.
            context.fillEllipse(in: CGRect(x: middle.x - 14, y: side - middle.y - 14, width: 28, height: 28))
        }
        let png = NSMutableData()
        guard let image = context.makeImage(),
              let file = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? png as Data : nil
    }
}
