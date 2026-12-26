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
                    Text(shown.text)
                }
                    .font(.ui(13))
                    .foregroundStyle(Color(0x1B271E))
                    .lineLimit(1)
                    .padding(.horizontal, 17)
                    .frame(height: 38.2)
                    .background(Color(0xE7EEE6), in: .rect(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.4), radius: 15, y: 8)
                    .part("toast")
                    .transition(isCalm ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
        }
        .padding(.bottom, 65)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.14), value: shown)
        .task(id: models.notice) {
            guard let notice = models.notice else { return }
            shown = notice
            AccessibilityNotification.Announcement(notice.text).post()
            try? await Task.sleep(for: .seconds(notice.isTrouble ? 6 : 2.4))
            if !Task.isCancelled { shown = nil }
        }
    }
}
