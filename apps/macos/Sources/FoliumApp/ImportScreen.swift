import FoliumKit
import SwiftUI

struct ImportScreen: View {
    @Bindable var model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch model.phase {
            case .noCard:
                Headline("No card connected", "Folium asks before it reads a card.")
            case .needsCard(let files):
                Headline("\(counted(files, "file")) still \(files == 1 ? "needs" : "need") the card",
                         "Reconnect it, then choose Resume Import.")
                account
            case .asking, .leftAlone:
                prompt
            case .importing:
                Headline("Importing from \(label)", nil)
                progress
            case .waiting(let reason):
                Headline("Import paused", reason.explanation)
                progress
            case .finished:
                Headline("Imported \(model.lastImport?.shoot ?? "")", nil)
                account
                again
            case .problems:
                Headline(problemTitle, "Everything already on the archive has been kept.")
                account
                problems
                if model.lastImport?.canTryAgain ?? false {
                    Button("Try Again") { model.tryAgain() }.buttonStyle(.foliumPrimary)
                }
                again
            }
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.copper)
            }
        }
        .buttonStyle(.folium)
        .frame(maxWidth: 520, alignment: .leading)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
        .part("import-page")
    }

    private var label: String { model.card?.label ?? "the card" }

    private var problemTitle: String {
        let count = model.lastImport?.problems.count ?? 0
        return "\(counted(count, "file")) \(count == 1 ? "needs" : "need") your attention"
    }

    @ViewBuilder private var prompt: some View {
        let resumable = Int(model.card?.resumable ?? 0)
        Headline("\(label) is connected",
                 model.phase == .leftAlone ? "Folium is leaving it alone."
                     : "Nothing on it has been read since it was connected.")
        if resumable > 0 {
            Text("An earlier import still needs \(counted(resumable, "file")) from this card.")
                .foregroundStyle(Palette.quiet)
        }
        HStack {
            // Return is not wired to any of these. A stray key press is not consent.
            if resumable > 0 {
                Button("Resume Import") { model.resumeImport() }.buttonStyle(.foliumPrimary)
                Button("Import New") { model.importNew() }
            } else {
                Button("Import New") { model.importNew() }.buttonStyle(.foliumPrimary).part("import-new")
            }
            Button("Choose Items…") { model.chooseItems() }.part("choose-items")
            if model.phase == .asking {
                Button("Not Now") { model.leaveAlone() }.keyboardShortcut(.cancelAction).part("not-now")
            }
        }
    }

    @ViewBuilder private var progress: some View {
        if let summary = model.lastImport, summary.files > 0 {
            ProgressView(value: Double(summary.verified), total: Double(summary.files)) {
                Text("\(summary.verified) of \(summary.files) verified").monospacedDigit()
            }
            .accessibilityValue("\(summary.verified) of \(summary.files) files verified")
        }
        Button("Stop") { model.leaveAlone() }
            .help("Finished files stay on the archive. You can resume later.")
    }

    @ViewBuilder private var account: some View {
        if let summary = model.lastImport {
            Label(summary.account, systemImage: summary.complete ? "checkmark.seal"
                : summary.problems.isEmpty ? "clock" : "exclamationmark.triangle")
                .foregroundStyle(summary.complete ? Palette.sage : Palette.ivory)
            ForEach(summary.notes, id: \.self) { Text($0).foregroundStyle(Palette.quiet) }
        }
    }

    private var again: some View {
        HStack {
            Button("Import New") { model.importNew() }
            Button("Choose Items…") { model.chooseItems() }
        }
    }

    private var problems: some View {
        ForEach(model.lastImport?.problems ?? [], id: \.name) { file in
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).monospaced()
                Text(file.problem.explanation).foregroundStyle(Palette.quiet)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct ItemPicker: View {
    @Bindable var model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Headline("Choose items to import", "Only what you select is read and copied.")
            List(model.picker ?? [], id: \.name, selection: $model.selection) { item in
                HStack {
                    Image(systemName: item.isVideo ? "video" : "photo").accessibilityHidden(true)
                    Text(item.name).monospaced()
                    Spacer()
                    Text(Int64(item.size).formatted(.byteCount(style: .file))).foregroundStyle(Palette.quiet)
                }
            }
            HStack {
                if let companions, companions > 0 {
                    Button("Add \(counted(companions, "Matching File"))") { model.addCompanions() }
                }
                Spacer()
                Button("Cancel") { model.cancelPicker() }.keyboardShortcut(.cancelAction)
                Button(importTitle) { model.importSelected() }
                    .buttonStyle(.foliumPrimary)
                    .disabled(model.selection.isEmpty)
            }
        }
        .buttonStyle(.folium)
        .padding(24)
        .frame(width: 560, height: 480)
        .part("picker")
        .background(Palette.inspector)
        .foregroundStyle(Palette.ivory)
        .font(.ui(13))
        .tint(Palette.sage)
    }

    private var companions: Int? { model.missingCompanions.count }

    private var importTitle: String {
        model.selection.isEmpty ? "Import Selected" : "Import \(counted(model.selection.count, "File"))"
    }
}
