import FoliumKit
import SwiftUI

/// What the archive holds and what each source covered. There is no overall score,
/// because no source can speak for another.
struct ArchiveDialog: View {
    @Binding var asking: Asking?
    let models: Models
    /// How high it may be.
    let limit: CGFloat
    @State private var height: CGFloat?
    /// Photos whose files are known nowhere but on the drive.
    @State private var onlyHere: Int?
    /// Verified files that were on the drive before Folium.
    @State private var found: UInt64 = 0

    private var library: LibraryModel { models.library }
    private var sources: SourcesModel { models.sources }
    private var moves: MovesModel { models.moves }
    private var report: ArchiveReport? { library.archive }
    private var isOpen: Bool { asking == .archive(coverage: true) }

    var body: some View {
        ScrollViewReader { way in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DialogHead(eyebrow: "Archive · \(state)", title: report?.name ?? "Archive", close: close)
                    Words(explanation).padding(.top, 11)
                    if models.importer.waiting.isQuestion { GoOn(model: models.importer).padding(.top, 11) }
                    well.padding(.top, 15)
                    rows(way).padding(.top, 14)
                    coverage(way).padding(.top, 14).id("coverage")
                    foot.padding(.top, 20)
                }
                .padding(25)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height ?? limit, limit))
        }
        .part("archive-page")
        .task(id: report) {
            onlyHere = await library.photosOnlyOnArchive()
            found = await library.filesFoundOnArchive()
            await moves.refresh()
        }
    }

    private func close() { asking = nil }

    // MARK: The drive

    private var state: String { report?.connected == true ? "Connected" : "Offline" }

    /// Files that a source has listed and that are still to be copied. Until then the catalog
    /// does not count them, so the numbers here must not look like all there is.
    private var waiting: Int { sources.sources.reduce(0) { $0 + Int($1.waiting) } }

    private var explanation: String {
        let reason = models.importer.waiting
        let drive = if report?.connected == true {
            reason == .space || reason.isQuestion ? reason.explanation
                : models.importer.inspection.explanation ?? "The drive is connected."
        } else if reason == .wrongDrive {
            reason.explanation
        } else {
            "Previews work while the drive is away. Copying waits for this very drive."
        }
        let limit = if waiting > 0 {
            "The numbers leave out \(counted(waiting, "file that waits at its source", "files that wait at their sources")), and files that no scan has seen."
        } else {
            "The numbers say nothing about files that no scan has seen."
        }
        return drive + " " + limit
    }

    private var well: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(report?.known ?? "").font(.ui(15, .semibold)).monospacedDigit().frame(height: 19.5)
                .accessibilityAddTraits(.isHeader)
                .part("archive-known")
            if let ended = report?.scanned(isReading: models.importer.isReadingDrive) {
                Text(ended).font(.ui(12)).foregroundStyle(Palette.quiet).frame(minHeight: 16.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach((report?.gaps ?? []) + [library.message].compactMap { $0 }, id: \.self) { gap in
                Text(gap).font(.ui(12)).foregroundStyle(Palette.copper).frame(minHeight: 16.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .part("archive-well")
    }

    // MARK: What is where

    private func rows(_ way: ScrollViewProxy) -> some View {
        let missing = Int((report?.files ?? 0) - (report?.verified ?? 0))
        // Files that stopped are in both accounts.
        let gaps = Int(report?.trouble ?? 0) + sources.sources.flatMap(\.gaps).filter { !$0.isStoppedFile }.count
        let unfinished = models.importer.lastImport.map { Int($0.pending + $0.unverified) + $0.problems.count } ?? 0
        // Files that have not left their card or source are in no count of the catalog.
        let queued = missing == 0 ? max(waiting, Int(report?.queued ?? 0)) : 0
        // With some of a card's photos in the catalog, those that were not read yet lack a copy too.
        let unarchived = max(missing, Int((report?.underway ?? 0) + (report?.trouble ?? 0)))
        return VStack(spacing: 0) {
            row(0, "Verified", ArchiveReport.verified(found: found), counted(Int(report?.verified ?? 0), "file"),
                "archive-verified", isOff: report?.verified ?? 0 == 0) {
                var view = LibraryView()
                view.filters.archive = .verified
                show(view)
            }
            row(1, "Not archived yet",
                "No verified copy on the archive" + (waiting > 0 ? ". \(waiting) \(waiting == 1 ? "waits" : "wait") at a source" : ""),
                queued > 0 ? "\(queued) waiting" : counted(unarchived, "file"),
                "show-missing", isOff: false) {
                // The place can always be opened. Files that only wait are not in it.
                if queued == 0 {
                    show(LibraryView(.section(.notArchived)))
                } else if waiting > 0 {
                    showCoverage(way)
                } else {
                    close()
                    models.navigator.open(.importing)
                }
            }
            row(2, "Needs attention", "Missing originals, and copies that stopped", counted(gaps, "gap"),
                "archive-attention", isOff: gaps == 0) { showCoverage(way) }
            row(3, "Unfinished import", "From the card, not copied or not read back", counted(unfinished, "file"),
                "archive-import", isOff: unfinished == 0) {
                close()
                models.navigator.open(.importing)
            }
            row(4, "Only on the drive", "No other location known", onlyHere.map { counted($0, "item") } ?? "…",
                "archive-only", isOff: onlyHere ?? 0 == 0) {
                var view = LibraryView()
                view.filters.archive = .onlyOnDrive
                show(view)
            }
            // Most drives have neither, and then nobody has to wonder what they are.
            if !moves.identical.isEmpty || !moves.staying.isEmpty || moves.inDuplicates > 0 {
                row(5, "Identical pictures", "More than one copy on the drive, or in the folder Duplicates",
                    counted(moves.movable.count, "file"), "archive-identical", isOff: false) { asking = .identical }
            }
            if !moves.undated.isEmpty || moves.finished.contains(where: { !$0.isAside }) {
                row(6, "Undated", "In the folder for photos without a date", counted(moves.undated.count, "photo"),
                    "archive-undated", isOff: false) { asking = .undated }
            }
            if let gone = report?.gone {
                row(7, "Deleted at source", gone.detail, gone.count, "archive-departed", isOff: false) {
                    // Files that nobody had read never became photos. Their source has their names.
                    if report?.departed == 0 { showCoverage(way) } else { show(LibraryView(.section(.departed))) }
                }
            }
        }
    }

    private func showCoverage(_ way: ScrollViewProxy) {
        asking = .archive(coverage: true)
        // It has to be there before it can be shown.
        Task { way.scrollTo("coverage", anchor: .top) }
    }

    private func show(_ view: LibraryView) {
        close()
        Task { await models.navigator.showFiles(of: view) }
    }

    private func row(_ index: Int, _ title: String, _ detail: String, _ count: String, _ part: String, isOff: Bool,
                     action: @escaping () -> Void) -> some View {
        Line(title: title, detail: detail) {
            Button(action: action) {
                Signed(count, .forward)
                    .font(.ui(13, .medium))
                    .foregroundStyle(Palette.quiet)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .frame(height: 33)
                    .contentShape(.rect)
            }
            .buttonStyle(Undimmed())
            .disabled(isOff)
            .opacity(isOff ? 0.4 : 1)
            .accessibilityLabel("\(title), \(count)")
            .part(part)
        }
        .part("archive-row-\(index)")
    }

    // MARK: The sources

    private func coverage(_ way: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                // What opens is below the edge of the window.
                if isOpen { asking = .archive(coverage: false) } else { showCoverage(way) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text("Source coverage").font(.ui(14, .semibold))
                    Spacer()
                }
                .frame(height: 19.6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Shown" : "Hidden")
            .part("coverage-toggle")
            .overlay(alignment: .trailing) {
                if isOpen && sources.isChecking {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking")
                } else if isOpen && !sources.sources.isEmpty {
                    QuietButton("Check now", .again) { Task { await sources.check() } }.part("check-now")
                }
            }
            if isOpen { accounts }
        }
    }

    @ViewBuilder private var accounts: some View {
        if let pause = sources.pause { remark(pause, Palette.copper).padding(.top, 10) }
        if let message = sources.message { remark(message, Palette.copper).padding(.top, 10) }
        if sources.sources.isEmpty { Words("No source is connected yet.").padding(.top, 10) }
        ForEach(Array(sources.sources.enumerated()), id: \.element.id) { index, source in
            Line(title: source.label, detail: "\(source.status()) · \(source.coverage)") {
                Text(counted(Int(source.files), "file")).font(.ui(13)).monospacedDigit()
            } more: {
                ForEach(source.limits, id: \.self) { remark($0, Palette.quiet) }
                ForEach(source.gaps, id: \.self) { remark($0.explanation, Palette.copper) }
                if source.canRetry {
                    Button("Try again") { Task { await sources.retry(source) } }
                        .buttonStyle(.folium)
                        .disabled(sources.isChecking)
                        .padding(.top, 6)
                }
            }
            .part("source-\(index)")
        }
        if let report, let scan = report.scan {
            Line(title: report.name, detail: report.scanned(isReading: models.importer.isReadingDrive) ?? "Folium has not seen all of this drive yet.") {
                Text(counted(Int(scan.media), "file")).font(.ui(13)).monospacedDigit()
            } more: {
                ForEach(report.remarks, id: \.self) { remark($0, Palette.quiet) }
            }
            .part("source-drive")
        }
        Words("The numbers may overlap. A verified copy on the drive does not prove that a library is complete, or that there is a second backup.")
            .padding(.top, 11)
    }

    private func remark(_ text: String, _ colour: Color) -> some View {
        Text(text).font(.ui(12)).foregroundStyle(colour).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: At the foot

    private var foot: some View {
        HStack(spacing: 9) {
            Spacer()
            Button {
                Task {
                    await library.scanArchive()
                    // What the scan found is read, can be missing in a source, or bring something back.
                    models.importer.startWork()
                }
            } label: {
                Signed(library.isScanning ? "Scanning…" : "Scan the archive", .drive)
            }
            .buttonStyle(.folium)
            .disabled(library.isScanning || report?.connected != true)
            .help("Looks for files that are new on the drive. Nothing on it changes.")
            .part("archive-scan")
            Button("Done", action: close).buttonStyle(.foliumPrimary).part("archive-done")
        }
    }
}

/// Answers what is odd about a drive. The words beside it say what that is.
struct GoOn: View {
    let model: ImportModel

    var body: some View {
        Button(model.waiting.answer) { model.goOn() }
            .buttonStyle(.folium)
            .help(model.waiting.answer == "Go on"
                ? "Folium writes to the drive again. It never changes a file that is there."
                : "Folium lists the drive again. It writes nothing before it sees your files.")
            .part("go-on")
    }
}

/// A line of a dialog: what it is about, a remark below, and something at its end.
struct Line<End: View, More: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let end: End
    @ViewBuilder let more: More

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.ui(13, .bold)).frame(height: 18.2)
                    Text(detail).font(.ui(12)).foregroundStyle(Palette.quiet).frame(minHeight: 16.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                end
            }
            .frame(minHeight: 38)
            more
        }
        .padding(.vertical, 13)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }
}

extension Line where More == EmptyView {
    init(title: String, detail: String, @ViewBuilder end: () -> End) {
        self.init(title: title, detail: detail, end: end) { EmptyView() }
    }
}
