import FoliumKit
import SwiftUI

/// What each source covered and what it left out. There is no overall score,
/// because no source can speak for another.
struct SourcesScreen: View {
    let model: SourcesModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    Headline("Sources", "Folium only reads from these. Nothing in them is changed or removed.")
                    Spacer()
                    if model.isChecking {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking")
                    } else if !model.sources.isEmpty {
                        Button("Check Now") { Task { await model.check() } }
                    }
                }
                if model.sources.isEmpty {
                    Text("No source is connected yet.").foregroundStyle(.secondary)
                }
                if let pause = model.pause {
                    Label(pause, systemImage: "pause.circle").foregroundStyle(Palette.copper)
                }
                ForEach(model.sources, id: \.id) { SourceCard(source: $0, model: model) }
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.copper)
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SourceCard: View {
    let source: SourceReport
    let model: SourcesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(source.label).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(source.status())
                    .foregroundStyle(source.failure == nil ? Palette.sage : Palette.copper)
            }
            Text(source.coverage).monospacedDigit()
            ForEach(source.limits, id: \.self) { Text($0).foregroundStyle(.secondary) }
            ForEach(source.gaps, id: \.self) { gap in
                Label(gap.explanation, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Palette.copper)
            }
            if source.canRetry {
                Button("Try Again") { Task { await model.retry(source) } }.disabled(model.isChecking)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.sidebar, in: .rect(cornerRadius: 8))
    }
}
