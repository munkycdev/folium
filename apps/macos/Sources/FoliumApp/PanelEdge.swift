import SwiftUI

extension EnvironmentValues {
    /// The width of the whole window, which limits its panels.
    @Entry var windowWidth: Double = 1400
}

/// The edge of a panel, which can be dragged. A double click brings back the usual width.
struct PanelEdge: View {
    let panel: String
    @Binding var width: Double
    let usual: Double
    let limits: ClosedRange<Double>
    /// Whether the photos are to the right of the panel.
    let isLeading: Bool
    @State private var start: Double?
    @State private var isHovered = false

    var body: some View {
        Color.clear
            .overlay { Color(0x9EC5AA).opacity(isHovered || start != nil ? 0.6 : 0).frame(width: 2) }
            .frame(width: 7)
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .onHover { isHovered = $0 }
            // The edge moves with the panel, so the drag is measured in the window.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? width
                    start = from
                    set(from + drag.translation.width * (isLeading ? 1 : -1))
                }
                .onEnded { _ in start = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { width = usual })
            .help("Drag to resize · Double-click to reset")
            .part("\(panel)-edge")
            .accessibilityElement()
            .accessibilityLabel("Width of the \(panel)")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { set(width + ($0 == .increment ? 12 : -12)) }
    }

    private func set(_ wanted: Double) { width = min(max(wanted, limits.lowerBound), limits.upperBound) }
}
