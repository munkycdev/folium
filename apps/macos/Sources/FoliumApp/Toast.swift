import FoliumKit
import SwiftUI

/// Says for a moment what was done. The photos stay in reach.
struct Toast: View {
    let models: Models
    @State private var shown: Notice?
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        ZStack {
            if let shown {
                HStack(spacing: 8) {
                    if shown.isTrouble { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                    Text(shown.text).allowsHitTesting(false)
                    if let change = shown.change, change == models.library.changes.last?.id {
                        Button("Undo") { Task { await models.takeBack() } }
                            .buttonStyle(.plain)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(0x24603A))
                            .padding(.leading, 6)
                            .frame(maxHeight: .infinity)
                            .contentShape(.rect)
                            .accessibilityLabel(models.lastChange.title ?? "Undo")
                            .part("toast-undo")
                    }
                }
                    .font(.ui(13))
                    .foregroundStyle(Color(0x1B271E))
                    .lineLimit(1)
                    .padding(.horizontal, 17)
                    .frame(height: 38.2)
                    .background {
                        RoundedRectangle(cornerRadius: 8).fill(Color(0xE7EEE6))
                            .shadow(color: .black.opacity(0.4), radius: 15, y: 8)
                            .allowsHitTesting(false)
                    }
                    .part("toast")
                    .transition(isCalm ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
        }
        .padding(.bottom, 65)
        .animation(.easeOut(duration: 0.14), value: shown)
        .task(id: models.notice) {
            guard let notice = models.notice else { return }
            shown = notice
            AccessibilityNotification.Announcement(notice.text).post()
            // A message with a button stays long enough to reach it.
            try? await Task.sleep(for: .seconds(notice.isTrouble ? 6 : notice.change == nil ? 2.4 : 5))
            while Parts.kept.contains("toast"), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            if !Task.isCancelled { shown = nil }
        }
    }
}
