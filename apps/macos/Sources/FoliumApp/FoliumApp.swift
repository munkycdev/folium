import FoliumKit
import SwiftUI

@main
struct FoliumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: ImportModel

    init() {
        do {
            // The engine has no other constructor. This build cannot open real media.
            let model = ImportModel(folium: try Folium.synthetic(catalogPath: nil), paceMilliseconds: 4)
            model.folium.simulateArchive(volume: "field")
            _model = State(initialValue: model)
        } catch {
            fatalError("The synthetic catalog could not be created: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        Window("Folium", id: "main") {
            ImportScreen(model: model)
                .frame(minWidth: 820, minHeight: 520)
                .preferredColorScheme(.dark)
                .task { await Showcase.requested?.play(on: model) }
        }
        .defaultSize(width: 960, height: 600)
        .commands { ImportCommands(model: model) }
    }
}

/// A Swift package has no bundle, so the app has to ask to be a regular one.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// The same commands as the buttons, for the menu bar and the keyboard.
struct ImportCommands: Commands {
    let model: ImportModel

    var body: some Commands {
        CommandMenu("Import") {
            Button("Import New") { model.importNew() }
                .keyboardShortcut("i")
                .disabled(!model.canDecide)
            Button("Choose Items…") { model.chooseItems() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!model.canDecide)
            Button("Resume Import") { model.resumeImport() }
                .keyboardShortcut("r")
                .disabled(!model.canDecide || (model.card?.resumable ?? 0) == 0)
            Divider()
            Button("Stop Import") { model.leaveAlone() }
                .keyboardShortcut(".")
                .disabled(model.card?.standing != .approved)
        }
    }
}

/// Opens the app in a given state, so a screen can be checked repeatably.
/// Use `--show asking`, `importing`, `picker`, `wrong-drive`, `needs-card`,
/// `resume`, `problem` or `finished`.
enum Showcase: String {
    case asking, importing, picker, finished, resume, problem
    case wrongDrive = "wrong-drive"
    case needsCard = "needs-card"

    static var requested: Showcase? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--show"), flag + 1 < arguments.count else { return nil }
        return Showcase(rawValue: arguments[flag + 1])
    }

    @MainActor
    func play(on model: ImportModel) async {
        let known = (1...6).flatMap { ["DSCF000\($0).RAF", "DSCF000\($0).JPG"] }
        try? model.folium.simulateAlreadyArchived(names: known)
        if self == .wrongDrive { model.simulateArchive("other") }
        if self == .problem { model.folium.simulateCorruptReadBack(corrupt: true) }
        model.simulateCardInserted()
        await model.settle()
        switch self {
        case .asking: break
        case .importing, .wrongDrive: model.importNew()
        case .finished:
            model.importNew()
            await model.settle()
        case .picker: model.chooseItems()
        case .problem:
            model.chooseItems()
            model.selection = ["DSCF0007.RAF", "DSCF0007.JPG"]
            model.importSelected()
        case .needsCard, .resume:
            model.importNew()
            while (model.lastImport?.verified ?? 0) < 200 {
                try? await Task.sleep(for: .milliseconds(20))
                model.refresh()
            }
            model.simulateCardRemoved()
            if self == .resume { model.simulateCardInserted() }
        }
    }
}
