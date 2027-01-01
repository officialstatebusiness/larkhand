import AppKit
import WebKit

/// Runs the hand tracking page (Web/) in a web view. The page is served from inside the app; it cannot reach
/// the internet, and camera pictures are never saved or sent.
@MainActor
final class WebTracker: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    let view: WKWebView
    var onMessage: ([String: Any]) -> Void = { _ in }
    private let root: URL
    private var config = ""

    init(root: URL) {
        self.root = root
        let setup = WKWebViewConfiguration()
        let relay = Relay()
        setup.setURLSchemeHandler(relay, forURLScheme: "kv")
        setup.userContentController.add(relay, name: "kv")
        setup.mediaTypesRequiringUserActionForPlayback = []
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), configuration: setup)
        super.init()
        relay.owner = self
        view.uiDelegate = self
        view.navigationDelegate = self
    }

    /// `eyes`: the learned eye numbers as JSON, when eye pointing is on.
    func start(reach: Double, face: Bool, extras: HandSwitches = HandSwitches(), eyes: String? = nil, check: Bool = false) {
        config = "{reach: \(reach), face: \(face), extras: \(extras.script), eyes: \(eyes ?? "null"), check: \(check)}"
        view.load(URLRequest(url: URL(string: "kv://app/tracker.html")!))
    }

    /// Ends the page, which releases the camera and the models.
    func stop() {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.setCameraCaptureState(.none, completionHandler: nil)
        view.loadHTMLString("", baseURL: nil)
    }

    /// One of the page's own functions, for the eye lesson.
    func run(_ script: String) { view.evaluateJavaScript(script + "; true") }

    func note(_ text: String) {
        view.callAsyncJavaScript("note(text)", arguments: ["text": text], in: nil, in: .page, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView.url?.scheme == "kv" else { return }
        webView.evaluateJavaScript("start(\(config)); true")
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(origin.protocol == "kv" && type == .camera ? .grant : .deny)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let m = message.body as? [String: Any] { onMessage(m) }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let types = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "wasm": "application/wasm"]
        let headers = [
            "Content-Type": types[file.pathExtension] ?? "application/octet-stream",
            "Content-Length": String(data.count),
            "Content-Security-Policy": "default-src 'none'; script-src kv: 'wasm-unsafe-eval'; worker-src kv:; connect-src kv:; style-src 'unsafe-inline'; media-src blob: mediastream:",
            "Access-Control-Allow-Origin": "*",
        ]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    /// The web view keeps a strong hold on its handlers; this keeps it from holding the tracker too.
    private final class Relay: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
        weak var owner: WebTracker?
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) { owner?.webView(webView, start: task) }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            owner?.userContentController(controller, didReceive: message)
        }
    }
}
