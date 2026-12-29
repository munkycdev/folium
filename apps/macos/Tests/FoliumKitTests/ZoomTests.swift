import FoliumBindings
import Foundation
@testable import FoliumKit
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

    @Test func aDragStartsFromWhatIsShown() {
        let zoom = Zoom()
        zoom.toggle(at: CGPoint(x: 0, y: 0))
        zoom.drag(from: zoom.middle, by: CGSize(width: -240, height: 0), size: size, in: frame)
        #expect(abs(zoom.offset(size: size, in: frame).width - 660) < 0.001, "it does not make up for what was hidden")
    }

    @Test func keysMoveItByHalfOfWhatIsShown() {
        let zoom = Zoom()
        zoom.toggle()
        zoom.show("left", size: size, in: frame)
        zoom.show("right", size: CGSize(width: 500, height: 300), in: frame)
        zoom.move(right: 1)
        #expect(abs(zoom.offset(size: size, in: frame).width + 300) < 0.001)
        for _ in 0..<9 { zoom.move(right: 1, down: -1) }
        #expect(abs(zoom.offset(size: size, in: frame).width + 900) < 0.001)
        zoom.move(right: -1)
        #expect(abs(zoom.offset(size: size, in: frame).width + 600) < 0.001, "the edge is no detour")
    }

    /// ADR 007: nothing smaller passes for the original.
    @Test func itSaysHowManyPixelsAreShown() {
        let raw = LibraryModel.ActualName(file: "a.RAF", isInside: true), jpeg = LibraryModel.ActualName(file: "a.JPG", isInside: false)
        #expect(raw.words(shown: (1200, 800), whole: (1200, 800)) == "Camera’s JPEG inside a.RAF · 1200 × 800 pixels")
        #expect(jpeg.words(shown: (800, 1200), whole: (1200, 800)) == "Actual size · a.JPG")
        #expect(jpeg.words(shown: (160, 120), whole: (6000, 4000)) == "This is a preview of a.JPG · 160 × 120 pixels")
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
        #expect(name == .init(file: jpeg.name, isInside: false) && data.starts(with: [0xFF, 0xD8]))
        guard case .picture(let inside, let remark) = await library.actualSize(raw.capture) else {
            Issue.record("no picture inside"); return
        }
        #expect(remark == .init(file: raw.name, isInside: true) && inside.starts(with: [0xFF, 0xD8]))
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

    @Test func aSmallPhotoDoesNotHoldBackTheLargeOneBesideIt() {
        let zoom = Zoom()
        let frame = CGSize(width: 600, height: 400)
        zoom.toggle()
        zoom.show("large", size: CGSize(width: 6000, height: 4000), in: frame)
        zoom.show("small", size: CGSize(width: 300, height: 200), in: frame)
        zoom.move(right: 8)
        let before = zoom.middle
        zoom.drag(from: before, by: CGSize(width: -3, height: 0), size: CGSize(width: 300, height: 200), in: frame)
        #expect(zoom.middle.x > before.x && zoom.middle.x < before.x + 0.02)
    }
}
