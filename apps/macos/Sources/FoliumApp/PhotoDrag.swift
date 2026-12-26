import FoliumKit
import SwiftUI
import UniformTypeIdentifiers

/// Photos on their way to an album or to the Lightbox. Only their numbers in the catalog
/// travel, and only inside this app. The photos stay where they are, and no file is involved.
/// macOS makes this type. One of our own would have to be declared, or no target would see it.
private let draggedPhotos = UTType(filenameExtension: "folium-photos", conformingTo: .data) ?? .data

/// A place that takes photos.
enum PhotoPlace {
    case album(AlbumInfo), lightbox
}

extension Models {
    /// A photo takes the whole selection along if it is part of it.
    @MainActor func drag(_ index: Int) -> NSItemProvider {
        library.include(index)
        let photos = library.selected.sorted()
        let item = NSItemProvider()
        item.registerDataRepresentation(for: draggedPhotos, visibility: .ownProcess) { done in
            done(try? JSONEncoder().encode(photos), nil)
            return nil
        }
        return item
    }

    @MainActor fileprivate func drop(_ photos: [Int64], on place: PhotoPlace) async {
        Acceptance.trace("drop \(photos) selected \(library.selected) sum \((try? library.folium.sumOf(captures: photos))?.inLightbox as Any)")
        switch place {
        case .album(let album): await albums.choose(.include, for: photos, in: album)
        case .lightbox:
            // Dropping only ever adds.
            if (try? library.folium.sumOf(captures: photos))?.inLightbox == true {
                library.say("Already in the Lightbox")
            } else if library.selected == Set(photos) {
                await library.toggleLightbox()
            } else {
                library.say("The selection has changed. Drag the photos again.")
            }
        }
    }
}

/// Lights up under dragged photos, and takes them.
struct PhotoTarget: ViewModifier {
    let models: Models
    /// Nil for a place that takes none.
    let place: PhotoPlace?
    @State private var isOver = false

    func body(content: Content) -> some View {
        if let place {
            content
                .overlay { if isOver { light.part("drop-here").allowsHitTesting(false) } }
                .contentShape(.rect)
                .onDrop(of: [draggedPhotos], isTargeted: $isOver) { items in
                    Acceptance.trace("dropped \(items.count)")
                    guard let item = items.first else { return false }
                    _ = item.loadDataRepresentation(for: draggedPhotos) { data, error in
                        Acceptance.trace("loaded \(data?.count ?? -1) \(String(describing: error))")
                        guard let photos = data.flatMap({ try? JSONDecoder().decode([Int64].self, from: $0) }) else { return }
                        Task { await models.drop(photos, on: place) }
                    }
                    return true
                }
        } else {
            content
        }
    }

    private var light: some View {
        RoundedRectangle(cornerRadius: 8).fill(Palette.sage.opacity(0.1)).strokeBorder(Palette.sage)
    }
}

/// What hangs on the pointer: the photo, and how many come along.
struct DragPicture: View {
    let models: Models
    let index: Int

    var body: some View {
        let library = models.library
        let photo = library.item(at: index)
        let count = photo.map { library.selected.contains($0.capture) } == true ? library.selected.count : 1
        Picture(data: photo.flatMap { library.thumbnails[$0.capture] }, isVideo: photo?.hasVideo == true)
            .frame(width: 90, height: 64)
            .clipShape(.rect(cornerRadius: 5))
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text(count.formatted()).font(.ui(11, .semibold)).foregroundStyle(Color(0x191B19))
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Palette.copper, in: .capsule)
                        .padding(4)
                }
            }
    }
}
