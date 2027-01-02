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
        Words("A new JPEG in full size that looks exactly like this version. \(model.saves ? "You choose where it goes, and nothing there is replaced." : "No file in the folder is replaced.")").padding(.top, 11)
        VStack(alignment: .leading, spacing: 5) {
            Text(model.plan?.fileName ?? " ").foregroundStyle(Palette.ivory).lineLimit(2).truncationMode(.middle).part("export-name")
            Text(size).font(.ui(12)).foregroundStyle(Palette.quiet).part("export-size")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(Palette.well, in: .rect(cornerRadius: 7))
        .padding(.top, 15)
        Words("The file says what Folium knows of camera, lens, exposure and time. It does not say where the photo was taken.", size: 12).padding(.top, 13)
        if let order = model.order {
            Words(about(order)).padding(.top, 13).part("export-order")
        }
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
            if model.order != nil {
                Button("Don't export", action: model.takeBack).buttonStyle(.folium).disabled(model.state == .writing).part("export-take-back")
            }
            Button(action: go) { Signed(action, .share) }
                .buttonStyle(.foliumPrimary)
                .disabled(!canGo || isPicking)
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

    private func about(_ order: WaitingExport) -> String {
        guard let folder = order.folder else {
            if let begun = order.begun {
                return "Folium began to save \(begun) for this version and doesn't know how that ended. Look for it first, then export again or take it back."
            }
            return order.isPaused ? "This export has stopped. It may have been saved before. Look for it first, then export again or take it back."
                : [.ready, .writing].contains(model.state) ? "This version is ready to export."
                : "This version waits for its picture. Folium says when it is ready, once \(model.condition), and you choose then where it goes."
        }
        return order.isPaused
            ? "An export of this version to \(folder) has stopped. Look into that folder first, then export again or take it back."
            : model.hasFailed ? "This version goes to \(folder), which did not work so far. Folium tries again at its next start, or now if you export it here."
            : "This version goes to \(folder) by itself when \(model.condition)."
    }

    private var trouble: String? {
        switch model.state {
        case .away: model.trouble ?? (model.order != nil ? nil : model.saves
            ? "The picture of this version is not finished, and that needs the original, which is away. Folium can finish it once \(model.condition), and tell you then."
            : "The picture of this version is not finished, and that needs the original. Connect the archive drive, or choose a folder now and Folium exports it later.")
        case .impossible(let why): "This version cannot be exported. \(why)"
        default: model.trouble
        }
    }

    private var action: String {
        switch model.state {
        case .writing: model.isPlacing ? "Choosing…" : "Exporting…"
        case .away where model.order == nil: model.saves ? "Tell me when it is ready" : "Export when it is back…"
        default: model.saves ? "Choose where…" : model.order == nil ? "Choose folder…" : "Export now"
        }
    }

    private var canGo: Bool { model.state == .ready && !model.isSaving || model.state == .away && model.order == nil }

    private func go() {
        if model.saves {
            if model.state == .away { model.saveLater(version) } else { model.save(version, startingAt: last) { last = $0 } }
        } else if model.order == nil {
            pick()
        } else {
            model.exportNow()
        }
    }

    private func pick() {
        isPicking = true
        Task {
            defer { isPicking = false }
            switch await ExportFolder.pick(startingAt: last, for: model.plan?.fileName ?? "") {
            case .folder(let folder):
                last = folder
                model.send(version, to: folder)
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
