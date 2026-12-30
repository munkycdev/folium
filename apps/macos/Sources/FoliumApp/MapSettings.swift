import FoliumKit
import FoliumMapTiler
import Synchronization
import SwiftUI

extension OnlineMap {
    /// The map of MapTiler for this start of the app.
    static func forThisStart(isFirstLook: Bool) -> OnlineMap {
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
                             connect: @escaping @Sendable (String) -> (any MapPieces)?) -> OnlineMap {
        OnlineMap(place: place, settings: settings, connect: connect)
    }
}

/// Where the key for MapTiler is typed, and where the offline map is chosen again.
struct MapSettingsDialog: View {
    let map: OnlineMap
    let close: () -> Void
    @State private var key = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        DialogHead(eyebrow: "Explore · Places", title: "Folium · MapTiler", close: close)
        Words("Use your custom Folium map with your pins, or keep browsing the offline map.").padding(.top, 11)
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

/// Stands in for MapTiler while somebody checks the window. Some keys stand for trouble.
final class PaintedMap: MapPieces {
    /// Keeps the key as long as the app runs.
    final class Pocket: MapKeyPlace {
        private let key = Mutex<String?>(nil)
        func read() -> String? { key.withLock { $0 } }
        func keep(_ key: String) { self.key.withLock { $0 = key } }
        func forget() { key.withLock { $0 = nil } }
    }

    /// How many pieces were asked for since the start.
    static let asked = Mutex(0)
    private static let wasAway = Mutex(false)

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
        // The style and what the map shows first.
        left = Mutex(key == "usedupkey" ? 2 : 0)
    }

    func close() {}

    func piece(_ piece: MapPiece) async throws(MapTilerProblem) -> Data {
        Self.asked.withLock { $0 += 1 }
        let isGood = left.withLock { left in
            left -= 1
            return left >= 0
        }
        if let trouble, !isGood { throw trouble }
        return Data()
    }
}
