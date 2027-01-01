import Network
import WebKit
import XCTest
@testable import Larkhand

/// The tracking library has its own usage-log upload built in. These check that nothing from the tracking page can
/// reach anywhere, whatever it tries. Only this Mac is ever addressed; no camera.
@MainActor
final class NetworkBlockTests: XCTestCase {
    func testThePagePolicyRefusesEveryConnectionFromPageAndWorker() async throws {
        let web = try folder(["tracker.html": "<!doctype html><body><script src=\"page.js\"></script>",
                              "page.js": Self.pageScript, "probe.js": Self.workerScript])
        defer { try? FileManager.default.removeItem(at: web) }
        let ear = try await Listener()
        defer { ear.close() }

        // The same page with no policy at all: the probe must get through, or it proves nothing.
        let open = try await run(web, port: ear.port, guarded: false)
        XCTAssertEqual(open["done"] as? Bool, true)
        XCTAssertTrue(ear.heard.contains("/page-fetch"), "control heard \(ear.heard)")
        XCTAssertTrue(ear.heard.contains("/worker-fetch"), "control heard \(ear.heard)")

        ear.forget()
        let held = try await run(web, port: ear.port, guarded: true)
        XCTAssertEqual(held["done"] as? Bool, true)
        XCTAssertEqual(ear.heard, [], "got through the policy")
    }

    /// Needs the tracking models: TEST_RUNNER_LARKHAND_LIVE_PAGE=1
    func testTheRealLibraryOnlyTriesItsLogUploadThroughFetch() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LARKHAND_LIVE_PAGE"] == "1", "live page not asked for")
        let web = try folder(["tracker.html": "<!doctype html><body><script src=\"page.js\"></script>",
                              "page.js": Self.libraryPage, "probe.js": Self.libraryWorker])
        defer { try? FileManager.default.removeItem(at: web) }
        try FileManager.default.createSymbolicLink(at: web.appendingPathComponent("vendor"),
                                                   withDestinationURL: Self.web.appendingPathComponent("vendor"))
        let answer = try await run(web, port: 0, guarded: true, wait: 150)
        XCTAssertNil(answer["error"] as? String)
        let tried = answer["tried"] as? [String] ?? []
        print("The library tried: \(tried)")
        // It does try, so the policy above is what stops it. If a newer library stops trying, say so here.
        XCTAssertEqual(Set(tried), ["https://odml.pa.googleapis.com/v1/log"])
    }

    // MARK: Pages

    private static let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Web")

    private static let pageScript = """
    function start(cfg) {
      const to = 'http://127.0.0.1:' + cfg.reach + '/page-';
      const quiet = p => p.catch(() => {});
      quiet(fetch(to + 'fetch', { mode: 'no-cors' }));
      quiet(fetch(to + 'post', { method: 'POST', mode: 'no-cors', body: 'x', keepalive: true }));
      try { const x = new XMLHttpRequest(); x.open('GET', to + 'xhr'); x.send(); } catch (e) {}
      try { new WebSocket('ws://127.0.0.1:' + cfg.reach + '/page-socket'); } catch (e) {}
      try { navigator.sendBeacon(to + 'beacon', 'x'); } catch (e) {}
      new Image().src = to + 'image';
      const s = document.createElement('script'); s.src = to + 'script'; document.body.appendChild(s);
      const worker = new Worker('probe.js');
      worker.onmessage = () => setTimeout(() => window.webkit.messageHandlers.kv.postMessage({ done: true }), 1500);
      worker.postMessage(cfg.reach);
    }
    """

    private static let workerScript = """
    onmessage = e => {
      const to = 'http://127.0.0.1:' + e.data + '/worker-';
      const quiet = p => p.catch(() => {});
      quiet(fetch(to + 'fetch', { mode: 'no-cors' }));
      quiet(fetch(to + 'post', { method: 'POST', mode: 'no-cors', body: 'x', keepalive: true }));
      try { const x = new XMLHttpRequest(); x.open('GET', to + 'xhr'); x.send(); } catch (e) {}
      try { new WebSocket('ws://127.0.0.1:' + e.data + '/worker-socket'); } catch (e) {}
      setTimeout(() => { try { importScripts(to + 'script'); } catch (e) {} postMessage('tried'); }, 500);
    };
    """

    private static let libraryPage = """
    function start() {
      const worker = new Worker('probe.js');
      worker.onmessage = e => window.webkit.messageHandlers.kv.postMessage(e.data);
      worker.onerror = e => window.webkit.messageHandlers.kv.postMessage({ error: String(e.message) });
      worker.postMessage('go');
    }
    """

    /// The library's own connections are noted and never made.
    private static let libraryWorker = """
    const tried = [], real = self.fetch.bind(self);
    self.fetch = (what, how) => {
      const address = String(what && what.url || what);
      if (/^https?:/.test(address)) { tried.push(address); return Promise.reject(new Error('refused by the test')); }
      return real(what, how);
    };
    async function go() {
      const lib = await import('./vendor/mediapipe/vision_bundle.mjs');
      const files = await lib.FilesetResolver.forVisionTasks('./vendor/mediapipe/wasm');
      const hands = await lib.GestureRecognizer.createFromOptions(files, { runningMode: 'VIDEO', canvas: new OffscreenCanvas(1, 1),
        baseOptions: { modelAssetPath: './vendor/models/gesture_recognizer.task', delegate: 'CPU' } });
      const blank = new OffscreenCanvas(640, 480); blank.getContext('2d').fillRect(0, 0, 640, 480);
      hands.recognizeForVideo(blank.transferToImageBitmap(), performance.now());
      hands.close();                     /* closing is one of the two moments it uploads; the other is every minute */
      setTimeout(() => postMessage({ tried }), 1500);
    }
    onmessage = () => go().catch(e => postMessage({ error: String(e && e.message || e) }));
    """

    // MARK: Running

    private func folder(_ files: [String: String]) throws -> URL {
        let at = FileManager.default.temporaryDirectory.appendingPathComponent("kv-net-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: at.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return at
    }

    /// Guarded: served by the app's own tracker, with its policy. Not guarded: the same files with no policy.
    private func run(_ web: URL, port: UInt16, guarded: Bool, wait: TimeInterval = 40) async throws -> [String: Any] {
        let answered = expectation(description: "the page answered")
        var answer: [String: Any] = [:]
        var once = false
        let take: ([String: Any]) -> Void = { m in
            guard !once else { return }
            once = true
            answer = m
            answered.fulfill()
        }
        let tracker = guarded ? WebTracker(root: web) : nil
        let bare = guarded ? nil : Bare(root: web, onMessage: take)
        tracker?.onMessage = take
        let view = tracker?.view ?? bare!.view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        // `reach` is the one number the tracker passes through to the page; the probe reads it as the port.
        if let tracker { tracker.start(reach: Double(port), face: false) } else { bare!.start(port: port) }
        await fulfillment(of: [answered], timeout: wait)
        tracker?.stop()
        return answer
    }
}

/// A web view like the tracker's, serving the same files without any policy.
@MainActor
private final class Bare: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate {
    private(set) var view: WKWebView!
    private let root: URL
    private let onMessage: ([String: Any]) -> Void
    private var port: UInt16 = 0

    init(root: URL, onMessage: @escaping ([String: Any]) -> Void) {
        self.root = root
        self.onMessage = onMessage
        super.init()
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(self, forURLScheme: "kv")
        setup.userContentController.add(self, name: "kv")
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), configuration: setup)
        view.navigationDelegate = self
    }

    func start(port: UInt16) {
        self.port = port
        view.load(URLRequest(url: URL(string: "kv://app/tracker.html")!))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { webView.evaluateJavaScript("start({reach: \(port)}); true") }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let m = message.body as? [String: Any] { onMessage(m) }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        guard let data = try? Data(contentsOf: root.appendingPathComponent(url.path)) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        let type = url.pathExtension == "js" ? "text/javascript" : "text/html"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Listens on this Mac only and notes what reaches it.
private final class Listener: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "kv.test.listener")
    private var paths: Set<String> = []
    private(set) var port: UInt16 = 0

    var heard: Set<String> { queue.sync { paths } }
    func forget() { queue.sync { paths = [] } }

    init() async throws {
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: how)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                // A connection that says nothing still counts.
                let first = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ")
                self.paths.insert(first.map { $0.count > 1 ? String($0[1]) : "?" } ?? "?")
                let reply = "HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            let once = Once(ready)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled: once.go()
                default: break
                }
            }
            listener.start(queue: queue)
        }
        port = listener.port?.rawValue ?? 0
    }

    func close() { listener.cancel() }
}

/// Resumes a wait one time only. Used from the listener's own queue.
private final class Once: @unchecked Sendable {
    private var waiting: CheckedContinuation<Void, Never>?
    init(_ waiting: CheckedContinuation<Void, Never>) { self.waiting = waiting }
    func go() { waiting?.resume(); waiting = nil }
}
