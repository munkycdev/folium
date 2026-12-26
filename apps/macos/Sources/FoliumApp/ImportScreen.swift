import FoliumKit
import SwiftUI

/// The question about a card, and what became of it. It looks like a dialog, but the window
/// stays free: leaving the page is not an answer, and an import goes on without it.
struct ImportScreen: View {
    let models: Models

    private var model: ImportModel { models.importer }
    private var label: String { model.card?.label ?? "The card" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Camera card · \(model.card == nil ? "Not connected" : "Connected")").frame(height: 14.7)
                Text(title).font(.display(27)).kerning(-0.68).lineLimit(1).minimumScaleFactor(0.7).frame(height: 32.9)
                    .accessibilityAddTraits(.isHeader)
                    .part("import-title")
                    .padding(.top, 5)
                Words(explanation).padding(.top, 11)
                account
                if !model.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 3) { ForEach(model.warnings, id: \.self) { remark($0) } }
                        .part("import-warnings")
                        .padding(.top, 11)
                }
                if let message = model.message { remark(message).padding(.top, 11) }
                foot
            }
            .padding(25)
            .frame(width: 500, alignment: .leading)
            .box(Palette.dialog)
            .part("import-panel")
            .padding(.vertical, 55)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .part("import-page")
    }

    // MARK: What it says

    private var title: String {
        switch model.phase {
        case .noCard: "No card connected"
        case .needsCard(let files): "\(counted(files, "file")) still \(files == 1 ? "needs" : "need") the card"
        case .asking, .leftAlone: "\(label) is connected"
        case .importing: "Importing from \(label)"
        case .waiting: "Import paused"
        case .finished: "Imported \(model.lastImport?.shoot ?? "")"
        case .problems:
            { "\(counted($0, "file")) \($0 == 1 ? "needs" : "need") your attention" }(model.lastImport?.problems.count ?? 0)
        }
    }

    private var explanation: String {
        switch model.phase {
        case .noCard: "Folium asks before it reads a card."
        case .needsCard: "Reconnect it, then choose Resume import. What is on the archive stays there."
        case .asking where models.navigator.listed == model.card?.mount:
            "Its list of files was read for the picker. No file has been opened or copied."
        case .asking: "Nothing on it has been read since it was connected."
        case .leftAlone: "Folium is leaving it alone."
        case .importing where models.library.archive?.connected == false:
            "Folium reads the card, so that you can look at its photos now. They are copied when the archive drive is here."
        case .importing: model.inspection.explanation ?? "Finished files stay on the archive. You can stop and resume later."
        case .waiting(let reason) where model.shown != nil && !reason.isQuestion:
            "You can look at the photos and rate them now. " + reason.explanation
        case .waiting(let reason): reason.explanation
        case .finished: model.lastImport?.account ?? ""
        case .problems: "Everything already on the archive has been kept."
        }
    }

    @ViewBuilder private var account: some View {
        switch model.phase {
        case .noCard: EmptyView()
        case .asking, .leftAlone:
            if let resumable = model.card?.resumable, resumable > 0 {
                well("An earlier import still needs \(counted(Int(resumable), "file"))", "They are on this card. Reading them needs your word again.")
            }
            archive
        case .importing, .waiting: progress
        case .needsCard: progress
        case .finished: notes
        case .problems:
            progress
            VStack(spacing: 0) {
                ForEach(model.lastImport?.problems ?? [], id: \.name) { file in
                    Line(title: file.name, detail: file.problem.explanation) { EmptyView() }
                }
            }
            .padding(.top, 14)
        }
    }

    /// Known from the drive itself, without reading the card.
    @ViewBuilder private var archive: some View {
        if let report = models.library.archive {
            Line(title: report.name,
                 detail: report.connected ? "The archive is connected. Every copy is read back from it."
                     : "The archive is away. Approved files wait for this very drive.") {
                Icon(.drive).foregroundStyle(report.connected ? Palette.sage : Palette.quiet)
            }
            .part("import-archive")
            .padding(.top, 14)
        }
    }

    @ViewBuilder private var progress: some View {
        if let summary = model.lastImport, summary.files > 0 {
            VStack(alignment: .leading, spacing: 9) {
                Text("\(summary.verified) of \(counted(Int(summary.files), "file")) verified")
                    .font(.ui(15, .semibold)).monospacedDigit().frame(height: 19.5)
                GeometryReader { space in
                    Palette.sage.frame(width: space.size.width * Double(summary.verified) / Double(summary.files))
                }
                .frame(height: 3)
                .background(.white.opacity(0.098))
                .clipShape(.capsule)
                .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .part("import-progress")
            .padding(.top, 15)
            notes
        }
    }

    @ViewBuilder private var notes: some View {
        let notes = model.lastImport?.notes ?? []
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 3) { ForEach(notes, id: \.self) { remark($0) } }
                .padding(.top, 11)
        }
    }

    private func remark(_ text: String) -> some View {
        Text(text).font(.ui(12)).foregroundStyle(Palette.copper).fixedSize(horizontal: false, vertical: true)
    }

    private func well(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.ui(15, .semibold)).frame(height: 19.5)
            Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).frame(height: 16.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .padding(.top, 15)
    }

    // MARK: What can be done

    // Return is not wired to any of these. A stray key press is not consent.
    @ViewBuilder private var foot: some View {
        let (phase, canResume) = (model.phase, model.card?.resumable ?? 0 > 0)
        let hasPhotos = model.shown != nil
        if phase != .noCard, model.card != nil || hasPhotos {
            HStack(spacing: 6) {
                switch phase {
                case .needsCard: look.buttonStyle(.foliumPrimary)
                case .importing, .waiting:
                    Button("Stop") { model.leaveAlone() }.part("import-stop")
                    if hasPhotos { look.buttonStyle(.foliumPrimary) }
                    if case .waiting(let reason) = phase, reason.isQuestion { GoOn(model: model) }
                case .finished, .problems:
                    choose
                    new.buttonStyle(.folium)
                    if phase == .finished {
                        look.buttonStyle(.foliumPrimary)
                    } else if model.lastImport?.canTryAgain ?? false {
                        Button { model.tryAgain() } label: { Signed("Try again", .again) }
                            .buttonStyle(.foliumPrimary).part("import-again")
                    }
                default:
                    if phase == .asking {
                        // The window takes Escape for it, before anything else can.
                        Button("Not now") { model.leaveAlone() }.part("not-now")
                    }
                    // There is no room for it beside Not now, and that answer comes first.
                    if phase == .leftAlone && hasPhotos { look.buttonStyle(.folium) }
                    choose
                    if canResume {
                        new.buttonStyle(.folium)
                        // Without a sign, so that all four fit and can be read.
                        Button("Resume import") { model.resumeImport() }
                            .buttonStyle(.foliumPrimary).part("import-resume")
                    } else {
                        new.buttonStyle(.foliumPrimary)
                    }
                }
            }
            .buttonStyle(.folium)
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 20)
        }
    }

    private var look: some View {
        Button(action: review) { Signed("Review shoot", .photo) }.part("import-review")
    }

    private var new: some View {
        Button { model.importNew() } label: { Text("Import new") }.part("import-new")
    }

    private var choose: some View {
        Button("Choose items…") { model.chooseItems() }.part("choose-items")
    }

    /// The photos of this import and no others.
    private func review() {
        guard let last = model.card == nil ? model.lastImport : model.card?.summary else { return }
        let view = LibraryView(.shoot(last.id, last.card))
        Task { await models.navigator.show(view) }
    }
}

/// Shows what is on the card. Only what is selected is read and copied.
struct ItemPicker: View {
    @Bindable var model: ImportModel
    let limit: CGFloat

    private var items: [PickerItem] { model.picker ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHead(eyebrow: "\(model.card?.label ?? "Card") · \(counted(items.count, "file"))",
                       title: "Choose items to import") { model.cancelPicker() }
            Words("Only what you select is read and copied.").padding(.top, 11)
            List(Array(items.enumerated()), id: \.element.name, selection: $model.selection) { index, item in
                HStack(spacing: 10) {
                    Icon(item.isVideo ? .video : .photo, 14).foregroundStyle(Palette.quiet)
                    Text(item.name).font(.ui(13))
                    Spacer()
                    Text(Int64(item.size).formatted(.byteCount(style: .file))).font(.ui(12)).foregroundStyle(Palette.quiet)
                }
                .frame(height: 28)
                .part("picker-\(index)")
                .listRowBackground(model.selection.contains(item.name) ? Color(0x3B3229) : .clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(Palette.well, in: .rect(cornerRadius: 7))
            .frame(height: min(CGFloat(items.count) * 34 + 12, limit - 240, 420))
            .padding(.top, 15)
            HStack(spacing: 9) {
                let companions = model.missingCompanions.count
                if companions > 0 {
                    QuietButton("Add \(counted(companions, "matching file"))", .plus) { model.addCompanions() }
                        .part("picker-companions")
                }
                Spacer(minLength: 0)
                Button("Cancel") { model.cancelPicker() }.buttonStyle(.folium).part("picker-cancel")
                Button(importTitle) { model.importSelected() }
                    .buttonStyle(.foliumPrimary)
                    .disabled(model.selection.isEmpty)
                    .part("picker-import")
            }
            .padding(.top, 20)
        }
        .padding(25)
        .part("picker")
    }

    private var importTitle: String {
        model.selection.isEmpty ? "Import selected" : "Import \(counted(model.selection.count, "file"))"
    }
}
