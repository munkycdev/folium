import FoliumKit
import SwiftUI

/// The photos of a card, to choose from. It reads only what it shows, and only while it is open.
struct ItemPicker: View {
    let model: ImportModel
    let picker: PickerModel
    let height: CGFloat

    static let columns = 5
    private static let space: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: "\(picker.label) · \(picker.contents)", title: "Choose items to import") { model.cancelPicker() }
            HStack(spacing: 14) {
                Words("Only what you select is copied.")
                Spacer(minLength: 0)
                if picker.isReading {
                    Text("Reading dates · \(picker.tiles.count) of \(picker.count)")
                        .font(.ui(12)).foregroundStyle(Palette.quiet).monospacedDigit()
                        .part("picker-reading")
                }
            }
            .padding(.top, 11)
            photos.padding(.top, 15)
            HStack(spacing: 9) {
                let companions = picker.missingCompanions.count
                if companions > 0 {
                    QuietButton("Add \(counted(companions, "matching file"))", .plus) { picker.addCompanions() }
                        .part("picker-companions")
                }
                Spacer(minLength: 0)
                Button("Cancel") { model.cancelPicker() }.buttonStyle(.folium).part("picker-cancel")
                Button(picker.importTitle) { model.importSelected() }
                    .buttonStyle(.foliumPrimary)
                    .disabled(picker.selection.isEmpty)
                    .part("picker-import")
            }
            .padding(.top, 20)
        }
        .padding(25)
        // It stays as large as it is while the dates come in.
        .frame(height: height)
        .part("picker")
    }

    private var photos: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(picker.days.enumerated()), id: \.element.id) { index, day in
                        heading(day, index)
                        // One row at a time, so that a day with a thousand photos costs no more than what is seen of it.
                        // A row that grows while the dates come in is another row. Known by its start alone it
                        // kept the photos that it began with.
                        ForEach(day.rows(Self.columns), id: \.self) { row in
                            HStack(spacing: Self.space) {
                                // By photo and not by place: another photo can come to a place meanwhile.
                                ForEach(Array(zip(row, picker.tiles[row])), id: \.1.id) { place, tile in
                                    PickerTile(picker: picker, tile: tile, place: place)
                                }
                                ForEach(0..<Self.columns - row.count, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 0) }
                            }
                            .padding(.bottom, Self.space)
                        }
                    }
                    if !picker.others.isEmpty { others }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
            .onChange(of: picker.lead) { _, lead in
                guard let lead else { return }
                if let row = picker.row(of: lead, columns: Self.columns) { scroll.scrollTo(row) } else { scroll.scrollTo(lead) }
            }
        }
        .frame(maxHeight: .infinity)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .clipShape(.rect(cornerRadius: 7))
        .part("picker-photos")
    }

    private func heading(_ day: PickerModel.Day, _ index: Int) -> some View {
        HStack(spacing: 9) {
            Text(picker.title(of: day)).font(.ui(13, .medium)).accessibilityAddTraits(.isHeader)
            Text("\(day.places.count)").font(.ui(12)).foregroundStyle(Palette.quiet)
            Spacer(minLength: 0)
            Button(picker.isChosen(day) ? "Select none" : "Select all") { picker.toggle(day) }
                .buttonStyle(.plain)
                .font(.ui(12))
                .foregroundStyle(picker.isReading ? Palette.faint : Palette.soft)
                // More photos of this day may still come.
                .disabled(picker.isReading)
                .part("pick-day-\(index)")
                .accessibilityLabel("\(picker.isChosen(day) ? "Select none" : "Select all") of \(picker.title(of: day))")
        }
        .frame(height: 38)
    }

    @ViewBuilder private var others: some View {
        Text("Other files").font(.ui(13, .medium)).accessibilityAddTraits(.isHeader).frame(height: 38)
        ForEach(picker.tiles.count..<picker.tiles.count + picker.others.count, id: \.self) { place in
            let file = picker.others[place - picker.tiles.count]
            let isChosen = picker.isChosen(place)
            Button { picker.click(place) } label: {
                HStack(spacing: 10) {
                    PickerCheck(isChosen: isChosen)
                    Text((file.name as NSString).lastPathComponent).font(.ui(13))
                    Spacer()
                    Text(Int64(file.size).formatted(.byteCount(style: .file))).font(.ui(12)).foregroundStyle(Palette.quiet)
                }
                .padding(.horizontal, 7)
                .frame(height: 30)
                .background(isChosen ? Color(0x3B3229) : .clear, in: .rect(cornerRadius: 5))
                .modifier(PickerLead(isHere: picker.lead == place))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .part("pick-\(place)")
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
    }
}

/// One photo or video with its name and its files.
private struct PickerTile: View {
    let picker: PickerModel
    let tile: PickerModel.Tile
    let place: Int

    var body: some View {
        let isChosen = picker.isChosen(place)
        Button { picker.click(place) } label: {
            VStack(spacing: 0) {
                Picture(data: picker.pictures[tile.id], isVideo: tile.isVideo)
                    .aspectRatio(1 / 0.67, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) { PickerCheck(isChosen: isChosen).padding(6) }
                HStack(spacing: 4) {
                    Text(tile.title).font(.ui(11)).foregroundStyle(isChosen ? Color(0xFFE5CE) : Palette.calm)
                    Spacer(minLength: 0)
                    Text(tile.formats).font(.ui(9, .medium)).foregroundStyle(Palette.quiet)
                }
                .lineLimit(1)
                .padding(.horizontal, 6)
                .frame(height: 24)
            }
            .background(isChosen ? Color(0x3E322A) : Palette.card)
            .clipShape(.rect(cornerRadius: 5))
            .overlay {
                if isChosen { RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.copper, lineWidth: 2) }
            }
            .modifier(PickerLead(isHere: picker.lead == place))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .part("pick-\(place)")
        .accessibilityLabel("\(tile.title), \(tile.formats)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .onAppear { picker.appear(tile.id) }
        .onDisappear { picker.disappear(tile.id) }
    }
}

/// Whether something is chosen, apart from its colour.
private struct PickerCheck: View {
    let isChosen: Bool

    var body: some View {
        Icon(.check, 13)
            .opacity(isChosen ? 1 : 0)
            .foregroundStyle(Color(0x1A1E18))
            .frame(width: 18, height: 18)
            .background(isChosen ? Palette.copper : Color(0x121815).opacity(0.72), in: .rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(isChosen ? Palette.copper : .white.opacity(0.6)) }
            .accessibilityHidden(true)
    }
}

/// Where the keyboard is.
private struct PickerLead: ViewModifier {
    let isHere: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isHere { RoundedRectangle(cornerRadius: 7).stroke(Palette.ivory, lineWidth: 1.5).padding(-2).part("pick-lead") }
        }
    }
}

extension PickerModel {
    /// Shift goes on from the last click.
    fileprivate func click(_ place: Int) {
        if NSEvent.modifierFlags.contains(.shift) || NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            extend(to: place)
        } else {
            toggle(place)
        }
    }

    /// Whether the key means something here.
    func handle(_ key: String, _ flags: NSEvent.ModifierFlags) -> Bool {
        if key == "a" && flags == .command {
            toggleAll()
            return true
        }
        guard flags.isEmpty else { return false }
        switch key {
        case "\u{F702}": move(.left, columns: ItemPicker.columns)
        case "\u{F703}": move(.right, columns: ItemPicker.columns)
        case "\u{F700}": move(.up, columns: ItemPicker.columns)
        case "\u{F701}": move(.down, columns: ItemPicker.columns)
        case "\u{F729}": move(.first, columns: ItemPicker.columns)
        case "\u{F72B}": move(.last, columns: ItemPicker.columns)
        case " ": toggleLead()
        default: return false
        }
        return true
    }
}
