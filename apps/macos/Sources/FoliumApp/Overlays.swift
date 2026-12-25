import FoliumKit
import SwiftUI

/// The selected photo, as large as the place of the grid allows.
struct QuickLook: View {
    let models: Models

    var body: some View {
        let library = models.library
        let item = library.selectedIndex.flatMap { library.item(at: $0) }
        VStack(spacing: 14) {
            LargePicture(library: library, capture: library.selection, isVideo: item?.hasVideo == true)
            HStack(spacing: 12) {
                IconButton(name: "Previous photo", symbol: "chevron.left") { move(-1) }
                Text(item?.name ?? "").font(.ui(13, .medium))
                Stars(rating: Int(library.details?.rating ?? 0), size: 13, width: 19) { stars in
                    Task { await library.rate(stars) }
                }
                IconButton(name: "Next photo", symbol: "chevron.right") { move(1) }
                IconButton(name: "Close · Space", symbol: "xmark") { models.navigator.toggleQuickLook() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .part("quick-look")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Look")
    }

    private func move(_ offset: Int) {
        Task {
            if let index = await models.library.moveSelection(by: offset) { models.library.reveal(index) }
        }
    }
}

/// Two photos beside each other.
struct CompareView: View {
    let models: Models

    var body: some View {
        let library = models.library
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ForEach(library.selected.sorted(), id: \.self) { capture in
                    VStack(spacing: 10) {
                        LargePicture(library: library, capture: capture)
                        Text((try? library.folium.libraryDetails(capture: capture))?.files.first?.name ?? "")
                            .font(.ui(13, .medium))
                    }
                }
            }
            Button("Back to the grid") { models.navigator.toggleCompare() }.buttonStyle(.folium)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .part("compare-view")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare")
    }
}

/// The best picture the catalog holds. Originals can be offline, so it says when it
/// is only a preview.
struct LargePicture: View {
    let library: LibraryModel
    let capture: Int64?
    var isVideo = false

    var body: some View {
        let data = capture.flatMap { library.thumbnails[$0] ?? (try? library.folium.thumbnail(capture: $0)).flatMap { $0 } }
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("Preview")
            } else {
                ContentUnavailableView(isVideo ? "No poster frame yet" : "No preview yet",
                                       systemImage: isVideo ? "video" : "photo",
                                       description: Text("It is made when the file can be read."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
