import FoliumKit
import SwiftUI

/// What the archive holds and what each source covered. There is no overall score,
/// because no source can speak for another.
struct SourcesScreen: View {
    let models: Models

    private var model: SourcesModel { models.sources }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Headline("Archive status", "What Folium knows, and what it has not checked. Nothing here changes a source.")
                archive
                HStack {
                    SectionTitle("Sources")
                    Spacer()
                    if model.isChecking {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking")
                    } else if !model.sources.isEmpty {
                        Button("Check now") { Task { await model.check() } }.buttonStyle(.folium)
                    }
                }
                .padding(.top, 8)
                if model.sources.isEmpty {
                    Text("No source is connected yet.").foregroundStyle(Palette.quiet)
                }
                if let pause = model.pause {
                    Label(pause, systemImage: "pause.circle").foregroundStyle(Palette.copper)
                }
                ForEach(model.sources, id: \.id) { SourceCard(source: $0, model: model) }
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.copper)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .part("archive-page")
    }

    @ViewBuilder private var archive: some View {
        let library = models.library
        if let report = library.archive {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(report.name).font(.ui(15, .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(report.connected ? "Connected" : "Offline")
                        .foregroundStyle(report.connected ? Palette.sage : Palette.copper)
                }
                Text(report.coverage).monospacedDigit()
                Text("This counts the files that Folium knows about. It says nothing about files that no scan has seen.")
                    .foregroundStyle(Palette.quiet)
                ForEach(report.gaps, id: \.self) { gap in
                    Label(gap, systemImage: "exclamationmark.circle").foregroundStyle(Palette.copper)
                }
                HStack(spacing: 10) {
                    Button(library.isScanning ? "Scanning…" : "Scan the archive") { Task { await library.scanArchive() } }
                        .buttonStyle(.foliumPrimary)
                        .disabled(library.isScanning || !report.connected)
                        .help("Reads the drive. Nothing on it changes.")
                    Button("Show what is not archived") {
                        Task { await models.navigator.show(.section(.notArchived)) }
                    }
                    .buttonStyle(.folium)
                    .part("show-missing")
                }
                .padding(.top, 4)
            }
        }
    }
}

/// A group of facts on a page.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .font(.ui(13))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Palette.inspector, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.055)) }
    }
}

struct SourceCard: View {
    let source: SourceReport
    let model: SourcesModel

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Label { Text(source.label) } icon: { Icon(Sidebar.sign(for: source.label)) }
                    .font(.ui(15, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(source.status()).foregroundStyle(source.failure == nil ? Palette.sage : Palette.copper)
            }
            Text(source.coverage).monospacedDigit()
            ForEach(source.limits, id: \.self) { Text($0).foregroundStyle(Palette.quiet) }
            ForEach(source.gaps, id: \.self) { gap in
                Label(gap.explanation, systemImage: "exclamationmark.circle").foregroundStyle(Palette.copper)
            }
            if source.canRetry {
                Button("Try again") { Task { await model.retry(source) } }
                    .buttonStyle(.folium)
                    .disabled(model.isChecking)
            }
        }
    }
}
