import FoliumKit
import FoliumMapTiler
import SwiftUI

/// The page Places of Explore: the map, the days below it, and the ways to photos that are not on it.
struct PlacesPage: View {
    let models: Models
    @Binding var asking: Asking?
    /// How high the window is.
    let height: CGFloat

    private var library: LibraryModel { models.library }
    private var places: PlacesModel { models.places }
    private var filters: GridFilters { library.view.filters }
    private var online: OnlineMap { models.map }
    private var isLarge: Bool { models.navigator.isMapLarge }

    /// What went wrong with the map of MapTiler. While that map works, only what is wrong with the key.
    private var problem: String? {
        if online.isOn, case .service = online.problem { return nil }
        return online.problem?.explanation
    }

    private struct Question: Equatable {
        let view: LibraryView
        /// Nil until the search has its near words.
        let near: [NearWords]?
        let revision: UInt64?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // It stays the same map in both sizes, because another one would begin anew.
            WorldMap(places: places, online: online, navigator: models.navigator, library: library, chosen: filters.place) { choose(.at($0.place)) } settings: { asking = .map }
                .overlay(alignment: .bottom) { if isLarge { largeFoot } }
                .frame(height: isLarge ? height : min(max(height * 0.34, 224), 430))
            if !isLarge { below }
        }
        .padding(.bottom, isLarge ? 0 : -7)
        .task(id: Question(view: library.view, near: library.view.near, revision: library.revision)) {
            if library.view.near != nil { await places.load(library.view) }
        }
    }

    /// What stands below the map of the page, as far as it matters while the map has the window.
    private var largeFoot: some View {
        VStack(spacing: 8) {
            if let problem {
                Text(problem).font(.ui(12)).foregroundStyle(Palette.copper).lineLimit(2)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color(0x151E1A).opacity(0.95), in: .rect(cornerRadius: 6))
                    .part("map-problem")
            }
            if filters.finding(on: .places) != nil {
                Button { models.navigator.toggleLargeMap() } label: {
                    MapPill(sign: .adaptive, title: "Show \(counted(library.total, "photo"))")
                }
                .buttonStyle(Undimmed())
                .help("Back to the page with these photos")
                .part("map-photos")
            }
            credit
                .padding(.horizontal, 7)
                .background(Color(0x151E1A).opacity(0.95), in: .rect(cornerRadius: 4))
        }
        .padding(.bottom, 7)
    }

    private var below: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem {
                Text(problem)
                    .font(.ui(12)).foregroundStyle(Palette.copper).lineLimit(1)
                    .frame(height: 16.8)
                    .help(problem)
                    .part("map-problem")
                    .padding(.top, 7)
            }
            days.padding(.top, 10)
            foot.padding(.top, 6)
            if places.nearInTime > 0, filters.place != nil { note.padding(.top, 12) }
        }
    }

    /// The same choice again takes it back.
    private func choose(_ finding: Finding) {
        Task {
            await library.narrow {
                $0.filters.choose($0.filters.finding(on: .places)?.rule == finding.rule ? nil : finding, on: .places)
            }
        }
    }

    // MARK: Days

    private var days: some View {
        let most = max(5.6, Double(places.days.flatMap(\.bars).map(\.all).max() ?? 0))
        return HStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                if index < places.days.count {
                    let day = places.days[index]
                    DayColumn(day: day, most: most, isChosen: filters.period == day.id) {
                        Task { await library.narrow { $0.filters.period = $0.filters.period == day.id ? nil : day.id } }
                    }
                    .part("map-day-\(index)")
                } else {
                    Color.clear
                }
            }
        }
        .frame(height: 63.4)
        .part("map-days")
    }

    // MARK: What is not on the map

    private var credit: some View {
        Text(online.isDrawn ? "MapTiler · Folium · Names from GeoNames" : "Offline map · Names from GeoNames")
            .font(.ui(12)).foregroundStyle(Palette.quiet)
            .frame(height: 16.8)
            .help("Names of places from GeoNames (geonames.org), CC BY 4.0. Coasts, lakes and borders from Natural Earth. "
                  + (online.isDrawn ? "MapTiler learns the area that the map shows, and no photo, name or tag." : "Nothing is sent or asked for."))
            .part("map-credit")
    }

    private var foot: some View {
        HStack(spacing: 6) {
            credit
            if places.unknown > 0 {
                Text("· Not known for \(counted(places.unknown, "photo"))")
                    .font(.ui(12)).foregroundStyle(Palette.copper)
                    .help(models.home.positionUnknown)
                    .part("map-unread")
            }
            Spacer(minLength: 10)
            ForEach(Array(places.outside(chosen: filters.place).enumerated()), id: \.element.id) { index, pin in
                let isChosen = pin.id == filters.place
                Button { if isChosen { places.reveal(pin.id) } else { choose(.at(pin.place)) } } label: { word(pin.place.title, isOn: isChosen) }
                    .help("\(pin.place.fullTitle), \(counted(pin.photos, "photo"))")
                    .part("map-outside-\(index)")
            }
            Button { choose(.withoutPosition) } label: {
                Signed("No GPS · \(places.without.formatted())", .place)
                    .modifier(Word(isOn: filters.finding(on: .places) == .withoutPosition))
            }
            .help("Photos that do not say where they were taken")
            .accessibilityAddTraits(filters.finding(on: .places) == .withoutPosition ? .isSelected : [])
            .part("no-gps")
        }
        .buttonStyle(.plain)
        .frame(height: 33)
        .padding(.bottom, 7)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .part("map-foot")
    }

    private func word(_ title: String, isOn: Bool) -> some View {
        Text(title).lineLimit(1).frame(maxWidth: 190).fixedSize(horizontal: true, vertical: false).modifier(Word(isOn: isOn))
    }

    private struct Word: ViewModifier {
        let isOn: Bool

        func body(content: Content) -> some View {
            content
                .font(.ui(13, .medium))
                .foregroundStyle(isOn ? Palette.lit : Palette.quiet)
                .padding(.horizontal, 10)
                .frame(height: 33)
                .background(isOn ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
    }

    private var note: some View {
        HStack {
            Text("\(places.nearInTime.formatted()) without GPS within an hour of a mapped shot.")
                .foregroundStyle(Color(0xE8C7A5))
            Spacer()
            Button { Task { await library.narrow { $0.filters.includesNearInTime.toggle() } } } label: {
                Text(filters.includesNearInTime ? "Mapped only" : "Include by time")
                    .underline()
                    .foregroundStyle(Color(0xF2C69A))
                    .frame(height: 16.8)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("The clocks of two cameras can differ, so this is a guess")
            .part("by-time")
        }
        .font(.ui(12))
        .padding(.horizontal, 12)
        .frame(height: 36.8)
        .background(Color(0x302B24), in: .rect(cornerRadius: 7))
        .part("by-time-note")
    }
}

/// A day below the map, with a bar for each two hours. The bright part of it matches.
private struct DayColumn: View {
    let day: MapDay
    /// What the highest bar of all days stands for.
    let most: Double
    let isChosen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(day.bars.indices, id: \.self) { index in
                        let (all, found) = day.bars[index]
                        RoundedRectangle(cornerRadius: 2).fill(Color(0x38433D))
                            .frame(height: high(all))
                            .overlay(alignment: .bottom) {
                                if found > 0 {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(isChosen || isHovered ? Palette.copper : Palette.sage)
                                        .frame(height: high(found))
                                }
                            }
                    }
                }
                .padding(.horizontal, 1)
                .frame(height: 31, alignment: .bottom)
                HStack {
                    Text(day.title).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(day.found.formatted())/\(day.all.formatted())").monospacedDigit()
                }
                .font(.ui(11))
                .foregroundStyle(isChosen ? Palette.copper : Palette.quiet)
                .frame(height: 15.4)
            }
            .padding(6)
            .background(isChosen ? .white.opacity(0.05) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(day.account)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func high(_ photos: Int) -> CGFloat { 3 + 28 * min(1, Double(photos) / most) }
}

// MARK: The map

/// The map with a label for each place. It can be dragged, and it comes closer with a pinch, a double click or the buttons.
/// With relief another program draws the ground, and the pins stand on it all the same (ADR 033).
private struct WorldMap: View {
    let places: PlacesModel
    let online: OnlineMap
    let navigator: Navigator
    let library: LibraryModel
    let chosen: Int64?
    let choose: (MapPin) -> Void
    let settings: () -> Void
    @State private var size = CGSize.zero
    /// What the map showed when a drag or a pinch began.
    @State private var start: MapFrame?

    var body: some View {
        let labels = places.labels(chosen: chosen)
        ZStack(alignment: .topLeading) {
            if online.isOn { relief.id(online.run).accessibilityHidden(true).allowsHitTesting(false) }
            if online.isDrawn {
                MapLeads(labels: labels)
                ReliefHand(places: places).accessibilityHidden(true)
            } else {
                // It lies over the other one until that is complete.
                MapGround(frame: places.shown ?? .everything, labels: labels)
                    .contentShape(.rect)
                    .gesture(drag.simultaneously(with: pinch))
                    .onTapGesture(count: 2, coordinateSpace: .local) { place in places.zoom(by: 1, at: place) }
            }
            ForEach(labels) { label in
                PinLabel(label: label, chosen: chosen, library: library, choose: choose,
                         open: label.pins.count > 1 && places.canOpen(label, chosen: chosen) ? { places.open(label) } : nil)
                .position(label.middle)
            }
            if places.hasAnswer && places.pins.isEmpty {
                Text(places.unknown > 0 ? "Folium does not know where these photos were taken." : "No photo says where it was taken.")
                    .font(.ui(13)).foregroundStyle(Palette.ivory)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(0x151E1A).opacity(0.95), in: .rect(cornerRadius: 6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .part("map-empty")
            }
            if online.isDrawn { MapCredits().frame(maxHeight: .infinity, alignment: .bottom) }
            buttons.frame(maxWidth: .infinity, alignment: .trailing).padding(10).padding(.top, online.isDrawn ? 40 : 0)
            larger.padding(10)
            choice.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: online.isDrawn ? .topTrailing : .bottomTrailing).padding(10)
        }
        .clipShape(.rect(cornerRadius: navigator.isMapLarge ? 0 : 11))
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            size = $0
            places.place(in: $0)
        }
        // The offline map can go in the middle of a drag.
        .onChange(of: online.isDrawn) { start = nil }
        .task(id: Area(frame: places.shown, size: size)) {
            guard places.shown != nil, size.width > 0 else { return }
            await online.look()
        }
        .onDisappear { online.hide() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map")
        .part("map")
    }

    private struct Area: Equatable {
        let frame: MapFrame?
        let size: CGSize
    }

    @ViewBuilder private var relief: some View {
        if PaintedRelief.isWanted { PaintedGround(places: places, online: online) } else { ReliefGround(places: places, online: online) }
    }

    /// Leads to the choice between the two maps.
    private var choice: some View {
        Button(action: settings) {
            MapPill(sign: .map, title: online.isOn && !online.isDrawn ? "Loading Folium…" : !online.isOn && online.problem != nil ? "Retry Folium" : "Folium · MapTiler", leadsOn: true)
        }
        .buttonStyle(Undimmed())
        .help("Map settings")
        .part("map-settings")
    }

    /// Gives the whole window to the map, and takes it back.
    private var larger: some View {
        Button { navigator.toggleLargeMap() } label: { MapPill(sign: navigator.isMapLarge ? .reduce : .enlarge, title: navigator.isMapLarge ? "Smaller map" : "Larger map") }
            .buttonStyle(Undimmed())
            .help(navigator.isMapLarge ? "Back to the page · Esc" : "Fill the window with the map")
            .part("map-large")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard let start = start ?? places.frame else { return }
                self.start = start
                places.drag(from: start, by: value.translation)
            }
            .onEnded { _ in start = nil }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let start = start ?? places.frame, value.magnification > 0 else { return }
                self.start = start
                places.zoom(from: start, by: log2(value.magnification), at: value.startLocation)
            }
            .onEnded { _ in start = nil }
    }

    private static let howToTurn = "To turn and tilt the map, drag with the right button or with Control held."

    private var buttons: some View {
        VStack(spacing: 0) {
            button("Come closer", .plus, "map-closer", isOff: !places.canComeCloser) { places.zoom(by: 1) }
            button("Go further away", .minus, "map-farther", isOff: !places.canGoAway) { places.zoom(by: -1) }
            button("Show all places", .world, "map-all", isOff: places.pins.isEmpty) { places.showAll() }
            if let view = places.relief {
                button("Put north up", .north, "map-north", isOff: false, turned: -view.turn, help: Self.howToTurn) { places.order(.north) }
                Button { places.order(.tilt(to: places.otherTilt)) } label: {
                    Text(places.otherTilt > 0 ? "3D" : "2D").font(.ui(12, .medium)).foregroundStyle(Palette.ivory).frame(width: 30, height: 30).contentShape(.rect)
                }
                .buttonStyle(Undimmed())
                .help(places.otherTilt > 0 ? "Look from the side. " + Self.howToTurn : "Look straight down")
                .accessibilityLabel(places.otherTilt > 0 ? "Look from the side" : "Look straight down")
                .part("map-tilt")
            }
        }
        .background(Color(0x171C19).opacity(0.93), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.196)) }
    }

    private func button(_ name: String, _ sign: Glyph, _ part: String, isOff: Bool, turned: Double = 0, help: String = "", _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(sign, 14)
                .rotationEffect(.degrees(turned))
                .foregroundStyle(isOff ? Palette.faint : Palette.ivory)
                .frame(width: 30, height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .disabled(isOff)
        .help(help.isEmpty ? name : name + ". " + help)
        .accessibilityLabel(name)
        .part(part)
    }
}

/// What a button on the map looks like if it has words.
private struct MapPill: View {
    let sign: Glyph
    let title: String
    var leadsOn = false

    var body: some View {
        HStack(spacing: 7) {
            Icon(sign, 14)
            Text(title).font(.ui(12)).fixedSize()
            if leadsOn { Icon(.open, 12) }
        }
        .foregroundStyle(Palette.ivory)
        .padding(.horizontal, 11)
        .frame(height: 32.8)
        .background(Color(0x171C19).opacity(0.93), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.196)) }
        .contentShape(.capsule)
    }
}

/// A photo and the name of the place, over that place.
private struct PinLabel: View {
    let label: MapLabel
    let chosen: Int64?
    let library: LibraryModel
    let choose: (MapPin) -> Void
    /// Takes several places apart, or nil if they cannot stand apart.
    let open: (() -> Void)?
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var isCalm

    private var isChosen: Bool { label.pins[0].id == chosen }
    private var part: String { "pin-\(label.pins[0].number)" }
    /// A place without photos in this view leads nowhere, but the choice of one can be taken back.
    private var isOff: Bool { label.pins.count == 1 && label.photos == 0 && !isChosen }

    var body: some View {
        control
            .buttonStyle(Undimmed())
            .disabled(isOff)
            .compositingGroup()
            .opacity(label.photos == 0 && !isChosen && (isOff || !isHovered) ? 0.57 : 1)
            .onHover { isHovered = $0 }
            .animation(isCalm ? nil : .easeOut(duration: 0.15), value: isHovered)
            .help(label.pins.map(\.place.fullTitle).prefix(12).joined(separator: "\n"))
            .accessibilityLabel(label.account)
            .accessibilityHint(open != nil ? "Comes closer, so that they stand apart" : "")
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .zIndex(isHovered ? 1 : 0)
            .part(part)
    }

    @ViewBuilder private var control: some View {
        if label.pins.count > 1 && open == nil {
            Menu {
                ForEach(label.pins) { pin in
                    Toggle("\(pin.place.title) · \(pin.photos.formatted())", isOn: Binding { pin.id == chosen } set: { _ in choose(pin) })
                        .disabled(pin.photos == 0 && pin.id != chosen)
                }
            } label: { face }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
        } else {
            Button { if let open { open() } else { choose(label.pins[0]) } } label: { face }
        }
    }

    private var face: some View {
        VStack(spacing: -2) {
            SmallPicture(library: library, capture: label.pins[0].capture)
                .frame(width: 46, height: 37)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(isChosen ? Palette.copper : Color(0xE9E9DB), lineWidth: 2) }
                .shadow(color: .black.opacity(0.4), radius: 3, y: 4)
                .offset(y: isHovered && !isCalm && !isOff ? -4 : 0)
                .part(part + "-picture")
            HStack(spacing: 0) {
                Text(label.pins[0].place.title)
                Text(label.numbers).fixedSize().layoutPriority(1)
            }
                .font(.ui(11)).monospacedDigit().lineLimit(1)
                .foregroundStyle(isChosen ? Color(0x1D211C) : Color(0xF5F4E8))
                .padding(.horizontal, 7)
                .frame(maxWidth: label.width)
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: 21.4)
                .background(isChosen ? Color(0xE7A069) : Color(0x151E1A).opacity(0.95), in: .rect(cornerRadius: 4))
                .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
                .part(part + "-name")
        }
        .contentShape(.rect)
    }
}

/// Land, water, borders and towns, without anything to click.
struct MapGround: View {
    let frame: MapFrame
    var labels: [MapLabel] = []
    var hasNames = true
    @State private var towns: [MapTown] = []

    private struct Area: Equatable {
        let frame: MapFrame
        let size: CGSize
        let dropped: Int
    }

    var body: some View {
        GeometryReader { space in
            let size = space.size
            let ink = MapInk.shared
            // Drawing is not watched, so this is what draws again once more was read.
            let _ = ink.revision
            Canvas(rendersAsynchronously: false) { context, size in
                ink.draw(frame, size, &context)
                for town in MapTowns.arrange(towns, on: frame, in: size, around: labels) {
                    context.draw(Text(town.name).font(.display(14)).kerning(0.8).foregroundStyle(Color(0xB9C5B5)), at: town.at)
                }
                MapLeads.draw(labels, &context)
            }
            .task(id: Area(frame: frame, size: size, dropped: ink.dropped)) {
                guard size.width > 0 else { return }
                await Parts.whileUnderway {
                    await ink.prepare(frame, size)
                    guard hasNames else { return }
                    // While the map moves, the names that are there move along.
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    let found = await Task.detached { [frame] in MapTowns.find(on: frame, in: size) }.value
                    if !Task.isCancelled { towns = found }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// From a place to a label that had to stand beside it.
private struct MapLeads: View {
    let labels: [MapLabel]

    var body: some View {
        Canvas { context, _ in Self.draw(labels, &context) }.allowsHitTesting(false).accessibilityHidden(true)
    }

    static func draw(_ labels: [MapLabel], _ context: inout GraphicsContext) {
        for label in labels where label.isAway {
            var line = Path()
            line.move(to: label.spot)
            line.addLine(to: label.middle)
            context.stroke(line, with: .color(Color(0xE9E9DB).opacity(0.7)), lineWidth: 1)
            context.fill(Path(ellipseIn: CGRect(x: label.spot.x - 3, y: label.spot.y - 3, width: 6, height: 6)), with: .color(Color(0xE9E9DB)))
        }
    }
}

/// The lines of the offline map, read once for each part of the world.
@MainActor
@Observable
final class MapInk {
    static let shared = MapInk()

    private struct Lines: Sendable {
        var land = Path(), water = Path(), shore = Path(), borders = Path(), regions = Path()
    }

    private var cells: [MapCell: Lines] = [:]
    /// Goes up whenever there is more to draw.
    private(set) var revision = 0
    /// Goes up whenever lines were dropped, which another map on the screen may still need.
    private(set) var dropped = 0

    /// Reads what a map of this size needs and is not there yet.
    func prepare(_ frame: MapFrame, _ size: CGSize) async {
        let missing = Set(frame.cells(in: size, fine: frame.isFine).map(\.cell)).filter { cells[$0] == nil }
        guard !missing.isEmpty else { return }
        let found = await Task.detached { missing.map { ($0, Self.lines($0)) } }.value
        // Enough for a long way around the world. What was dropped is read again.
        if cells.count > 600 {
            let present = Set(frame.cells(in: size, fine: frame.isFine).map(\.cell))
            cells = cells.filter { present.contains($0.key) }
            dropped += 1
        }
        cells.merge(found) { $1 }
        revision += 1
    }

    /// Paths of one cell in shares of the world.
    private nonisolated static func lines(_ cell: MapCell) -> Lines {
        var lines = Lines()
        for shape in mapShapes(isFine: cell.isFine, column: cell.column, row: cell.row) {
            var path = Path()
            let points = stride(from: 0, to: shape.points.count - 1, by: 2).map {
                MapFrame.world(Double(shape.points[$0 + 1]), Double(shape.points[$0]))
            }
            path.addLines(points)
            switch shape.kind {
            case .land: path.closeSubpath(); lines.land.addPath(path)
            case .water: path.closeSubpath(); lines.water.addPath(path)
            case .shore: lines.shore.addPath(path)
            case .border: lines.borders.addPath(path)
            case .region: lines.regions.addPath(path)
            }
        }
        return lines
    }

    func draw(_ frame: MapFrame, _ size: CGSize, _ context: inout GraphicsContext) {
        // As in the mockup, the colours run over the map and not over the world.
        func fill(_ path: Path?, _ from: Int, _ to: Int, _ end: CGPoint, _ context: GraphicsContext) {
            var context = context
            if let path { context.clip(to: path, style: FillStyle(eoFill: true)) }
            context.scaleBy(x: size.width, y: size.height)
            context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: 1)),
                         with: .linearGradient(Gradient(colors: [Color(from), Color(to)]), startPoint: .zero, endPoint: end))
        }
        let sea = (0x203840, 0x274452, CGPoint(x: 1, y: 1))
        fill(nil, sea.0, sea.1, sea.2, context)

        let (origin, scale) = (frame.origin(in: size), frame.scale)
        var all = Lines()
        var shown = frame.cells(in: size, fine: frame.isFine)
        // Until the first of the finer lines are read, the map keeps the others.
        if frame.isFine, !shown.contains(where: { cells[$0.cell] != nil }) { shown = frame.cells(in: size, fine: false) }
        for (cell, world) in shown {
            guard let lines = cells[cell] else { continue }
            let place = CGAffineTransform(translationX: origin.x + Double(world) * scale, y: origin.y).scaledBy(x: scale, y: scale)
            all.land.addPath(lines.land, transform: place)
            all.water.addPath(lines.water, transform: place)
            all.shore.addPath(lines.shore, transform: place)
            all.borders.addPath(lines.borders, transform: place)
            all.regions.addPath(lines.regions, transform: place)
        }
        fill(all.land, 0x3A493E, 0x26372F, CGPoint(x: 0.5, y: 1), context)
        fill(all.water, sea.0, sea.1, sea.2, context)
        let round = StrokeStyle(lineWidth: min(max(frame.zoom - 3, 1), 6), lineCap: .round, lineJoin: .round)
        context.stroke(all.shore, with: .color(Color(0x455E52)), style: round)
        context.stroke(all.regions, with: .color(Color(0x8FA08F).opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        context.stroke(all.borders, with: .color(Color(0xA3AFA6).opacity(0.5)), lineWidth: 1)
    }
}

// MARK: In the inspector

/// Where the selected photo was taken. A click leads to the page Places.
struct PhotoLocation: View {
    let models: Models
    let capture: Int64
    let captured: String?
    @State private var found: (capture: Int64, at: TakenAt)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Location").frame(height: 15)
            switch found.flatMap({ $0.capture == capture ? $0.at : nil }) {
            case .here(let latitude, let longitude, let place): map(Spot(latitude, longitude), place)
            case .nowhere: words("No recorded coordinates")
            case .unknown:
                words("Not known").help(models.home.positionUnknown)
            case nil: Color.clear.frame(height: 80)
            }
        }
        .task(id: "\(capture) \(models.library.revision ?? 0)") {
            let (folium, capture) = (models.library.folium, capture)
            let at = await Task.detached { try? folium.takenAt(capture: capture) }.value
            if let at, !Task.isCancelled { found = (capture, at) }
        }
    }

    private func map(_ spot: Spot, _ place: PlaceInfo) -> some View {
        Button {
            Task {
                await models.navigator.showOnMap(place)
                models.places.reveal(place.id)
            }
        } label: {
            MapGround(frame: MapFrame(middle: spot, zoom: 8.5), hasNames: false)
                .overlay { Icon(.place, 19, isFilled: true).foregroundStyle(Color(0xEBB077)).shadow(color: Color(0x151815), radius: 1, x: 1, y: 2).offset(y: -9) }
                .overlay(alignment: .bottom) {
                    Text(place.titleWithRegion)
                        .font(.ui(12, .medium)).foregroundStyle(.white).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(EdgeInsets(top: 17, leading: 10, bottom: 7, trailing: 10))
                        .background(LinearGradient(colors: [.clear, Color(0x101613).opacity(0.85)], startPoint: .top, endPoint: .bottom))
                }
                .frame(height: 80)
                .clipShape(.rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(place.fullTitle)\n\(spot.title)\nOpen in Explore")
        .accessibilityLabel("\(place.titleWithRegion), \(spot.title)")
        .accessibilityHint("Shows it on the map")
        .part("inspector-map")
    }

    private func words(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.ui(12.5)).foregroundStyle(Palette.quiet)
            if let captured {
                QuietButton("Show the whole day", .clock) {
                    var view = LibraryView()
                    view.filters.period = String(captured.prefix(10))
                    Task { await models.navigator.show(view) }
                }
                .part("whole-day")
            }
        }
    }
}
