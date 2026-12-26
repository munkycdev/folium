import FoliumKit
import SwiftUI

/// The place for shared albums. This build cannot share, and says so.
struct SharedScreen: View {
    let models: Models

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Shared albums").font(.display(34)).accessibilityAddTraits(.isHeader)
            ContentUnavailableView {
                Label { Text("Nothing is shared") } icon: { Icon(.people, 44) }
            } description: {
                Text("Sharing is not built yet, and this build has no way to upload anything. Later, guests with a code will see only the pictures that you have approved, without names, places or originals.")
            } actions: {
                Button("Back to the Catalog") { models.navigator.open(.catalog) }.buttonStyle(.folium)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
        .part("shared-page")
    }
}
