import FoliumKit
import SwiftUI

/// Time runs down the side. A click or a drag goes there, and pointing at it shows
/// what is there. The selection stays.
struct TimelineStrip: View {
    let models: Models
    @Binding var asking: Asking?
    @State private var pointer: CGFloat?
    @State private var isDragged = false
    /// The pictures that came last, and what they were asked for.
    @State private var preview: (question: Question, pictures: [Data])?

    /// Where the pointer is means something else once the photos have changed.
    private struct Question: Equatable {
        let mark: DateMark
        let view: LibraryView
        let revision: UInt64?
    }

    private var library: LibraryModel { models.library }
    private var isSteered: Bool { models.navigator.steersTimeline }

    /// With the line on its side.
    static let width: CGFloat = 54
    /// Above the track is the year.
    private static let head: CGFloat = 32
    private static let foot: CGFloat = 9

    var body: some View {
        GeometryReader { space in
            let timeline = library.timeline(height: space.size.height - Self.head - Self.foot)
            VStack(spacing: 0) {
                Button { if opened == nil { asking = .date } else { library.closePeriod() } } label: {
                    Text(opened.map { "‹ \($0.stamp())" } ?? year)
                        .font(.ui(11, .medium))
                        .foregroundStyle(Color(0xBCD3C1))
                        .frame(height: Self.head)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(opened == nil ? "Go to a date · D" : "Back to the time around it · Esc")
                .accessibilityLabel(opened.map { "Back from \($0.title())" } ?? "Go to a date")
                .part(opened == nil ? "timeline-year" : "timeline-back")
                track(timeline)
                    .frame(height: timeline.height)
                    .contentShape(.rect)
                    .overlay {
                        DragArea { height in
                            isDragged = true
                            models.navigator.steersTimeline = true
                            pointer = height
                            library.drag(to: height, on: timeline)
                        } ended: {
                            isDragged = false
                            library.endDrag()
                        } opened: { height in
                            if let mark = timeline.mark(at: height) { Task { await library.open(mark) } }
                        }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let place): pointer = place.y
                        case .ended: if !isDragged { pointer = nil }
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Timeline")
                    .accessibilityValue(library.currentMark.map { "\($0.title()), \($0.contents)" } ?? "")
                    .accessibilityAction(named: "Open this time") { if let mark = library.currentMark { Task { await library.open(mark) } } }
                    .accessibilityAdjustableAction { library.step(dates: $0 == .increment ? 1 : -1) }
                    .overlay(alignment: .topLeading) { card(timeline) }
                    .task(id: question(timeline)) {
                        guard let question = question(timeline) else { return preview = nil }
                        let pictures = await library.previewWhenReady(of: question.mark)
                        if !Task.isCancelled { preview = (question, pictures) }
                    }
                Spacer(minLength: 0)
            }
            .onChange(of: space.size.height, initial: true) {
                library.marksShown = max(4, Int(timeline.height / 32))
            }
        }
        .frame(width: Self.width - 1)
        .background(Palette.timeline, in: UnevenRoundedRectangle(topLeadingRadius: 9))
        // A line on the side of the photos only. It follows the round corner.
        .overlay {
            UnevenRoundedRectangle(topLeadingRadius: 9).strokeBorder(Palette.line)
                .padding(.trailing, -2).padding(.bottom, -2).padding(.top, -1).clipped().allowsHitTesting(false)
        }
        // The arrow keys belong to the timeline until Escape, or a click on a photo.
        .overlay(alignment: .leading) { if isSteered { Palette.sage.frame(width: 2).padding(.top, 9) } }
        .padding(.leading, 1)
        .part("timeline")
        .zIndex(1)
        .accessibilityElement(children: .contain)
    }

    /// The period whose parts are shown. Its name needs no count.
    private var opened: DateMark? { library.opened.last.map { DateMark(period: $0, index: 0, captures: 0, videos: 0) } }

    private var year: String {
        guard let period = library.currentMark?.period, !period.isEmpty else { return "–" }
        return String(period.prefix(4))
    }

    private func track(_ timeline: Timeline) -> some View {
        ZStack(alignment: .topTrailing) {
            Palette.line.frame(width: 1).padding(.trailing, 7)
            VStack(spacing: 0) {
                ForEach(Array(timeline.marks.enumerated()), id: \.element.id) { index, mark in
                    let isCurrent = library.currentMark == mark
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(mark.stamp())
                            .font(.ui(10, .medium))
                            .kerning(0.3)
                            .foregroundStyle(isCurrent ? Color(0xFFC38F) : Color(0xBCCAC0))
                            .lineLimit(1)
                            .fixedSize()
                            .frame(height: 12)
                            .padding(.bottom, 2)
                        ForEach(0..<timeline.lines(of: mark), id: \.self) { _ in
                            Capsule(style: .circular)
                                .fill(isCurrent ? Color(0xEFA86D) : Color(0x94BB9E))
                                .opacity(isCurrent ? 1 : 0.16 + 0.82 * share(mark))
                                .frame(width: 13 + 29 * share(mark), height: 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .frame(height: timeline.share)
                    // It stands in the gap between two dates, which is at least this high.
                    .overlay(alignment: .topTrailing) {
                        if let year = timeline.newYear(at: index, below: (library.opened.last?.count ?? 0) > 4 ? "" : year) {
                            Text(year).font(.ui(9, .semibold)).foregroundStyle(Color(0x94BB9E)).fixedSize()
                                .frame(height: 10)
                                .part("year-\(year)")
                                .offset(y: -4)
                        }
                    }
                }
            }
            .padding(.trailing, 10)
            // It stands beside the lines of its date, where it hides nothing.
            if let mark = library.currentMark {
                Capsule(style: .circular)
                    .fill(Color(0xEDAA74))
                    .shadow(color: Color(0x0D100F), radius: 2, y: 1)
                    .frame(width: 7, height: 20)
                    .padding(.trailing, 4)
                    .offset(y: timeline.middle(of: mark) - 2)
            }
        }
    }

    /// How busy a mark is, from 0 to 1.
    private func share(_ mark: DateMark) -> CGFloat {
        (CGFloat(mark.captures) / CGFloat(library.marks.map(\.captures).max() ?? 1)).squareRoot()
    }

    private func question(_ timeline: Timeline) -> Question? {
        guard let pointer, let mark = timeline.mark(at: pointer) else { return nil }
        return Question(mark: mark, view: library.view, revision: library.revision)
    }

    @ViewBuilder private func card(_ timeline: Timeline) -> some View {
        if let pointer, let question = question(timeline) {
            let (mark, pictures) = (question.mark, preview?.question == question ? preview?.pictures ?? [] : [])
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    ForEach(Array(pictures.enumerated()), id: \.offset) { index, picture in
                        Picture(data: picture).frame(width: 62, height: 46).clipShape(.rect(cornerRadius: 3))
                            .part("timeline-picture-\(index)")
                    }
                }
                .frame(width: 194, height: 46, alignment: .leading)
                Text(mark.title()).font(.ui(12.5, .semibold)).foregroundStyle(Palette.ivory)
                    .part("preview-\(mark.period)")
                Text(mark.contents + (mark.flagged > 0 ? " · \(mark.flagged) flagged" : ""))
                    .font(.ui(11.5))
                    .foregroundStyle(Palette.quiet)
                if library.canOpen(mark) {
                    Text("Double-click to open").font(.ui(11)).foregroundStyle(Palette.soft)
                }
            }
            .padding(9)
            .background(Color(0x232A26), in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.12)) }
            .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
            .part("timeline-preview")
            .offset(x: -222, y: min(max(pointer - 50, 0), max(timeline.height - 130, 0)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Follows a drag up and down. While SwiftUI's own gesture runs, the app gets no keys, and
/// Escape has to take the drag back.
private struct DragArea: NSViewRepresentable {
    let moved: (CGFloat) -> Void
    let ended: () -> Void
    let opened: (CGFloat) -> Void

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { (view.moved, view.ended, view.opened) = (moved, ended, opened) }

    final class Area: NSView {
        var moved: (CGFloat) -> Void = { _ in }
        var ended: () -> Void = {}
        var opened: (CGFloat) -> Void = { _ in }
        private var isOpening = false

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        // A photo takes a click while another app is in front, so the timeline does too.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            isOpening = event.clickCount.isMultiple(of: 2)
            if isOpening { opened(height(event)) } else { moved(height(event)) }
        }
        // A hand moves a little before it lets go.
        override func mouseDragged(with event: NSEvent) { if !isOpening { moved(height(event)) } }
        override func mouseUp(with event: NSEvent) { if !isOpening { ended() } }

        private func height(_ event: NSEvent) -> CGFloat { convert(event.locationInWindow, from: nil).y }
    }
}
