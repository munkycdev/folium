import AppKit
import FoliumKit
import SwiftUI

/// The place for editing: the photo in the middle, presets and versions to the left, and what can be
/// set to the right. Nothing here can change a file (ADR 023).
struct EditScreen: View {
    let models: Models
    @Binding var asking: Asking?
    @AppStorage("sidebar width") private var left = 216.0
    @AppStorage("inspector width") private var right = 270.0
    @Environment(\.windowWidth) private var window

    private var library: LibraryModel { models.library }
    private var edit: EditModel { models.edit }

    var body: some View {
        HStack(spacing: 0) {
            if models.navigator.showsSidebar {
                EditSide(models: models, asking: $asking)
                    .frame(width: Navigator.width(left, in: Navigator.sidebarWidths, window: window) - 1)
                    .background(Palette.headerSide)
                    .padding(.trailing, 1)
                    .background(Palette.line)
                    .part("edit-left")
            }
            VStack(spacing: 0) {
                EditBar(models: models)
                if let note = edit.smallNote { SmallNote(edit: edit, note: note) }
                EditStage(models: models)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.behind)
                    .part("edit-stage")
                EditMeta(models: models)
                EditStrip(models: models)
            }
            EditSettings(models: models, asking: $asking)
                .frame(width: Navigator.width(right, in: Navigator.inspectorWidths, window: window) - 1)
                .background(Palette.inspector)
                .padding(.leading, 1)
                .background(Palette.line)
                .part("edit-right")
        }
        .part("edit-page")
        .task(id: library.selection) { if let photo = library.selection { await edit.open(photo) } }
    }
}

// MARK: Around the picture

/// The way back, what is open, and how it is shown.
private struct EditBar: View {
    let models: Models

    private var edit: EditModel { models.edit }

    var body: some View {
        HStack(spacing: 0) {
            IconButton(name: "Back · Esc", sign: .back, width: 26, size: 17) { models.leaveEdit() }.part("edit-back")
            title.padding(.leading, 10)
            if edit.state == .opening {
                Text("Opening…").font(.ui(12)).foregroundStyle(Palette.quiet).padding(.leading, 10)
            }
            Spacer(minLength: 12)
            IconButton(name: edit.isSmall ? "Actual size needs the original" : "Actual size · Z", sign: .search, isOn: edit.zoom.isOn, width: 26, size: 17) { edit.toggleClose() }
                .disabled(!edit.zoom.isOn && !edit.canLookClose)
                .part("edit-zoom")
                .padding(.trailing, 10)
            Segments(names: EditModel.Stage.allCases.map(\.title), chosen: EditModel.Stage.allCases.firstIndex(of: edit.stage) ?? 0,
                     parts: EditModel.Stage.allCases.map { "stage-\($0.rawValue)" }) { edit.stage = EditModel.Stage.allCases[$0] }
                .padding(.trailing, 10)
            IconButton(name: "Lights out · L", sign: .moon, width: 26, size: 17) { edit.isDark = true }
                .disabled(edit.after == nil)
                .part("edit-dark")
        }
        .padding(.horizontal, 15)
        .frame(height: 55)
        .background(LinearGradient(colors: [Palette.headerSide, Palette.canvas], startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
        .part("edit-bar")
    }

    /// A photo with several files says which one is open, and can open another.
    @ViewBuilder private var title: some View {
        let name = Text(edit.file?.name ?? models.library.details?.files.first?.name ?? "No photo selected")
            .font(.ui(14, .semibold))
            .foregroundStyle(Palette.ivory)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(height: 18.2)
            .part("edit-title")
        if edit.files.count > 1, let photo = edit.photo {
            Menu {
                ForEach(edit.files, id: \.asset) { file in
                    Toggle(file.hasEdits ? "\(file.name) · edited" : file.name, isOn: Binding { file.asset == edit.file?.asset } set: { _ in
                        Task { await edit.open(photo, file: file.asset) }
                    })
                }
            } label: {
                HStack(spacing: 6) {
                    name
                    Icon(.open, 12).foregroundStyle(Palette.quiet)
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("The files of this photo")
            .accessibilityLabel("File \(edit.file?.name ?? "")")
        } else {
            name.accessibilityAddTraits(.isHeader)
        }
    }
}

/// Says that the page shows a smaller copy, and changes to the original once it is there (ADR 038).
private struct SmallNote: View {
    let edit: EditModel
    let note: String

    var body: some View {
        HStack(spacing: 9) {
            Icon(.drive, 15).foregroundStyle(Palette.sage)
            Text(note).foregroundStyle(Palette.ivory).lineLimit(1).layoutPriority(1)
            Text(edit.originalIsHere ? "What you have set goes with it." : "The finished picture waits for the original.")
                .foregroundStyle(Palette.quiet).lineLimit(1)
            Spacer(minLength: 8)
            if edit.originalIsHere {
                Button("Use the original") { Task { await edit.changeToOriginal() } }
                    .buttonStyle(.folium)
                    .part("edit-use-original")
            }
        }
        .font(.ui(12))
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(Color(0x1C201E))
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .part("edit-small")
    }
}

/// Some choices in a row, one of them on.
struct Segments: View {
    let names: [String]
    let chosen: Int
    let parts: [String]
    var isWide = false
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { index in
                let isOn = index == chosen
                Button { choose(index) } label: {
                    Text(names[index])
                        .font(.ui(12, .medium))
                        .foregroundStyle(isOn ? Palette.ivory : Palette.quiet)
                        .lineLimit(1)
                        .padding(.horizontal, isWide ? 0 : 11)
                        .frame(maxWidth: isWide ? .infinity : nil)
                        .frame(height: 28)
                        .background(isOn ? Color(0x393F3A) : .clear, in: .rect(cornerRadius: 5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .part(parts[index])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(0x111512), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.063)) }
    }
}

/// Which camera and when, and the ways to go back and to leave.
private struct EditMeta: View {
    let models: Models

    private var edit: EditModel { models.edit }

    var body: some View {
        HStack(spacing: 10) {
            if let camera = models.openFile?.camera {
                Text(camera).lineLimit(1)
                Text("·")
            }
            Text(kind).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Button { edit.undo() } label: {
                HStack(spacing: 7) {
                    Icon(.rotate, 14)
                    Text("Undo").font(.ui(13, .medium))
                }
                .padding(.horizontal, 10)
                .frame(height: 33)
                .contentShape(.rect)
            }
            .buttonStyle(Undimmed())
            .disabled(!edit.canUndo)
            .opacity(edit.canUndo ? 1 : 0.4)
            .help("Undo · ⌘Z. Redo · ⇧⌘Z")
            .part("edit-undo")
            Button { models.leaveEdit() } label: {
                Signed("Done", .check)
                    .font(.ui(13, .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 29)
                    .background(Palette.sage, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(0xA1C3AB)) }
                    .contentShape(.rect)
            }
            .buttonStyle(Undimmed())
            .part("edit-done")
        }
        .font(.ui(12))
        .foregroundStyle(Palette.quiet)
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(Color(0x1C201E))
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .part("edit-meta")
    }

    /// "RAW · Oct 11, 2025".
    private var kind: String {
        let day = models.library.details?.captured.map { PhotoTime.text(String($0.prefix(10))) } ?? "No date"
        guard let file = edit.file else { return day }
        return (file.isRaw ? "RAW" : (file.name as NSString).pathExtension.uppercased()) + " · " + day
    }
}

/// The photos of the view that the page was opened from. A video among them cannot be opened.
private struct EditStrip: View {
    let models: Models

    private var library: LibraryModel { models.library }

    var body: some View {
        let middle = min(max(library.selectedIndex ?? library.leftAt ?? 0, 0), max(library.total - 1, 0))
        let near = max(0, middle - 40)..<min(library.total, middle + 41)
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 7) {
                    ForEach(near, id: \.self, content: photo)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
            }
            .onAppear { reader.scrollTo(middle, anchor: .center) }
            // One that can be seen stays where it is.
            .onChange(of: library.selectedIndex) { _, index in
                if let index { withAnimation(.easeOut(duration: 0.15)) { reader.scrollTo(index) } }
            }
        }
        .frame(height: 114, alignment: .top)
        .background(Color(0x151716))
        .part("edit-strip")
        .task(id: near) { await library.look(at: near) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photos")
    }

    private func photo(_ index: Int) -> some View {
        let item = library.item(at: index)
        let isOpen = index == library.selectedIndex
        let isVideo = item?.isVideo == true
        return Button { if isVideo { library.say("A video cannot be edited.") } else { library.select(index) } } label: {
            VStack(spacing: 4) {
                Picture(data: item.flatMap { library.thumbnails[$0.capture] }, isVideo: isVideo)
                    .opacity(isVideo ? 0.4 : 1)
                    .frame(width: 84, height: 57)
                    .clipShape(.rect(cornerRadius: 2))
                    .padding(2)
                    .overlay { if isOpen { RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.copper, lineWidth: 2) } }
                Text(item?.stem ?? " ").font(.ui(10.5)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(isOpen ? Color(0xE8B28A) : Palette.quiet)
            }
            .frame(width: 88, height: 91, alignment: .top)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(index)
        .part("strip-\(index)")
        .accessibilityLabel(item.map { $0.edited ? "\($0.name), edited" : $0.name } ?? "Loading")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

// MARK: The picture

/// One picture of the helper. It is drawn anew only when it is another one.
struct Print: View, Equatable {
    let shown: EditModel.Shown
    let name: String

    nonisolated static func == (one: Print, other: Print) -> Bool { one.shown.id == other.shown.id && one.name == other.name }

    var body: some View {
        if let image = shown.picture.image {
            Image(image, scale: 1, label: Text(name)).resizable().interpolation(.high)
        }
    }
}

extension Developed {
    /// Its pixels for macOS, without a copy of them.
    var image: CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3), let data = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The photo as large as its place allows, with the changes, without them, or both.
private struct EditStage: View {
    let models: Models

    private var edit: EditModel { models.edit }

    var body: some View {
        // The page is drawn a moment before its photo is opened.
        if let trouble = edit.trouble, edit.state != .closed || models.library.selection == nil {
            Unopened(models: models, trouble: trouble)
        } else if edit.zoom.isOn, edit.finishedSize != nil {
            CloseStage(edit: edit).modifier(Sized(edit: edit))
        } else if let shown = edit.onStage ?? edit.after {
            GeometryReader { space in
                let size = Self.fit(shown.picture, in: space.size)
                picture(size)
                    .frame(width: size.width, height: size.height)
                    .shadow(color: .black.opacity(0.13), radius: 6, y: 4)
                    .part("edit-picture")
                    .frame(width: space.size.width, height: space.size.height)
                    .overlay {
                        // It may begin beside the photo.
                        if edit.showsMask, edit.onStage != nil {
                            MaskLayer(edit: edit, frame: CGRect(x: (space.size.width - size.width) / 2, y: (space.size.height - size.height) / 2,
                                                                width: size.width, height: size.height))
                        }
                    }
            }
            .modifier(Sized(edit: edit))
        } else {
            // The picture of the Catalog stands in until the photo is open.
            LargePicture(library: models.library, capture: models.library.selection).modifier(Sized(edit: edit))
        }
    }

    /// As the mockup does it: on whole points, and never larger than its place.
    static func fit(_ picture: Developed, in space: CGSize) -> CGSize {
        let (width, height) = (CGFloat(picture.width), CGFloat(picture.height))
        let scale = min(space.width / width, space.height / height)
        return CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    }

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        if let (before, after) = edit.halves {
            Print(shown: after, name: "After").equatable()
                .overlay(alignment: .leading) {
                    Print(shown: before, name: "Before").equatable()
                        .mask(alignment: .leading) { Rectangle().frame(width: size.width * edit.split) }
                }
                .overlay(alignment: .topLeading) { label("Before").padding(13) }
                .overlay(alignment: .topTrailing) { label("After").padding(13) }
                .overlay(alignment: .leading) { divider.offset(x: size.width * edit.split - 13.5) }
                .contentShape(.rect)
                .pointerStyle(.columnResize)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    edit.split = max(0, min(drag.location.x / size.width, 1))
                })
        } else if let shown = edit.onStage {
            Print(shown: shown, name: edit.stage == .before ? "Before" : "After").equatable()
                .overlay { if shown.isWhole { CropEditor(edit: edit, size: size) } }
        } else {
            Palette.behind.overlay { ProgressView().controlSize(.small) }
        }
    }

    private var divider: some View {
        ZStack {
            Palette.ivory.frame(width: 1.5).part("split-line")
            Text("‹ ›").font(.ui(11)).kerning(1).foregroundStyle(Color(0x17241C))
                .frame(width: 27, height: 27)
                .background(Palette.ivory, in: .circle)
                .shadow(color: .black.opacity(0.27), radius: 4, y: 2)
        }
        .frame(width: 27)
        .accessibilityElement()
        .accessibilityLabel("Line between before and after")
        .accessibilityValue("\(Int(edit.split * 100)) percent")
        .accessibilityAdjustableAction { edit.split = max(0, min(edit.split + ($0 == .increment ? 0.05 : -0.05), 1)) }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.ui(11)).foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(height: 25.4)
            .background(Color(0x141915).opacity(0.72), in: .rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.19)) }
            .allowsHitTesting(false)
    }
}

/// The frame of the crop over the whole photo. What falls away is darkened.
private struct CropEditor: View {
    let edit: EditModel
    let size: CGSize
    /// The drag at work: where it began, and what it took. That is nothing if the frame could not be taken.
    private struct Hold { let start: CGPoint, grip: EditModel.Grip? }
    @State private var hold: Hold?

    /// How far the pointer may be from an edge to take it.
    private static let grip: CGFloat = 12

    var body: some View {
        if let frame = edit.drawnFrame, let reach = edit.cropReach {
            let place = CGRect(x: (frame.x - reach.x) / reach.w * size.width, y: (frame.y - reach.y) / reach.h * size.height,
                               width: frame.w / reach.w * size.width, height: frame.h / reach.h * size.height)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(place)
                }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                if edit.isCropping {
                    lines(in: place)
                    inside(place, frame)
                    ForEach(CropHandle.allCases.filter { $0 != .inside }) { handle($0, place, reach) }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .coordinateSpace(.named("crop"))
        }
    }

    private func lines(in place: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for third in 1...2 {
                    let (x, y) = (place.minX + place.width * CGFloat(third) / 3, place.minY + place.height * CGFloat(third) / 3)
                    path.move(to: CGPoint(x: x, y: place.minY))
                    path.addLine(to: CGPoint(x: x, y: place.maxY))
                    path.move(to: CGPoint(x: place.minX, y: y))
                    path.addLine(to: CGPoint(x: place.maxX, y: y))
                }
            }
            .stroke(.white.opacity(0.35), lineWidth: 1)
            Path(place).stroke(Palette.ivory, lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }

    private func inside(_ place: CGRect, _ frame: CropFrame) -> some View {
        Color.clear.contentShape(.rect)
            .frame(width: place.width, height: place.height)
            .part("crop-frame")
            .pointerStyle(.grabIdle)
            .gesture(drag(.inside))
            .offset(x: place.minX, y: place.minY)
            .accessibilityElement()
            .accessibilityLabel("Frame of the crop")
            .accessibilityValue("\(Int((frame.w * 100).rounded())) percent of the width, \(Int((frame.h * 100).rounded())) percent of the height")
            .accessibilityHint("The arrow keys move it. Adjusting makes it larger or smaller")
            .accessibilityAdjustableAction { direction in
                let way = direction == .increment ? 0.02 : -0.02
                guard let grip = edit.grip() else { return }
                edit.draw(.bottomRight, grip, by: CGSize(width: way, height: way))
                edit.letGo()
            }
    }

    /// A corner, or a side between two corners.
    private func handle(_ handle: CropHandle, _ place: CGRect, _ reach: CropFrame) -> some View {
        let (side, grip) = (handle.side, Self.grip)
        let isCorner = side.x != 0 && side.y != 0
        let width = side.x == 0 ? max(grip, place.width - grip * 2) : grip * 2
        let height = side.y == 0 ? max(grip, place.height - grip * 2) : grip * 2
        let middle = CGPoint(x: place.midX + place.width / 2 * side.x, y: place.midY + place.height / 2 * side.y)
        return RoundedRectangle(cornerRadius: 2).fill(Palette.ivory)
            .frame(width: isCorner ? 11 : side.x == 0 ? 22 : 4, height: isCorner ? 11 : side.y == 0 ? 22 : 4)
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .frame(width: width, height: height)
            .contentShape(.rect)
            .part("handle-\(handle.rawValue)")
            .pointerStyle(.frameResize(position: Self.position(handle)))
            .gesture(drag(handle))
            .offset(x: middle.x - width / 2, y: middle.y - height / 2)
            .accessibilityHidden(true)
    }

    private func drag(_ handle: CropHandle) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("crop")).onChanged { drag in
            guard let reach = edit.cropReach else { return }
            // A drag that SwiftUI has ended by itself leaves its hold behind.
            if hold?.start != drag.startLocation { hold = Hold(start: drag.startLocation, grip: edit.grip()) }
            guard let grip = hold?.grip else { return }
            let way = CGSize(width: drag.translation.width / size.width * reach.w, height: drag.translation.height / size.height * reach.h)
            edit.draw(handle, grip, by: way)
        }.onEnded { _ in
            if hold?.grip != nil { edit.letGo() }
            hold = nil
        }
    }

    private static func position(_ handle: CropHandle) -> FrameResizePosition {
        switch handle {
        case .topLeft: .topLeading
        case .top: .top
        case .topRight: .topTrailing
        case .right: .trailing
        case .bottomRight, .inside: .bottomTrailing
        case .bottom: .bottom
        case .bottomLeft: .bottomLeading
        case .left: .leading
        }
    }
}

/// Tells the model how many pixels there are to fill.
private struct Sized: ViewModifier {
    let edit: EditModel
    @Environment(\.displayScale) private var scale
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            // The window may also move to a screen with other pixels.
            .onChange(of: CGSize(width: size.width * scale, height: size.height * scale)) { _, pixels in
                let side = Int(max(pixels.width, pixels.height).rounded(.up))
                guard side > 0 else { return }
                if side != edit.side { edit.side = side }
                edit.frame = CGSize(width: pixels.width.rounded(), height: pixels.height.rounded())
            }
    }
}

/// Says why the photo is not here, and what helps.
private struct Unopened: View {
    let models: Models
    let trouble: EditModel.Trouble

    private var edit: EditModel { models.edit }

    var body: some View {
        VStack(spacing: 0) {
            Icon(edit.state == .away || edit.state == .nowhere ? .drive : .photo, 30).foregroundStyle(Palette.faint)
            Text(trouble.title).font(.ui(16, .semibold)).foregroundStyle(Palette.ivory).padding(.top, 14)
            Text(trouble.text).font(.ui(13)).foregroundStyle(Palette.quiet).padding(.top, 7)
                .frame(maxWidth: 420)
            HStack(spacing: 8) {
                if trouble.canTryAgain {
                    Button { Task { await edit.again() } } label: { Signed("Try again", .rotate) }
                        .buttonStyle(.foliumPrimary)
                        .part("edit-again")
                }
                if edit.canGoBack {
                    Button { Task { await edit.goBack() } } label: { Signed("Leave out the last step", .back) }
                        .buttonStyle(.folium)
                        .part("edit-go-back")
                }
                if let other = edit.otherFile, let photo = edit.photo {
                    Button { Task { await edit.open(photo, file: other.asset) } } label: { Signed("Edit \(other.name)", .adjust) }
                        .buttonStyle(.folium)
                        .part("edit-other")
                }
            }
            .padding(.top, 18)
        }
        .multilineTextAlignment(.center)
        .part("edit-trouble")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Only the picture with its changes. Nothing else is lit.
struct EditAlone: View {
    let models: Models

    private var edit: EditModel { models.edit }

    var body: some View {
        GeometryReader { space in
            Group {
                if let after = edit.after {
                    let size = EditStage.fit(after.picture, in: space.size)
                    Print(shown: after, name: "With the changes").equatable()
                        .frame(width: size.width, height: size.height)
                } else if let trouble = edit.trouble {
                    Unopened(models: models, trouble: trouble)
                } else {
                    // The arrow keys go on in the dark, too.
                    LargePicture(library: models.library, capture: models.library.selection)
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .modifier(Sized(edit: edit))
        .background(Color(0x080808))
        .overlay(alignment: .topTrailing) {
            IconButton(name: "Lights on · L", sign: .close, size: 17) { edit.isDark = false }.padding(14)
        }
        .part("edit-lights-out")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Edit, lights out")
    }
}

// MARK: Presets and versions

private struct EditSide: View {
    let models: Models
    @Binding var asking: Asking?

    private var edit: EditModel { models.edit }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    SectionTitle("Presets")
                    Spacer(minLength: 0)
                    savePreset
                }
                .frame(height: 30)
                .padding(.leading, 8)
                .padding(.bottom, 12)
                ForEach(Array(Preset.all.enumerated()), id: \.element.id) { index, preset in
                    PresetRow(edit: edit, name: preset.name, preset: preset, part: "look-\(index)") { EmptyView() }.padding(.bottom, 3)
                }
                own
                Palette.line.frame(height: 1).padding(.top, 16)
                SectionTitle("Versions").frame(height: 30).padding(.leading, 8).padding(.top, 18).padding(.bottom, 12)
                versions
                Button { edit.save() } label: { Signed("Save version", .plus) }
                    .buttonStyle(FoliumButtonStyle(isWide: true))
                    .disabled(!edit.isReady && edit.state != .opening)
                    .part("save-version")
                    .padding(.top, 12)
                Text("Originals stay unchanged. Changes are kept as you make them, and a version keeps one state under a name.")
                    .font(.ui(12)).foregroundStyle(Palette.quiet).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 21)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 20)
        }
    }

    /// Beside the title, so that the presets and the versions stay where the mockup has them.
    private var savePreset: some View {
        Button { asking = .newPreset } label: {
            Icon(.plus, 15).foregroundStyle(Palette.soft).frame(width: 30, height: 30).contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .disabled(!edit.canSavePreset)
        .opacity(edit.canSavePreset ? 1 : 0.45)
        .help(edit.canSavePreset ? "Save preset… Keeps this light and color for other photos" : "Save preset… Change light or color first")
        .accessibilityLabel("Save preset…")
        .part("preset-save")
    }

    /// Presets of one's own. Many of them scroll in a place of their own, so that the versions stay near.
    @ViewBuilder private var own: some View {
        let all = edit.presetsInSight
        let rows = VStack(spacing: 3) { ForEach(Array(all.enumerated()), id: \.element.id) { index, one in row(one, "own-look-\(index)") } }
        if all.count > 5 {
            ScrollViewReader { place in
                ScrollView { rows }.frame(height: 52 * 5.5).part("own-presets")
                    .onChange(of: edit.newestPreset) { _, new in if let new { place.scrollTo(new.id) } }
                    // The sixth one brings this area into being.
                    .onAppear { if let new = edit.newestPreset { place.scrollTo(new.id) } }
            }
        } else if !all.isEmpty {
            rows
        }
        let away = edit.presetsPutAway
        if !away.isEmpty {
            Menu {
                ForEach(away) { one in Button(one.name) { edit.bringBack(one) } }
            } label: {
                Text(away.count == 1 ? "1 preset put away" : "\(away.count) presets put away").font(.ui(12)).foregroundStyle(Palette.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 28)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Brings a preset back")
            .accessibilityLabel("Bring back a preset that was put away")
            .part("presets-away")
            .padding(.leading, 8)
            .padding(.top, 4)
        }
    }

    private func row(_ one: OwnPreset, _ part: String) -> some View {
        let preset = one.preset
        return PresetRow(edit: edit, name: one.name, preset: preset, note: preset == nil ? "Made by a newer version of Folium" : one.leaves, part: part) {
            Button("Update to current settings") { edit.change(one) }.disabled(!edit.canChange(one))
            Button("Go back to previous settings") { edit.restoreEarlier(one) }.disabled(!one.hasEarlier || preset == nil)
            Button("Rename…") { asking = .presetName(one) }
            Button("Put away") { edit.putAway(one) }
        }
    }

    @ViewBuilder private var versions: some View {
        let isWorking = edit.isReady
        let marksChosen = !edit.versions.isEmpty
        VersionRow(title: "Original", isOn: edit.values.isPlain, isChosen: marksChosen && edit.chosen == nil, part: "original") {
            edit.reset()
        } menu: {
            choice(nil)
        }
        .disabled(!isWorking && edit.state != .opening)
        ForEach(Array(edit.versions.enumerated()), id: \.element.id) { index, version in
            VersionRow(title: version.name ?? "Version", isOn: edit.version == version.id, isChosen: edit.chosen == version.id,
                       part: "\(index)") {
                edit.open(version)
            } menu: {
                choice(version)
                Button("Export…") { asking = .export(version) }
                Button("Rename…") { asking = .versionName(version) }
                Button("Put away") { edit.putAway(version) }
                    .disabled(edit.chosen == version.id || models.export.waits(version.id))
            }
        }
        .disabled(!isWorking && edit.state != .opening)
    }

    private func choice(_ version: PhotoEdit?) -> some View {
        Button("Show in the Catalog") {
            if let photo = edit.photo { edit.choose(version, for: photo) }
        }
        .disabled(edit.chosen == version?.id)
    }
}

/// A preset with a small picture of what it makes of the photo.
private struct PresetRow<Entries: View>: View {
    let edit: EditModel
    let name: String
    /// Nothing can be done with one of a newer Folium.
    let preset: Preset?
    var note: String?
    let part: String
    @ViewBuilder let menu: Entries
    @State private var isHovered = false

    private var hasMenu: Bool { Entries.self != EmptyView.self }

    var body: some View {
        let isOn = preset.map(edit.isOn) == true
        Button { if let preset { edit.apply(preset) } } label: {
            HStack(spacing: 9) {
                Group {
                    if let preset, let image = edit.looks[preset.id]?.picture.image {
                        Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }.clipped()
                    } else {
                        Palette.behind
                    }
                }
                .frame(width: 51, height: 37)
                .clipShape(.rect(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.ui(13)).foregroundStyle(isOn ? Color(0xCCE1D2) : Palette.ivory).lineLimit(hasMenu && note == nil ? 2 : 1)
                    if let note { Text(note).font(.ui(10)).foregroundStyle(Palette.quiet).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, isHovered && hasMenu ? 32 : 8)
            .frame(height: 49)
            .background(isOn ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .disabled(preset == nil || !edit.isReady)
        .opacity(preset != nil && (edit.isReady || edit.state == .opening) ? 1 : 0.45)
        .part(part)
        .help(hasMenu ? name : "")
        .contextMenu { menu }
        .overlay(alignment: .trailing) {
            if isHovered && hasMenu {
                Menu { menu } label: {
                    Icon(.more, 15).foregroundStyle(Palette.quiet).frame(width: 30, height: 30).contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .padding(.trailing, 2)
                .accessibilityLabel("What to do with \(name)")
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The original or a version, in Edit and in the inspector.
struct VersionRow<Entries: View>: View {
    let title: String
    let isOn: Bool
    /// Whether the Catalog shows it. The inspector says so with the colour of the row alone.
    var isChosen = false
    var sign: Glyph?
    let part: String
    /// What its parts are called: versions or masks.
    var kind = "version"
    let action: () -> Void
    @ViewBuilder let menu: Entries
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Icon(sign ?? (part == "original" ? .camera : .files))
                Text(title).font(.ui(12, .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if isChosen {
                    Icon(.uniform, 12).help("The Catalog shows this one").part("version-shown-\(part)")
                }
            }
            .foregroundStyle(isOn ? Color(0xC0DDC6) : Palette.quiet)
            .padding(.leading, 10)
            .padding(.trailing, isHovered && Entries.self != EmptyView.self ? 34 : 10)
            .frame(height: 34)
            .background(isOn ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .part("\(kind)-\(part)")
        .contextMenu { menu }
        .overlay(alignment: .trailing) {
            if isHovered && Entries.self != EmptyView.self {
                Menu { menu } label: {
                    Icon(.more, 15).foregroundStyle(Palette.quiet).frame(width: 30, height: 30).contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .padding(.trailing, 2)
                .part("\(kind)-\(part)-more")
                .accessibilityLabel("What to do with \(title)")
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityLabel(isChosen ? "\(title), shown in the Catalog" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension VersionRow where Entries == EmptyView {
    init(title: String, isOn: Bool, part: String, action: @escaping () -> Void) {
        self.init(title: title, isOn: isOn, part: part, action: action) { EmptyView() }
    }
}

// MARK: What can be set

private struct EditSettings: View {
    let models: Models
    @Binding var asking: Asking?
    @AppStorage("edit folds light") private var foldsLight = false
    @AppStorage("edit folds color") private var foldsColour = false
    @AppStorage("edit folds crop") private var foldsCrop = false
    @AppStorage("edit folds curve") private var foldsCurve = true
    @AppStorage("edit folds ranges") private var foldsRanges = true
    @AppStorage("edit folds grading") private var foldsGrading = true
    @AppStorage("edit folds detail") private var foldsDetail = true
    @AppStorage("edit folds masks") private var foldsMasks = true

    private var edit: EditModel { models.edit }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Adjustments").font(.ui(17, .semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { edit.reset() } label: {
                            Text("Reset").font(.ui(13, .medium)).foregroundStyle(Palette.quiet)
                                .padding(.horizontal, 10).frame(height: 33).contentShape(.rect)
                        }
                        .buttonStyle(Undimmed())
                        .help("Takes back everything that is set. Undo brings it back.")
                        .part("edit-reset")
                    }
                    .frame(height: 33)
                    Bars(histogram: edit.after?.histogram).frame(height: 83).part("histogram").padding(.top, 13)
                    HStack {
                        Text("RGB")
                        Spacer()
                        Text(models.openFile?.settings ?? "").lineLimit(1)
                    }
                    .font(.ui(11.5))
                    .foregroundStyle(Color(0xAEB8AD))
                    .frame(height: 16.1)
                    .padding(.top, 7)
                    .padding(.bottom, 16)
                    VStack(alignment: .leading, spacing: 0) {
                        group("Light", "group-light", $foldsLight) { sliders(Setting.light) }
                        group("Color", "group-color", $foldsColour) { sliders(Setting.colour) }
                        group("Crop", "group-crop", $foldsCrop) { crop.padding(.top, 12) }
                        group("Curve", "group-curve", $foldsCurve) { CurvePanel(edit: edit) }
                        group("Color ranges", "group-ranges", $foldsRanges) { RangesPanel(edit: edit) }
                        group("Color grading", "group-grading", $foldsGrading) { GradingPanel(edit: edit) }
                        group("Detail", "group-detail", $foldsDetail) { DetailPanel(edit: edit) }
                        group("Masks", "group-masks", $foldsMasks) { MaskPanel(edit: edit, asking: $asking) }.id("masks")
                        Palette.line.frame(height: 1).padding(.bottom, 13)
                        Button { edit.save() } label: { Signed("Save version", .files) }
                            .buttonStyle(FoliumButtonStyle(isWide: true))
                            .part("save-version-below")
                        Button { models.export { asking = $0 } } label: { Signed("Export…", .share) }
                            .buttonStyle(FoliumButtonStyle(isWide: true))
                            .disabled(edit.values.isPlain)
                            .help("Makes a new file of this version. What is not saved yet is saved as a version first. ⇧⌘E")
                            .part("edit-export")
                            .padding(.top, 9)
                    }
                    .disabled(!isUsable)
                    .opacity(isUsable ? 1 : 0.45)
                }
                .padding(.horizontal, 19)
                .padding(.top, 18)
                .padding(.bottom, 25)
            }
            // What only the crop needs may lie below the edge of the window.
            .onChange(of: edit.isCropping) { _, isCropping in
                if isCropping { DispatchQueue.main.async { reader.scrollTo("free shape") } }
            }
            // An open mask needs more room than any other group.
            .onChange(of: edit.mask?.id) { _, id in
                if id != nil, !foldsMasks { DispatchQueue.main.async { reader.scrollTo("masks", anchor: .top) } }
            }
        }
    }

    /// While the next photo opens, nothing blinks.
    /// A slider that the hand holds stays in it, also if the program behind the page has just stopped.
    private var isUsable: Bool { edit.isReady || edit.state == .opening || edit.state == .stopped && edit.isMoving }

    private func group(_ title: String, _ part: String, _ isFolded: Binding<Bool>, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Palette.line.frame(height: 1)
            Button { isFolded.wrappedValue.toggle() } label: {
                HStack {
                    Text(title).font(.ui(13, .semibold))
                    Spacer()
                    Icon(.open, 14).foregroundStyle(Palette.quiet).rotationEffect(.degrees(isFolded.wrappedValue ? 0 : 180))
                }
                .frame(height: 18.2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part(part)
            .accessibilityValue(isFolded.wrappedValue ? "folded" : "open")
            .padding(.top, 13)
            if !isFolded.wrappedValue { content() }
        }
        .padding(.bottom, 13)
    }

    private func sliders(_ settings: [Setting]) -> some View {
        VStack(spacing: 12) { ForEach(settings) { SliderRow(edit: edit, slider: $0) } }.padding(.top, 12).padding(.bottom, 6)
    }

    private var crop: some View {
        let all = Adjustments.Ratio.allCases
        return VStack(spacing: 12) {
            // A free shape is none of them.
            Segments(names: all.map(\.title), chosen: all.firstIndex(of: edit.values.ratio) ?? -1,
                     parts: all.indices.map { "crop-\($0)" }, isWide: true) { edit.choose(all[$0]) }
            SliderRow(edit: edit, slider: .angle)
            HStack(spacing: 6) {
                turn("Turn to the left", "turn-left", clockwise: false)
                turn("Turn to the right", "turn-right", clockwise: true)
                Button { if edit.isCropping { edit.endCropping() } else { edit.startCropping() } } label: {
                    Text(edit.isCropping ? "Done" : "Adjust crop")
                        .font(.ui(12, .semibold))
                        .foregroundStyle(edit.isCropping ? Palette.ink : Palette.ivory)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(edit.isCropping ? Palette.sage : Color(0x2B302D), in: .rect(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(edit.isCropping ? Color(0xA1C3AB) : .white.opacity(0.098)) }
                        .contentShape(.rect)
                }
                .buttonStyle(Undimmed())
                .help(edit.isCropping ? "Shows what is left · Return. Esc takes back what was done" : "Shows the whole photo with the frame of the crop over it")
                .part("crop-adjust")
            }
            if edit.isCropping { freeShape.padding(.bottom, 8).id("free shape") }
        }
    }

    private func turn(_ name: String, _ part: String, clockwise: Bool) -> some View {
        Button { edit.turn(clockwise: clockwise) } label: {
            // The sign itself turns to the left.
            Icon(.rotate, 15).scaleEffect(x: clockwise ? -1 : 1)
                .foregroundStyle(Palette.ivory)
                .frame(width: 34, height: 30)
                .background(Color(0x2B302D), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.098)) }
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(name)
        .accessibilityLabel(name)
        .part(part)
    }

    private var freeShape: some View {
        let isFree = edit.values.ratio == .free
        return SwitchRow(title: "Free shape", isOn: isFree, help: "Each side moves alone", part: "crop-free") { edit.setFree(!isFree) }
    }
}

/// How often each brightness occurs.
private struct Bars: View {
    let histogram: Histogram?
    private static let shades = [Color(0xCA6556).opacity(0.627), Color(0x59B888).opacity(0.612), Color(0x5A8CD1).opacity(0.729)]

    var body: some View {
        Canvas { context, size in
            for quarter in 1...4 {
                let line = CGRect(x: size.width * CGFloat(quarter) / 4 - 1, y: 0, width: 1, height: size.height)
                context.fill(Path(line), with: .color(.white.opacity(0.06)))
            }
            guard let histogram else { return }
            context.blendMode = .screen
            for (heights, shade) in zip(histogram.colours, Self.shades) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (index, height) in heights.enumerated() {
                    path.addLine(to: CGPoint(x: size.width * CGFloat(index) / 255, y: size.height * (159 - 143 * height) / 160))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(shade))
            }
        }
        .background(Color(0x151917))
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityElement()
        .accessibilityLabel("Histogram")
        .accessibilityAddTraits(.isImage)
    }
}

/// One value of the photo or of a mask.
struct SliderRow: View {
    let edit: EditModel
    let slider: Setting
    /// What lies under the knob, if the slider does not say it by itself.
    var colours: [Color]?

    private var value: Int { edit.values[slider] }

    var body: some View {
        // A drag does nothing to a photo that was opened meanwhile.
        ValueRow(title: slider.title, text: slider.text(value), part: slider.part, limits: slider.limits, value: value, colours: colours ?? own,
                 begin: { edit.generation }, move: { edit.move(slider, to: $0, on: $1) }, end: { page, isTwice in
                     if isTwice { edit.move(slider, to: slider.nothing, on: page) }
                     edit.letGo(on: page)
                 }, step: { up in edit.change { $0[slider] += up ? 5 : -5 } })
    }

    private var own: [Color] {
        switch slider.part.replacingOccurrences(of: "mask-", with: "") {
        case "temperature": [Color(0x709ABF), Color(0xE1AC65)]
        case "tint": [Color(0x84AD76), Color(0xBA7BA6)]
        case "saturation": [Color(0x515B56), Color(0xA06D6A), Color(0xD49D54), Color(0x81AA83), Color(0x7383B4)]
        default: ValueRow.plain
        }
    }
}

/// A slider with its name and its value. A drag sets it, and a double click takes it back.
struct ValueRow: View {
    let title, text, part: String
    let limits: ClosedRange<Int>
    let value: Int
    var colours = ValueRow.plain
    /// Says on which page a drag begins. The others get that number back.
    var begin: () -> Int = { 0 }
    let move: (Int, Int?) -> Void
    /// The hand lets go, for the second time if it was a double click.
    let end: (Int?, Bool) -> Void
    /// For VoiceOver: a step up or down.
    let step: (Bool) -> Void
    /// The drag at work: where it began, how far beside the knob, so that it does not jump under the
    /// pointer, and on which page.
    private struct Hold { let start: CGPoint, grip: CGFloat, page: Int }
    @State private var hold: Hold?

    static let plain = [Color(0x3F4842), Color(0xA3AFA6)]
    private static let knob: CGFloat = 11

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.ui(12)).foregroundStyle(Color(0xDFE4DE))
                Spacer()
                Text(text).font(.ui(11.5)).foregroundStyle(Color(0xF3EFE4)).monospacedDigit()
                    .padding(.horizontal, 7)
                    .frame(minWidth: 36)
                    .frame(height: 22.1)
                    .background(Color(0x2D342F), in: .rect(cornerRadius: 4))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.line) }
                    .part("value-\(part)")
            }
            .frame(height: 22.1)
            GeometryReader { space in
                let way = space.size.width - Self.knob
                let place = way * CGFloat(value - limits.lowerBound) / CGFloat(limits.count - 1)
                Capsule().fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 3)
                    .part("slider-\(part)")
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        Circle().fill(Palette.ivory).frame(width: Self.knob, height: Self.knob)
                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                            .offset(x: place)
                    }
                    .contentShape(.rect.inset(by: -4))
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        // A drag that SwiftUI has ended by itself leaves its hold behind.
                        if hold?.start != drag.startLocation {
                            let beside = drag.startLocation.x - Self.knob / 2 - place
                            hold = Hold(start: drag.startLocation, grip: abs(beside) <= Self.knob ? beside : 0, page: begin())
                        }
                        guard let hold else { return }
                        let share = (drag.location.x - Self.knob / 2 - hold.grip) / way
                        move(Int((share * CGFloat(limits.count - 1)).rounded()) + limits.lowerBound, hold.page)
                    }.onEnded { _ in
                        end(hold?.page, NSApp.currentEvent?.clickCount == 2)
                        hold = nil
                    })
            }
            // There is more room for the pointer than the line needs.
            .frame(height: 12)
            .padding(.top, 4.5)
            .padding(.bottom, -4.5)
        }
        .help("Double-click the slider to take it back")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { step($0 == .increment) }
    }
}

extension Models {
    /// What the catalog knows of the file that is open in Edit.
    @MainActor var openFile: LibraryFile? {
        guard edit.photo == library.selection else { return nil }
        let files = library.details?.files ?? []
        return files.first { ($0.name as NSString).lastPathComponent == edit.file?.name } ?? files.first
    }

    /// Back to where the photo was opened from.
    @MainActor func leaveEdit() { navigator.leaveEdit() }

    /// Opens the next photo that can be edited. At an end it stays where it is.
    @MainActor func stepInEdit(_ offset: Int) {
        // Another photo may have taken the place of the one that is open.
        guard var index = library.selectedIndex ?? library.leftAt.map({ offset > 0 ? $0 - 1 : $0 }) else { return }
        repeat { index += offset } while library.item(at: index)?.isVideo == true
        if library.item(at: index) != nil { library.select(index) }
    }
}
