import FoliumBindings
import Foundation
import FoliumKit
import Testing

/// ADR 017: the actual size is that of the original, and a preview never passes for it.
@MainActor
struct ZoomTests {
    private let frame = CGSize(width: 600, height: 400)
    private let size = CGSize(width: 2400, height: 800)

    @Test func aDragStopsAtTheEdges() {
        let zoom = Zoom()
        zoom.toggle()
        #expect(zoom.isOn && zoom.offset(size: size, in: frame) == .zero)
        zoom.drag(from: zoom.middle, by: CGSize(width: -240, height: 80), size: size, in: frame)
        let moved = zoom.offset(size: size, in: frame)
        #expect(abs(moved.width + 240) < 0.001 && abs(moved.height - 80) < 0.001)
        zoom.drag(from: zoom.middle, by: CGSize(width: 9000, height: -9000), size: size, in: frame)
        let edge = zoom.offset(size: size, in: frame)
        #expect(abs(edge.width - 900) < 0.001 && abs(edge.height + 200) < 0.001)
        // A smaller photo beside it stays in the middle, and does not lose the place.
        #expect(zoom.offset(size: CGSize(width: 500, height: 300), in: frame) == .zero)
        #expect(abs(zoom.offset(size: size, in: frame).width - 900) < 0.001)
        zoom.toggle()
        zoom.toggle(at: CGPoint(x: 0.25, y: 0.5))
        #expect(!zoom.isOn == false && abs(zoom.offset(size: size, in: frame).width - 600) < 0.001)
    }

    @Test func theOriginalIsReadOnlyFromTheDriveAndSaysWhatItIs() async throws {
        let library = try await CatalogTests().library()
        let folium = library.folium
        await library.look(at: 0..<library.total)
        let items = (0..<library.total).compactMap { library.item(at: $0) }
        let raw = try #require(items.first { $0.hasRaw && !$0.hasImage })
        let jpeg = try #require(items.first { !$0.hasRaw && $0.hasImage && $0.archived && !$0.hasVideo })
        folium.simulateArchive(volume: "field")
        guard case .picture(let data, let name) = await library.actualSize(jpeg.capture) else {
            Issue.record("no picture"); return
        }
        #expect(name == "Actual size · \(jpeg.name)" && data.starts(with: [0xFF, 0xD8]))
        guard case .picture(let inside, let remark) = await library.actualSize(raw.capture) else {
            Issue.record("no picture inside"); return
        }
        #expect(remark == "Actual size · Camera’s JPEG inside \(raw.name)" && inside.starts(with: [0xFF, 0xD8]))
        folium.simulateArchive(volume: nil)
        #expect(await library.actualSize(jpeg.capture)
            == .preview("This is a preview. Connect Field SSD to see the actual size."))
        if let film = items.first(where: \.isVideo) {
            #expect(await library.actualSize(film.capture)
                == .preview("This is a preview. The archive has no copy to show in its actual size."))
        }
    }

    @Test func whatIsLargeEndsTheZoomWhenItCloses() async throws {
        let library = try await CatalogTests().library()
        let navigator = Navigator(library: library)
        library.select(0)
        navigator.toggleQuickLook()
        navigator.zoom.toggle()
        await library.moveSelection(by: 1)
        #expect(navigator.zoom.isOn, "the next photo is shown in the same place")
        navigator.close()
        #expect(!navigator.zoom.isOn)
    }
}
