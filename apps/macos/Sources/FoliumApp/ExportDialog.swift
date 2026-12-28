import AppKit
import FoliumKit
import SwiftUI

/// Makes a new file of one version, in a folder that is picked in the window of macOS (ADR 026).
struct ExportDialog: View {
    let model: ExportModel
    let version: PhotoEdit
    let close: () -> Void
    @AppStorage("export folder") private var last = ""
    @State private var isPicking = false

    var body: some View {
        DialogHead(eyebrow: "New file", title: "Export \(version.name ?? "version")", close: close)
        Words("A new JPEG in full size that looks exactly like this version. No file in the folder is replaced.").padding(.top, 11)
        VStack(alignment: .leading, spacing: 5) {
            Text(model.plan?.fileName ?? " ").foregroundStyle(Palette.ivory).lineLimit(2).truncationMode(.middle).part("export-name")
            Text(size).font(.ui(12)).foregroundStyle(Palette.quiet).part("export-size")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .padding(.top, 15)
        Words("The file says what Folium knows of camera, lens, exposure and time. It does not say where the photo was taken.", size: 12).padding(.top, 13)
        if let trouble {
            Text(trouble)
                .foregroundStyle(Palette.copper)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .part("export-trouble")
                .padding(.top, 15)
        }
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel", action: close).buttonStyle(.folium).part("export-cancel")
            Button(action: pick) { Signed(model.state == .writing ? "Exporting…" : "Choose folder…", .share) }
                .buttonStyle(.foliumPrimary)
                .disabled(model.state != .ready || isPicking)
                .part("dialog-done")
        }
        .padding(.top, 26)
        .onAppear { model.open(version) }
        .onDisappear { model.close() }
        // It closes itself once the file is there.
        .onChange(of: model.state) { if model.state == .closed { close() } }
    }

    private var size: String {
        switch model.state {
        case .ready, .writing:
            guard let plan = model.plan else { return "" }
            return "\(plan.width.formatted()) × \(plan.height.formatted()) pixels · \(Int64(plan.size).formatted(.byteCount(style: .file)))"
        case .finishing: return "Folium finishes the picture first. This takes some seconds."
        case .away, .impossible, .closed: return "Not finished yet"
        }
    }

    private var trouble: String? {
        switch model.state {
        case .away: "The picture of this version is not finished, and that needs the original. Connect the archive drive, and Folium goes on by itself."
        case .impossible(let why): "This version cannot be exported. \(why)"
        default: model.trouble
        }
    }

    private func pick() {
        isPicking = true
        Task {
            defer { isPicking = false }
            switch await ExportFolder.pick(startingAt: last, for: model.plan?.fileName ?? "") {
            case .folder(let folder):
                last = folder
                model.export(version, to: folder)
            case .noWindow: model.hasNoFolderWindow()
            case .cancelled: break
            }
        }
    }
}

/// The folder for an export. Folium itself never looks around for one.
@MainActor
enum ExportFolder {
    enum Picked { case folder(String), cancelled, noWindow }

    /// While somebody checks the app, this one is picked. It exists only in memory.
    static let simulated = "/Users/you/Pictures/Prints"

    /// The window of macOS hangs on that of Folium, so that nothing else can be done until it is answered.
    /// A program of macOS draws it. If that one does not answer, the window never comes, and nobody is told.
    static func pick(startingAt last: String, for file: String) async -> Picked {
        if Acceptance.requested != nil || Showcase.requested != nil { return .folder(simulated) }
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        (panel.prompt, panel.message) = ("Export", "Choose a folder on this Mac for \(file).")
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        panel.directoryURL = last.isEmpty ? pictures : URL(filePath: last)
        guard let window = NSApp.mainWindow else { return .noWindow }
        return await withCheckedContinuation { answer in
            var isOpen = true
            func end(_ picked: Picked) {
                if isOpen { answer.resume(returning: picked) }
                isOpen = false
            }
            panel.beginSheetModal(for: window) { end($0 == .OK ? panel.url.map { .folder($0.path) } ?? .cancelled : .cancelled) }
            if window.attachedSheet == nil { end(.noWindow) }
        }
    }
}
