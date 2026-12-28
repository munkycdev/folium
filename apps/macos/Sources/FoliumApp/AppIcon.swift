import SwiftUI

/// The icon in the Dock: Folium's mark as the Catalog shows it, with its one copper blade, on the green
/// of the window. It is drawn, because a Swift package has no bundle that could hold a file for it.
struct AppIcon: View {
    /// The measures of an icon of macOS, in a square of 1024.
    private static let side: CGFloat = 1024

    var body: some View {
        ApertureMark(module: .catalog)
            .frame(width: 580, height: 580)
            .frame(width: 824, height: 824)
            .background(LinearGradient(colors: [Color(0x2B352F), Color(0x181D1A)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 185, style: .continuous))
            .frame(width: Self.side, height: Self.side)
    }

    @MainActor static func show() {
        let renderer = ImageRenderer(content: AppIcon())
        guard let image = renderer.nsImage else { return }
        // The Dock scales it, and asks for points.
        image.size = NSSize(width: 512, height: 512)
        NSApp.applicationIconImage = image
        if let t = image.tiffRepresentation, let b = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? b.write(to: URL(fileURLWithPath: "/tmp/icon.png")) }
    }
}
