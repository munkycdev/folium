import AppKit
final class D: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ n: Notification) {
    NSApp.setActivationPolicy(.regular); NSApp.activate()
    let w = NSWindow(contentRect: .init(x: 200, y: 200, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
    w.makeKeyAndOrderFront(nil)
    let kind = CommandLine.arguments.last!
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      let t = Date(); func note(_ s: String) { print(kind, String(format: "%.1f", Date().timeIntervalSince(t)), s); fflush(stdout) }
      let p = NSOpenPanel(); note("made")
      p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Export"
      p.directoryURL = URL(filePath: NSHomeDirectory() + "/Pictures/Prints")
      p.beginSheetModal(for: w) { r in note("answer \(r.rawValue) \(p.url?.path ?? "-")"); exit(0) }
      note("begun")
      DispatchQueue.main.asyncAfter(deadline: .now() + 6) { note("sheet \(w.attachedSheet.map { "\($0.frame) \($0.isVisible)" } ?? "none")") }
    }
  }
}
MainActor.assumeIsolated { let d = D(); NSApplication.shared.delegate = d; withExtendedLifetime(d) { NSApp.run() } }
