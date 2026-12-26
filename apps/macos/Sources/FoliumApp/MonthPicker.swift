import FoliumKit
import SwiftUI

/// A month to choose a day from. The days with photos stand out.
struct MonthPicker: View {
    let library: LibraryModel
    @Binding var date: Date
    /// What Return does.
    let done: () -> Void
    @FocusState private var hasKeys: Bool
    @Environment(\.calendar) private var calendar

    var body: some View {
        let captures = library.captures(inMonth: date.formatted(Self.month))
        let chosen = calendar.component(.day, from: date)
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                turn("Previous year", .year, -1) { Text("«").font(.ui(16)) }
                turn("Previous month", .month, -1) { Icon(.back) }
                Text(date.formatted(.dateTime.month(.wide).year()))
                    .font(.ui(15, .medium))
                    .foregroundStyle(Palette.ivory)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                turn("Next month", .month, 1) { Icon(.forward) }
                turn("Next year", .year, 1) { Text("»").font(.ui(16)) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                        .font(.ui(11, .medium)).foregroundStyle(Palette.faint).frame(height: 18)
                        .accessibilityHidden(true)
                }
                // Always six weeks, so that the dialog keeps its height.
                ForEach(0..<42, id: \.self) { place in
                    let day = place - blanks + 1
                    if (1...length).contains(day) {
                        self.day(day, captures[day] ?? 0, isChosen: day == chosen)
                    } else {
                        Color.clear.frame(height: 32)
                    }
                }
            }
        }
        .padding(10)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeys)
        .task { hasKeys = true }
        .onMoveCommand { direction in
            switch direction {
            case .left: move(.day, -1)
            case .right: move(.day, 1)
            case .up: move(.day, -7)
            case .down: move(.day, 7)
            @unknown default: break
            }
        }
        .onKeyPress(.return) {
            done()
            return .handled
        }
    }

    private static let month = Date.ISO8601FormatStyle(timeZone: .current).year().month()

    private var length: Int { calendar.range(of: .day, in: .month, for: date)?.count ?? 31 }

    /// The empty places before the first of the month.
    private var blanks: Int {
        guard let first = calendar.dateInterval(of: .month, for: date)?.start else { return 0 }
        return (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }

    private func move(_ unit: Calendar.Component, _ count: Int) {
        if let next = calendar.date(byAdding: unit, value: count, to: date) { date = next }
    }

    private func turn(_ name: String, _ unit: Calendar.Component, _ count: Int,
                      @ViewBuilder sign: () -> some View) -> some View {
        Button { move(unit, count) } label: {
            sign().foregroundStyle(Palette.quiet).frame(width: 30, height: 28).contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .help(name)
        .accessibilityLabel(name)
    }

    private func day(_ day: Int, _ captures: Int, isChosen: Bool) -> some View {
        Button {
            move(.day, day - calendar.component(.day, from: date))
        } label: {
            Text(day.formatted())
                .font(.ui(13, captures > 0 ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isChosen ? Palette.ink : captures > 0 ? Palette.ivory : Palette.faint)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(isChosen ? Palette.sage : captures > 0 ? Palette.tint : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(Undimmed())
        .accessibilityLabel("\(day.formatted()), \(captures == 0 ? "no photos" : "\(captures.formatted()) photos")")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
