import FoliumKit
import SwiftUI

/// The place for editing. This build cannot edit, and says so.
struct EditScreen: View {
    let models: Models

    private var library: LibraryModel { models.library }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                IconButton(name: "Back to the Catalog", sign: .back) { models.navigator.open(.catalog) }
                Text(library.details?.files.first?.name ?? "No photo selected").font(.ui(14, .semibold))
                Text("Preview").font(.ui(12.5)).foregroundStyle(Palette.quiet)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 55)
            .background(Palette.header)
            .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
            LargePicture(library: library, capture: library.selection)
                .padding(16)
                .background(Color(0x202120))
            Label("Editing is not built yet. Nothing on this page can change a photo.", systemImage: "info.circle")
                .font(.ui(13))
                .foregroundStyle(Palette.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(Palette.header)
            filmstrip
        }
        .part("edit-page")
    }

    private var filmstrip: some View {
        let middle = library.selectedIndex ?? 0
        let near = max(0, middle - 20)..<min(library.total, middle + 21)
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 7) {
                    ForEach(near, id: \.self) { index in
                        let item = library.item(at: index)
                        let isShown = index == library.selectedIndex
                        Button {
                            if item?.isVideo == true { library.say("A video cannot be edited.") } else { library.select(index) }
                        } label: {
                            VStack(spacing: 5) {
                                Picture(data: item.flatMap { library.thumbnails[$0.capture] }, isVideo: item?.hasVideo == true)
                                    .frame(width: 84, height: 57)
                                    .padding(2)
                                    .overlay {
                                        if isShown { RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.copper, lineWidth: 2) }
                                    }
                                Text(item?.stem ?? " ").font(.ui(11))
                                    .foregroundStyle(isShown ? Color(0xEFA66B) : Palette.quiet)
                            }
                        }
                        .buttonStyle(.plain)
                        .part("strip-\(index)")
                        .accessibilityLabel(item?.name ?? "Loading")
                        .accessibilityAddTraits(isShown ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 7)
            }
            .onAppear { reader.scrollTo(middle, anchor: .center) }
        }
        .frame(height: 114)
        .background(Palette.sunken)
        .task(id: near) { await library.look(at: near) }
    }
}
