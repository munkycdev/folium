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
    // What the app and its service say to each other.
    .target(name: "FoliumLink"),
    .target(name: "FoliumKit", dependencies: ["FoliumBindings", "FoliumLink"]),
    .testTarget(name: "FoliumKitTests", dependencies: ["FoliumKit"]),
]

#if os(macOS)
    targets.append(.executableTarget(name: "FoliumApp", dependencies: ["FoliumKit"]))
    // The service in the bundle, which starts the program that develops photos (ADR 028).
    targets.append(.executableTarget(name: "FoliumDevelop", dependencies: ["FoliumLink"]))
#endif

let package = Package(
    name: "Folium",
    platforms: [.macOS(.v26)],
    targets: targets
)
