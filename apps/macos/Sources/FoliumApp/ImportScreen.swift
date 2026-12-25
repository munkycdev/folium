import FoliumKit
import SwiftUI

enum Palette {
    static let canvas = Color(red: 0x18 / 255, green: 0x1A / 255, blue: 0x19 / 255)
    static let sidebar = Color(red: 0x1C / 255, green: 0x24 / 255, blue: 0x20 / 255)
    static let ivory = Color(red: 0xF3 / 255, green: 0xF0 / 255, blue: 0xE8 / 255)
    static let sage = Color(red: 0x8F / 255, green: 0xB4 / 255, blue: 0x9A / 255)
    static let copper = Color(red: 0xD1 / 255, green: 0x8B / 255, blue: 0x54 / 255)
}

struct ImportScreen: View {
    @Bindable var model: ImportModel

    var body: some View {
        HStack(spacing: 0) {
            SyntheticMacPanel(model: model)
                .frame(width: 230)
                .background(Palette.sidebar)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.canvas)
        .foregroundStyle(Palette.ivory)
        .tint(Palette.copper)
        .task(id: model.isWorking) {
            // Progress is read from the engine, not pushed, so it cannot run ahead.
            while model.isWorking && !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .sheet(isPresented: pickerShown) { ItemPicker(model: model) }
    }

    private var pickerShown: Binding<Bool> {
        Binding { model.picker != nil } set: { if !$0 { model.cancelPicker() } }
    }

    private var content: some View {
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
                HStack {
                    Button("Try Again") { model.tryAgain() }.buttonStyle(.borderedProminent)
                    Button("Not Now") { model.leaveAlone() }
                }
            }
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.copper)
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
        .padding(40)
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
                .foregroundStyle(.secondary)
        }
        HStack {
            // Return is not wired to any of these. A stray key press is not consent.
            if resumable > 0 {
                Button("Resume Import") { model.resumeImport() }.buttonStyle(.borderedProminent)
                Button("Import New") { model.importNew() }
            } else {
                Button("Import New") { model.importNew() }.buttonStyle(.borderedProminent)
            }
            Button("Choose Items…") { model.chooseItems() }
            if model.phase == .asking {
                Button("Not Now") { model.leaveAlone() }.keyboardShortcut(.cancelAction)
            }
        }
        .controlSize(.large)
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
            ForEach(summary.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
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
                Text(file.problem.explanation).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct Headline: View {
    let title: String
    let detail: String?

    init(_ title: String, _ detail: String?) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if let detail, !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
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
                    Text(Int64(item.size).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                }
            }
            HStack {
                if let companions, companions > 0 {
                    Button("Add \(counted(companions, "Matching File"))") { model.addCompanions() }
                }
                Spacer()
                Button("Cancel") { model.cancelPicker() }.keyboardShortcut(.cancelAction)
                Button(importTitle) { model.importSelected() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 460)
    }

    private var companions: Int? { model.missingCompanions.count }

    private var importTitle: String {
        model.selection.isEmpty ? "Import Selected" : "Import \(counted(model.selection.count, "File"))"
    }
}

/// Stands in for the real devices. A shipping build has nothing like it.
struct SyntheticMacPanel: View {
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Synthetic Mac").font(.headline)
            Text("No real card, drive or photo is used.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Button("Insert Card") { model.simulateCardInserted() }.disabled(model.card != nil)
            Button("Remove Card") { model.simulateCardRemoved() }.disabled(model.card == nil)
            Divider()
            Button("Connect Archive") { model.simulateArchive("field") }
            Button("Connect Another Drive") { model.simulateArchive("other") }
            Button("Disconnect Drive") { model.simulateArchive(nil) }
            Spacer()
        }
        .buttonStyle(.link)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
