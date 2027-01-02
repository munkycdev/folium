// swift-tools-version: 6.2
import PackageDescription

// tools/app.py builds the Rust library and generates the bindings first.
let engine: [LinkerSetting] = [.unsafeFlags(["-L../../target/debug", "-lfolium_ffi"])]

var targets: [Target] = [
    .systemLibrary(name: "folium_ffiFFI"),
    .target(
        name: "FoliumBindings",
        dependencies: ["folium_ffiFFI"],
        swiftSettings: [.swiftLanguageMode(.v5)],  // UniFFI's output, not ours
        linkerSettings: engine
    ),
    // What the app and its services say to each other.
    .target(name: "FoliumLink"),
    // The file that goes online for the map.
    .target(name: "FoliumMapTiler"),
    // The other one, which sends shared albums to Folium's own site.
    .target(name: "FoliumSite"),
    .target(name: "FoliumKit", dependencies: ["FoliumBindings", "FoliumLink", "FoliumMapTiler"]),
    .testTarget(name: "FoliumKitTests", dependencies: ["FoliumKit", "FoliumMapTiler", "FoliumSite"]),
]

#if os(macOS)
    targets.append(.executableTarget(name: "FoliumApp", dependencies: ["FoliumKit", "FoliumMapTiler"]))
    // The service in the bundle, which starts the program that develops photos (ADR 028).
    targets.append(.executableTarget(name: "FoliumDevelop", dependencies: ["FoliumLink"]))
    // The other one, which asks MapTiler for the map. It has nothing that could read a photo.
    targets.append(.executableTarget(name: "FoliumMap", dependencies: ["FoliumLink", "FoliumMapTiler"]))
    // The third, which sends shared albums and holds the key for it. It gets bytes and no file (ADR 030).
    targets.append(.executableTarget(name: "FoliumSend", dependencies: ["FoliumLink", "FoliumSite"]))
    // The fourth, which alone may make a file, and only where somebody has just picked a place for it (ADR 039).
    targets.append(.executableTarget(name: "FoliumSave", dependencies: ["FoliumLink"]))
    // The fifth, which looks for faces in small pictures that it gets as bytes (ADR 045).
    targets.append(.executableTarget(name: "FoliumFaces", dependencies: ["FoliumLink"]))
    // The part that draws the map with relief (ADR 033). It has neither a photo nor the file that goes online. macOS starts
    // it in its own way, as it does every extension.
    targets.append(.executableTarget(name: "FoliumRelief", dependencies: ["FoliumLink"],
                                     linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]))
#endif

let package = Package(
    name: "Folium",
    platforms: [.macOS(.v26)],
    targets: targets
)
