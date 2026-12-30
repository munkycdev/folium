import ExtensionFoundation
import ExtensionKit
import FoliumLink
import SwiftUI
import WebKit

/// The part of the installed app that draws the map with relief (ADR 032). macOS runs it as a program of its own, which
/// cannot read a file of anybody. It shows one page, and that page asks nobody but Folium for anything.
@main
final class ReliefExtension: AppExtension {
    required init() {}

    /// `me.folium.app.relief` belongs to `me.folium.app`, which says that it has a place for this.
    @AppExtensionPoint.Bind var extensionPoint: AppExtensionPoint {
        AppExtensionPoint.Identifier(host: String((Bundle.main.bundleIdentifier ?? "").dropLast(".relief".count)), name: "map")
    }

    var configuration: AppExtensionSceneConfiguration {
        AppExtensionSceneConfiguration(PrimitiveAppExtensionScene(id: Relief.scene) { PageView() } onConnection: { connection in
            connection.exportedInterface = NSXPCInterface(with: ReliefPage.self)
            connection.exportedObject = Orders()
            connection.remoteObjectInterface = NSXPCInterface(with: ReliefDesk.self)
            connection.resume()
            let line = Line(connection)
            DispatchQueue.main.async { Page.shared.begin(line) }
            return true
        })
    }
}

/// The connection to Folium. macOS allows its use from any thread.
private final class Line: @unchecked Sendable {
    private let connection: NSXPCConnection
    init(_ connection: NSXPCConnection) { self.connection = connection }
    var desk: (any ReliefDesk)? { connection.remoteObjectProxy as? any ReliefDesk }

    /// For a question that must be answered, also when Folium is gone.
    func desk(orElse lost: @escaping @Sendable () -> Void) -> (any ReliefDesk)? {
        connection.remoteObjectProxyWithErrorHandler { _ in lost() } as? any ReliefDesk
    }
}

private final class Orders: NSObject, ReliefPage {
    func order(_ text: String) { DispatchQueue.main.async { Page.shared.order(text) } }
}

private struct PageView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Page.shared.place }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// The web view with the page, and what holds it.
@MainActor
private final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = Page()
    private static let scheme = "folium-map"
    /// WebKit asks for nothing that has another address than Folium's own.
    private static let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},"# +
        #"{"trigger":{"url-filter":"^folium-map:"},"action":{"type":"ignore-previous-rules"}},"# +
        #"{"trigger":{"url-filter":"^blob:folium-map:"},"action":{"type":"ignore-previous-rules"}}]"#
    /// Neither these rules nor those of the page hold these. They are gone before the page begins.
    private static let gone = "for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'WebTransport', 'WebSocket', 'EventSource']) delete window[name];"

    let place = NSView()
    private var web: WKWebView?
    private var line: Line?
    private let files = Files()
    /// How often macOS has ended the program behind the page.
    private var ends = 0

    /// The page comes once Folium is there and the rules are in force, and never before.
    func begin(_ line: Line) {
        self.line = line
        files.line = line
        guard web == nil else { return load() }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "own", encodedContentRuleList: Self.rules) { rules, _ in
            guard let rules, self.web == nil else { return self.tell(#"{"kind":"failed"}"#) }
            let settings = WKWebViewConfiguration()
            settings.websiteDataStore = .nonPersistent()
            settings.setURLSchemeHandler(self.files, forURLScheme: Self.scheme)
            settings.userContentController.add(rules)
            settings.userContentController.add(self, name: "folium")
            settings.userContentController.addUserScript(WKUserScript(source: Self.gone, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            settings.preferences.javaScriptCanOpenWindowsAutomatically = false
            let web = WKWebView(frame: self.place.bounds, configuration: settings)
            web.autoresizingMask = [.width, .height]
            web.navigationDelegate = self
            web.allowsLinkPreview = false
            self.place.addSubview(web)
            self.web = web
            self.load()
        }
    }

    private func load() {
        if let page = URL(string: Self.scheme + "://page/") { web?.load(URLRequest(url: page)) }
    }

    func order(_ text: String) {
        web?.callAsyncJavaScript("window.folium(text)", arguments: ["text": text], in: nil, in: .page) { _ in }
    }

    private func tell(_ text: String) { line?.desk?.said(text) }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let text = message.body as? String { tell(text) }
    }

    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == Self.scheme + "://page/" ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        ends += 1
        // Once can happen. Folium says where the map was when the page is there again.
        ends < 3 ? load() : tell(#"{"kind":"failed"}"#)
    }
}

/// Answers every address of the page: with its own few files, or with what Folium has for it.
private final class Files: NSObject, WKURLSchemeHandler {
    private static let own = ["": ("page", "html", "text/html"), "page.css": ("page", "css", "text/css"), "page.mjs": ("page", "mjs", "text/javascript"),
                              "maplibre-gl.mjs": ("maplibre-gl", "mjs", "text/javascript"), "maplibre-gl-worker.mjs": ("maplibre-gl-worker", "mjs", "text/javascript")]
    /// The same for every answer, also for that of the worker.
    private static let policy = "default-src 'none'; script-src folium-map:; worker-src folium-map: blob:; connect-src folium-map:; img-src folium-map: blob: data:; " +
        "style-src folium-map:; form-action 'none'; base-uri 'none'; frame-src 'none'; object-src 'none'"

    var line: Line?
    /// What the page waits for. A question that it has taken back must get no answer.
    private var waiting: [ObjectIdentifier: Int] = [:]
    private var count = 0

    func webView(_ web: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let path = url.path(percentEncoded: false).dropPrefix("/") else { return task.didFailWithError(URLError(.badURL)) }
        if let (name, kind, type) = Self.own[path] {
            let data = Bundle.main.url(forResource: name, withExtension: kind).flatMap { try? Data(contentsOf: $0) }
            return answer(task, url, data, type)
        }
        guard let name = path.dropPrefix("data/") else { return answer(task, url, nil, "text/plain") }
        count += 1
        let (number, key, asked) = (count, ObjectIdentifier(task), Asked(task: task))
        waiting[key] = number
        let give: @Sendable (Data?, Int) -> Void = { data, problem in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.waiting[key] == number else { return }
                    self.waiting[key] = nil
                    self.answer(asked.task, url, problem == 0 ? data : nil, "application/octet-stream")
                }
            }
        }
        guard let desk = line?.desk(orElse: { give(nil, 1) }) else { return give(nil, 1) }
        desk.piece(name, number: number, give)
    }

    func webView(_ web: WKWebView, stop task: any WKURLSchemeTask) {
        if let number = waiting.removeValue(forKey: ObjectIdentifier(task)) { line?.desk?.drop(number) }
    }

    private struct Asked: @unchecked Sendable { let task: any WKURLSchemeTask }

    private func answer(_ task: any WKURLSchemeTask, _ url: URL, _ data: Data?, _ type: String) {
        let head = ["Content-Type": type, "Content-Security-Policy": Self.policy, "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"]
        guard let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: head) else { return }
        task.didReceive(response)
        task.didReceive(data ?? Data())
        task.didFinish()
    }
}

extension StringProtocol {
    /// What follows these letters, or nil if it does not begin with them.
    fileprivate func dropPrefix(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
