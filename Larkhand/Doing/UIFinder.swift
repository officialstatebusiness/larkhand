import AppKit
import ApplicationServices

/// Finds on-screen controls by what a person calls them, by walking an app's Accessibility tree.
enum UIFinder {
    struct Hit {
        let node: AXNode
        let label: String
        let role: String
        let score: Double
        let frame: CGRect?
        let inMenu: Bool
    }

    /// Roles people click or type into.
    private static let pressableRoles: Set<String> = [
        "AXButton", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXLink", "AXPopUpButton",
        "AXMenuButton", "AXDisclosureTriangle", "AXTab", "AXCell", "AXRow", "AXSegment", "AXToolbarButton",
        "AXComboBox", "AXTextField", "AXTextArea", "AXSearchField", "AXSlider", "AXIncrementor", "AXDockItem",
    ]

    /// Words in a control's label that mean pressing it sends, deletes or spends something.
    static let riskyWords: [String] = [
        "send", "delete", "remove", "erase", "trash", "empty", "buy", "purchase", "pay", "order", "checkout",
        "check out", "subscribe", "unsubscribe", "post", "publish", "submit", "transfer", "confirm", "sign out",
        "log out", "logout", "reset", "uninstall", "discard", "don't save", "replace", "overwrite", "share",
    ]

    static func isRisky(_ label: String) -> Bool {
        let l = " " + Wording.simplify(label) + " "
        return riskyWords.contains { l.contains(" " + $0 + " ") }
    }

    enum Failure: Error { case notResponding, timedOut }

    /// What one element looks like, read in a single round trip.
    private static let scanAttributes = [
        kAXRoleAttribute as String, kAXTitleAttribute as String, kAXDescriptionAttribute as String,
        kAXValueAttribute as String, "AXPlaceholderValue", kAXHelpAttribute as String, kAXChildrenAttribute as String,
    ]

    /// Looks through the app's focused window first, then its other windows, then its menus.
    /// `ordinal` picks the n-th match in reading order (1-based, -1 = last).
    /// Safe to call off the main thread. Gives up after `limit` seconds.
    static func find(_ spoken: String, pid: pid_t, ordinal: Int? = nil, includeMenus: Bool = true,
                     limit: TimeInterval = 3) -> Result<Hit?, Failure> {
        let root = AXNode.application(pid, timeout: 0.5)
        let deadline = Date().addingTimeInterval(limit)
        // One cheap question first: an app that can't answer it won't answer thousands.
        guard let top = root.batch([kAXFocusedWindowAttribute as String, kAXWindowsAttribute as String,
                                    kAXChildrenAttribute as String, kAXMenuBarAttribute as String]) else {
            return .failure(.notResponding)
        }
        func asNode(_ v: CFTypeRef?) -> AXNode? {
            guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            return AXNode(v as! AXUIElement)
        }
        func asNodes(_ v: CFTypeRef?) -> [AXNode] {
            (v as? [AnyObject])?.compactMap { asNode($0) } ?? []
        }
        var areas: [AXNode] = []
        if let f = asNode(top[kAXFocusedWindowAttribute as String]) { areas.append(f) }
        for w in asNodes(top[kAXWindowsAttribute as String]) where !areas.contains(w) { areas.append(w) }
        let bar = asNode(top[kAXMenuBarAttribute as String])
        // Sheets, popovers and the app's own floating panels hang off the app element too.
        for child in asNodes(top[kAXChildrenAttribute as String]) where child != bar && !areas.contains(child) {
            areas.append(child)
        }

        var hits: [Hit] = []
        var ranOut = false
        for area in areas {
            let (found, late) = scan(area, for: spoken, inMenu: false, budget: 4000, deadline: deadline)
            hits += found
            if late { ranOut = true; break }
            if hits.contains(where: { $0.score >= 0.97 }) && ordinal == nil { break }
        }
        if includeMenus && !ranOut && (hits.map(\.score).max() ?? 0) < 0.9, let bar {
            let (found, late) = scan(bar, for: spoken, inMenu: true, budget: 2500, deadline: deadline)
            hits += found
            ranOut = late
        }
        guard let best = hits.map(\.score).max(), best >= 0.66 else {
            return ranOut ? .failure(.timedOut) : .success(nil)
        }
        // Everything about as good as the best, in reading order (top to bottom, left to right).
        let finalists = hits.filter { $0.score >= best - 0.04 }.sorted { a, b in
            if a.inMenu != b.inMenu { return !a.inMenu }
            guard let fa = a.frame, let fb = b.frame else { return a.score > b.score }
            if abs(fa.minY - fb.minY) > 8 { return fa.minY < fb.minY }
            return fa.minX < fb.minX
        }
        if let n = ordinal {
            if n == -1 { return .success(finalists.last) }
            return .success(n - 1 < finalists.count ? finalists[n - 1] : nil)
        }
        return .success(finalists.sorted { $0.score > $1.score }.first)
    }

    /// Names of the things you can click or type into in the app's front window, top to bottom.
    /// Nil when the app has no window open.
    static func listControls(pid: pid_t, limit: Int = 30) -> [String]? {
        let root = AXNode.application(pid, timeout: 0.5)
        guard let window = root.focusedWindow ?? root.mainWindow ?? root.windows.first else { return nil }
        let deadline = Date().addingTimeInterval(2.5)
        var queue = [window]
        var head = 0
        var found: [(String, CGRect)] = []
        var seen = Set<String>()
        while head < queue.count && head < 4000 && Date() < deadline && found.count < limit * 2 {
            let n = queue[head]; head += 1
            guard let a = n.batch(scanAttributes) else { continue }
            let role = text(a[kAXRoleAttribute as String]) ?? ""
            if pressableRoles.contains(role), !["AXRow", "AXCell"].contains(role) {
                let label = text(a[kAXTitleAttribute as String]) ?? text(a[kAXDescriptionAttribute as String])
                    ?? text(a["AXPlaceholderValue"]) ?? ""
                if !label.isEmpty, label.count < 40, seen.insert(label.lowercased()).inserted {
                    let kind: String
                    switch role {
                    case "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox": kind = " (text box)"
                    case "AXCheckBox": kind = " (checkbox)"
                    case "AXLink": kind = " (link)"
                    case "AXTab", "AXRadioButton": kind = " (tab)"
                    case "AXPopUpButton", "AXMenuButton": kind = " (menu)"
                    default: kind = ""
                    }
                    found.append((label + kind, n.frame ?? .zero))
                }
            }
            queue += (a[kAXChildrenAttribute as String] as? [AnyObject])?.compactMap { item -> AXNode? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? AXNode(item as! AXUIElement) : nil
            } ?? []
        }
        return found.sorted { abs($0.1.minY - $1.1.minY) > 8 ? $0.1.minY < $1.1.minY : $0.1.minX < $1.1.minX }
            .prefix(limit).map(\.0)
    }

    private static func text(_ v: CFTypeRef?) -> String? {
        if let s = v as? String, !s.isEmpty { return s }
        if let a = v as? NSAttributedString, !a.string.isEmpty { return a.string }
        return nil
    }

    private static func scan(_ start: AXNode, for spoken: String, inMenu: Bool, budget: Int,
                             deadline: Date) -> (hits: [Hit], late: Bool) {
        var queue: [(AXNode, Int)] = [(start, 0)]
        var head = 0
        var hits: [Hit] = []
        while head < queue.count && head < budget {
            if head % 25 == 0 && Date() > deadline { return (hits, true) }
            let (node, depth) = queue[head]
            head += 1
            guard let a = node.batch(scanAttributes) else { continue }
            let role = text(a[kAXRoleAttribute as String]) ?? ""
            let children = (a[kAXChildrenAttribute as String] as? [AnyObject])?.compactMap { item -> AXNode? in
                CFGetTypeID(item) == AXUIElementGetTypeID() ? AXNode(item as! AXUIElement) : nil
            } ?? []
            let valueText = ["AXStaticText", "AXButton", "AXMenuItem", "AXLink", "AXCell"].contains(role) ? text(a[kAXValueAttribute as String]) : nil
            var label = text(a[kAXTitleAttribute as String]) ?? text(a[kAXDescriptionAttribute as String]) ?? valueText
                ?? text(a["AXPlaceholderValue"]) ?? text(a[kAXHelpAttribute as String]) ?? ""
            let likelyPressable = pressableRoles.contains(role)
            if label.isEmpty && likelyPressable {
                // Web buttons and links often keep their words in a child text element.
                for child in children.prefix(3) {
                    if let t = child.textValue ?? child.title ?? child.detail { label = t; break }
                }
            }
            if !label.isEmpty, ["AXGroup", "AXStaticText", "AXImage", "AXCell"].contains(role) || likelyPressable {
                let score = Wording.fit(spoken: spoken, name: label)
                // Only ask for the action list (another round trip) when the words already match.
                if score >= 0.6, likelyPressable || node.actions.contains(kAXPressAction as String) {
                    hits.append(Hit(node: node, label: label, role: role, score: score, frame: node.frame, inMenu: inMenu))
                }
            }
            if depth < 30 { for child in children { queue.append((child, depth + 1)) } }
        }
        return (hits, false)
    }

    /// Presses a control the way a person would: Accessibility press first, a real mouse click as backup.
    static func press(_ hit: Hit) -> Bool {
        let n = hit.node
        let actions = n.actions
        if ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(hit.role) {
            if n.set(kAXFocusedAttribute, kCFBooleanTrue) { return true }
        }
        for a in [kAXPressAction as String, "AXConfirm", "AXPick", "AXOpen"] where actions.contains(a) {
            if n.perform(a) { return true }
        }
        if let f = hit.frame, f.width > 0, f.height > 0 {
            return Pointer.click(at: CGPoint(x: f.midX, y: f.midY))
        }
        return false
    }
}

/// Real mouse clicks, used only when an element can't be pressed through Accessibility.
enum Pointer {
    static func click(at p: CGPoint) -> Bool {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left) else { return false }
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        down.post(tap: .cghidEventTap)
        usleep(40_000)
        up.post(tap: .cghidEventTap)
        return true
    }
}

/// Walks the menu bar: "File > Save As…", "View > Show Sidebar".
enum MenuWalker {
    /// Opens menu `menuName` and chooses `itemPath` (one or more names, for submenus).
    static func choose(menu menuName: String, path itemPath: [String], in app: NSRunningApplication) -> Result<String, LarkhandError> {
        let root = AXNode.application(app.processIdentifier)
        guard let bar = root.menuBar else { return .failure(.notFound("\(app.localizedName ?? "That app") has no menu bar I can read.")) }
        let tops = bar.children
        guard let top = best(menuName, among: tops) else {
            let names = tops.compactMap(\.title).filter { $0 != "Apple" }.prefix(8).joined(separator: ", ")
            return .failure(.notFound("There's no \"\(menuName)\" menu. The menus are: \(names)."))
        }
        var current = top
        var chosen: [String] = [top.title ?? menuName]
        for name in itemPath {
            guard let menu = current.children.first(where: { $0.role == "AXMenu" }) else {
                return .failure(.notFound("\"\(chosen.last ?? "")\" doesn't open a menu."))
            }
            guard let item = best(name, among: menu.children.filter { $0.role == "AXMenuItem" }) else {
                return .failure(.notFound("I couldn't find \"\(name)\" in the \(chosen.last ?? "") menu."))
            }
            current = item
            chosen.append(item.title ?? name)
        }
        if !current.isEnabled { return .failure(.cannotDo("\"\(chosen.last ?? "")\" is greyed out right now.")) }
        return current.perform(kAXPressAction as String)
            ? .success(chosen.joined(separator: " › "))
            : .failure(.cannotDo("The app didn't respond when I chose \(chosen.joined(separator: " › ")).")
            )
    }

    private static func best(_ spoken: String, among nodes: [AXNode]) -> AXNode? {
        var winner: (AXNode, Double)?
        for n in nodes {
            guard let t = n.title, !t.isEmpty else { continue }
            let s = Wording.fit(spoken: spoken, name: t.replacingOccurrences(of: "…", with: ""))
            if s > (winner?.1 ?? 0.66) { winner = (n, s) }
        }
        return winner?.0
    }
}
