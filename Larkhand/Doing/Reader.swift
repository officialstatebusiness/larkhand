import AppKit
import Carbon.HIToolbox

/// Reads things on screen: the selected text, and notifications that are showing.
@MainActor
enum Reader {
    /// Selected text in the front app. Asks Accessibility first; if the app doesn't share it,
    /// copies with ⌘C and puts the clipboard back exactly as it was.
    static func selectedText(in app: NSRunningApplication?) async throws -> String {
        if let focused = AXNode.systemWide.focusedElement,
           let s = focused.string(kAXSelectedTextAttribute), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s
        }
        guard let app else { throw LarkhandError.notFound("Nothing is selected.") }
        app.activate()
        try await Task.sleep(nanoseconds: 120_000_000)
        let board = NSPasteboard.general
        let saved = ClipboardSnapshot(board)
        let before = board.changeCount
        try Keyboard.press(KeyCombo.make(kVK_ANSI_C, .maskCommand, "copy"))
        var text: String?
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if board.changeCount != before { text = board.string(forType: .string); break }
        }
        saved.restore(to: board)
        guard let t = text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LarkhandError.notFound("Nothing is selected. Select some text first, then ask me to read it.")
        }
        return t
    }

    /// The readable text of the page in front: the web content area in browsers, or the window's text otherwise.
    /// Read straight from the screen through Accessibility; nothing is fetched from the internet.
    static func pageText(in app: NSRunningApplication) async throws -> String {
        let pid = app.processIdentifier
        let id = app.bundleIdentifier ?? ""
        // Chromium-based browsers build their accessibility tree only when asked to (public AX attribute).
        if ["chrome", "chromium", "brave", "edgemac", "vivaldi", "opera", "arc"].contains(where: { id.lowercased().contains($0) }) {
            AXNode.application(pid).set("AXManualAccessibility", kCFBooleanTrue)
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        let text = await Task.detached(priority: .userInitiated) { PageText.collect(pid: pid) }.value
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 200 || (trimmed.count > 20 && browserTabURL(of: app) == nil) else {
            // Some browsers keep page text away from Accessibility. Ask the browser for the tab's address
            // instead (Apple Events), and fetch it — online, so only with permission.
            if let url = browserTabURL(of: app) { throw PageNeedsFetch(url: url) }
            throw LarkhandError.notFound("I couldn't find readable text in \(app.localizedName ?? "that window"). Select the text and say “read this” instead.")
        }
        return trimmed
    }

    struct PageNeedsFetch: Error { let url: URL }

    /// The address of the front tab in common browsers, through their own scripting support (Apple Events).
    static func browserTabURL(of app: NSRunningApplication) -> URL? {
        guard let id = app.bundleIdentifier else { return nil }
        let script: String
        switch id {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            script = "tell application id \"\(id)\" to return URL of front document"
        case "com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "company.thebrowser.Browser":
            script = "tell application id \"\(id)\" to return URL of active tab of front window"
        default:
            return nil
        }
        guard let result = try? Script.run(script, app: app.localizedName ?? "the browser"),
              let s = result.stringValue, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// Text of notification banners or the open Notification Center.
    static func visibleNotifications() throws -> [String] {
        guard let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else {
            throw LarkhandError.cannotDo("Notification Center isn't running.")
        }
        let root = AXNode.application(center.processIdentifier)
        var groups: [String] = []
        var queue = root.windows.map { ($0, 0) }
        var head = 0
        while head < queue.count && head < 3000 {
            let (node, depth) = queue[head]
            head += 1
            // Each notification is a group whose description/children hold app, title and body.
            if node.role == "AXGroup" || node.subrole == "AXNotificationCenterBanner" || node.subrole == "AXNotificationCenterAlert" {
                let texts = node.children.compactMap { c -> String? in
                    c.role == kAXStaticTextRole as String ? c.textValue : nil
                }
                if texts.count >= 2 {
                    let line = texts.joined(separator: ". ")
                    if !groups.contains(line) { groups.append(line) }
                    continue
                }
                if let d = node.detail, d.count > 12, node.subrole.contains("Notification"), !groups.contains(d) {
                    groups.append(d)
                    continue
                }
            }
            if depth < 25 { queue += node.children.map { ($0, depth + 1) } }
        }
        return groups
    }
}

/// An exact copy of everything on the clipboard, so borrowing it for ⌘C leaves no trace.
struct ClipboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(_ board: NSPasteboard) {
        items = (board.pasteboardItems ?? []).map { item in
            var copy: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let d = item.data(forType: t) { copy[t] = d } }
            return copy
        }
    }

    func restore(to board: NSPasteboard) {
        board.clearContents()
        let rebuilt = items.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (t, d) in entry { item.setData(d, forType: t) }
            return item
        }
        if !rebuilt.isEmpty { board.writeObjects(rebuilt) }
    }
}

/// Walks a window in reading order and gathers its text, preferring the web content area.
enum PageText {
    static func collect(pid: pid_t, limit: TimeInterval = 4) -> String {
        let root = AXNode.application(pid, timeout: 0.5)
        guard let window = root.focusedWindow ?? root.mainWindow ?? root.windows.first else { return "" }
        let deadline = Date().addingTimeInterval(limit)
        let start = findWebArea(window, deadline: deadline) ?? window
        var parts: [String] = []
        var total = 0
        func walk(_ n: AXNode, _ depth: Int) {
            guard depth < 60, total < 40_000, Date() < deadline else { return }
            let a = n.batch([kAXRoleAttribute as String, kAXValueAttribute as String, kAXChildrenAttribute as String]) ?? [:]
            let role = a[kAXRoleAttribute as String] as? String ?? ""
            if role == "AXStaticText", let v = a[kAXValueAttribute as String] as? String {
                let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { parts.append(t); total += t.count }
                return
            }
            if role == "AXTextArea", let v = a[kAXValueAttribute as String] as? String, !v.isEmpty {
                parts.append(v); total += v.count
                return
            }
            if ["AXButton", "AXMenuBar", "AXToolbar", "AXScrollBar", "AXTabGroup", "AXMenuButton", "AXPopUpButton"].contains(role) { return }
            let kids = (a[kAXChildrenAttribute as String] as? [AnyObject])?.compactMap { item -> AXNode? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? AXNode(item as! AXUIElement) : nil
            } ?? []
            for k in kids { walk(k, depth + 1) }
            if ["AXGroup", "AXHeading", "AXList", "AXRow"].contains(role) { parts.append("\n") }
        }
        walk(start, 0)
        // Join, keeping paragraph breaks but not runs of them.
        var out = ""
        for p in parts {
            if p == "\n" { if !out.hasSuffix("\n") { out += "\n" } }
            else { out += (out.isEmpty || out.hasSuffix("\n") ? "" : " ") + p }
        }
        return out
    }

    private static func findWebArea(_ start: AXNode, deadline: Date) -> AXNode? {
        var queue = [start]
        var head = 0
        while head < queue.count && head < 3000 && Date() < deadline {
            let n = queue[head]; head += 1
            let a = n.batch([kAXRoleAttribute as String, kAXChildrenAttribute as String]) ?? [:]
            if a[kAXRoleAttribute as String] as? String == "AXWebArea" { return n }
            queue += (a[kAXChildrenAttribute as String] as? [AnyObject])?.compactMap { item -> AXNode? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? AXNode(item as! AXUIElement) : nil
            } ?? []
        }
        return nil
    }
}
