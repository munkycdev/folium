import FoliumBindings
import FoliumKit
import SwiftUI

/// The RAW file of a photo and its other picture, in the frame of Compare. There is nothing to choose here:
/// both files are one photo and stay it.
struct BesideView: View {
    let models: Models
    let beside: FilesBeside
    /// The height of the pictures.
    let height: CGFloat

    private var zoom: Zoom { models.navigator.zoom }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: zoom.isOn ? "One photo, two files · Actual size" : "One photo, two files", title: "RAW and \(Self.kind(beside.sides[1].file.name))",
                       close: models.navigator.close)
                .overlay(alignment: .trailing) {
                    HStack(spacing: 10) {
                        Text(zoom.isOn ? "Z whole photo   /   ⇧ and arrows move it   /   Esc closes" : "Z actual size   /   Esc closes")
                            .font(.ui(12)).foregroundStyle(Palette.quiet).lineLimit(1)
                        ZoomButton(zoom: zoom)
                    }
                    .padding(.trailing, 42)
                }
            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(beside.sides.enumerated()), id: \.element.id) { index, side in
                    VStack(alignment: .leading, spacing: 4.6) {
                        BesidePicture(side: side, zoom: zoom, part: "actual-\(index)").frame(height: height).background(Palette.behind)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(side.file.name).font(.ui(14)).lineLimit(1).truncationMode(.middle)
                            Text(side.words).font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit().lineLimit(1)
                        }
                        .frame(height: 39.4)
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity)
                    .part("beside-\(index)")
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(side.file.name)
                }
            }
        }
        .padding(25)
        .box(Palette.viewer)
        // It ends with the view, and gives the memory back.
        .task { await models.edit.develop(beside) }
        .part("beside-view")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Two files of one photo")
    }

    /// "JPEG", or the ending of the name.
    static func kind(_ name: String) -> String {
        let ending = (name as NSString).pathExtension.uppercased()
        return ["JPG", "JPE"].contains(ending) ? "JPEG" : ending
    }
}

private struct BesidePicture: View {
    let side: FilesBeside.Side
    let zoom: Zoom
    let part: String
    /// Kept, because a drag draws them again and again.
    @State private var image: CGImage?
    @State private var whole: CGImage?

    var body: some View {
        Group {
            if let trouble = side.trouble {
                VStack(spacing: 10) {
                    Icon(.photo, 31).foregroundStyle(Palette.faint)
                    Text(trouble).font(.ui(13)).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(30)
            } else if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if zoom.isOn, let whole { ActualPicture(picture: whole, zoom: zoom, part: part) }
        }
        .overlay(alignment: .bottom) {
            if side.trouble == nil, side.shown == nil || zoom.isOn && side.whole == nil {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text(side.shown == nil ? "Developing…" : "Developing all pixels…").font(.ui(12)).foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Color(0x111111).opacity(0.6), in: .capsule)
                .padding(.bottom, 12)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: side.shown?.id, initial: true) { image = side.shown?.picture.image }
        .onChange(of: side.whole?.id, initial: true) { whole = side.whole?.picture.image }
    }
}

/// The way to see both files of a photo side by side, where a photo has two such files.
struct BesideButton: View {
    let models: Models

    var body: some View {
        let files = models.library.details?.files ?? []
        if models.library.selected.count == 1, let other = files.first(where: { $0.kind == .image }), files.contains(where: { $0.kind == .raw }) {
            Button { models.toggleBeside() } label: {
                Signed("RAW and \(BesideView.kind(other.name)) side by side", .compare)
                    .font(.ui(13, .medium))
                    .foregroundStyle(Palette.quiet)
                    .frame(height: 30)
                    .padding(.leading, 10)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Shows both files of this photo · ⇧C")
            .part("beside")
        }
    }
}
