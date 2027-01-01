import AppKit
import ApplicationServices

/// Moves, sizes, minimises and switches windows through Accessibility.
@MainActor
enum WindowControl {
    enum Placement: String {
        case leftHalf, rightHalf, topHalf, bottomHalf, center, fill
        case topLeft, topRight, bottomLeft, bottomRight

        /// The target rectangle inside a screen's usable area (AppKit coordinates).
        func rect(in area: CGRect, current: CGRect) -> CGRect {
            let w = area.width, h = area.height
            switch self {
            case .leftHalf: return CGRect(x: area.minX, y: area.minY, width: w / 2, height: h)
            case .rightHalf: return CGRect(x: area.midX, y: area.minY, width: w / 2, height: h)
            case .topHalf: return CGRect(x: area.minX, y: area.midY, width: w, height: h / 2)
            case .bottomHalf: return CGRect(x: area.minX, y: area.minY, width: w, height: h / 2)
            case .fill: return area
            case .topLeft: return CGRect(x: area.minX, y: area.midY, width: w / 2, height: h / 2)
            case .topRight: return CGRect(x: area.midX, y: area.midY, width: w / 2, height: h / 2)
            case .bottomLeft: return CGRect(x: area.minX, y: area.minY, width: w / 2, height: h / 2)
            case .bottomRight: return CGRect(x: area.midX, y: area.minY, width: w / 2, height: h / 2)
            case .center:
                let size = CGSize(width: min(current.width, w), height: min(current.height, h))
                return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
            }
        }
    }

    static func window(of app: NSRunningApplication) throws -> AXNode {
        let root = AXNode.application(app.processIdentifier)
        if let w = root.focusedWindow ?? root.mainWindow ?? root.windows.first(where: { $0.flag(kAXMinimizedAttribute) != true }) {
            return w
        }
        throw LarkhandError.notFound("\(app.localizedName ?? "That app") has no open window.")
    }

    static func place(_ placement: Placement, app: NSRunningApplication) throws -> String {
        try place(placement, window: try window(of: app), name: app.localizedName)
        return "Done."
    }

    static func place(_ placement: Placement, window w: AXNode, name: String?) throws {
        if w.flag("AXFullScreen") == true { w.set("AXFullScreen", kCFBooleanFalse); usleep(700_000) }
        guard let current = w.frame else { throw LarkhandError.cannotDo("I can't read where that window is.") }
        let screen = ScreenSpace.screen(containing: current) ?? NSScreen.main!
        let target = placement.rect(in: screen.visibleFrame, current: ScreenSpace.fromAX(current))
        let ax = ScreenSpace.toAX(target)
        // Size, move, then size again: some apps clamp the size until the window is on the right screen.
        w.setSize(ax.size)
        w.setOrigin(ax.origin)
        let resized = w.setSize(ax.size)
        if !resized && placement != .center { throw LarkhandError.cannotDo("\(name ?? "That app") doesn't let its window be resized.") }
    }

    /// The app to sit beside `front`: the owner of the next ordinary window behind it.
    /// `windows` is front to back, as (process, window layer).
    static func partner(of front: pid_t, in windows: [(pid: pid_t, layer: Int)], usable: Set<pid_t>) -> pid_t? {
        windows.first { $0.layer == 0 && $0.pid != front && usable.contains($0.pid) }?.pid
    }

    /// The front window on the left half, the one behind it on the right half. Nothing is closed.
    static func sideBySide(app: NSRunningApplication) throws -> String {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> (pid: pid_t, layer: Int)? in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, let layer = w[kCGWindowLayer as String] as? Int else { return nil }
            return (pid, layer)
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        if let pid = partner(of: app.processIdentifier, in: windows, usable: Set(apps.map(\.processIdentifier))),
           let other = apps.first(where: { $0.processIdentifier == pid }) {
            _ = try place(.rightHalf, app: other)
            raise(try window(of: other), app: other)
            _ = try place(.leftHalf, app: app)
            raise(try window(of: app), app: app)
            return "\(app.localizedName ?? "This") on the left, \(other.localizedName ?? "the other") on the right."
        }
        // Only one app has a window: use its own two.
        let own = AXNode.application(app.processIdentifier).windows.filter { $0.flag(kAXMinimizedAttribute) != true }
        guard own.count > 1 else { throw LarkhandError.notFound("I need two open windows to put side by side.") }
        let first = try window(of: app)
        guard let second = own.first(where: { $0.title != first.title }) ?? own.last else { throw LarkhandError.notFound("I need two open windows.") }
        try place(.leftHalf, window: first, name: app.localizedName)
        try place(.rightHalf, window: second, name: app.localizedName)
        return "Two \(app.localizedName ?? "") windows side by side."
    }

    static func moveToNextScreen(app: NSRunningApplication) throws -> String {
        let screens = NSScreen.screens
        guard screens.count > 1 else { throw LarkhandError.cannotDo("There's only one display.") }
        let w = try window(of: app)
        guard let current = w.frame else { throw LarkhandError.cannotDo("I can't read where that window is.") }
        let here = ScreenSpace.screen(containing: current) ?? screens[0]
        let next = screens[((screens.firstIndex(of: here) ?? 0) + 1) % screens.count]
        let old = ScreenSpace.fromAX(current)
        let relX = (old.minX - here.visibleFrame.minX) / here.visibleFrame.width
        let relY = (old.minY - here.visibleFrame.minY) / here.visibleFrame.height
        let area = next.visibleFrame
        let size = CGSize(width: min(old.width, area.width), height: min(old.height, area.height))
        let moved = CGRect(x: area.minX + relX * area.width, y: area.minY + relY * area.height, width: size.width, height: size.height)
        let ax = ScreenSpace.toAX(moved)
        w.setOrigin(ax.origin)
        w.setSize(ax.size)
        return "Moved it to the other display."
    }

    static func minimize(app: NSRunningApplication) throws -> String {
        let w = try window(of: app)
        guard w.set(kAXMinimizedAttribute, kCFBooleanTrue) else { throw LarkhandError.cannotDo("That window can't be minimised.") }
        return "Minimised."
    }

    static func restoreMinimized(app: NSRunningApplication) throws -> String {
        let root = AXNode.application(app.processIdentifier)
        let hidden = root.windows.filter { $0.flag(kAXMinimizedAttribute) == true }
        guard !hidden.isEmpty else { throw LarkhandError.notFound("No minimised windows in \(app.localizedName ?? "that app").") }
        for w in hidden { w.set(kAXMinimizedAttribute, kCFBooleanFalse) }
        app.activate()
        return hidden.count == 1 ? "Brought it back." : "Brought back \(hidden.count) windows."
    }

    static func toggleFullScreen(app: NSRunningApplication, on: Bool?) throws -> String {
        let w = try window(of: app)
        let now = w.flag("AXFullScreen") ?? false
        let want = on ?? !now
        guard w.set("AXFullScreen", want ? kCFBooleanTrue : kCFBooleanFalse) else {
            throw LarkhandError.cannotDo("That window doesn't support full screen.")
        }
        return want ? "Full screen." : "Left full screen."
    }

    static func zoom(app: NSRunningApplication) throws -> String {
        _ = try place(.fill, app: app)
        return "Made it fill the screen."
    }

    static func close(app: NSRunningApplication) throws -> String {
        let w = try window(of: app)
        if let button = w.node(kAXCloseButtonAttribute), button.perform(kAXPressAction as String) { return "Closed the window." }
        throw LarkhandError.cannotDo("That window has no close button I can press.")
    }

    /// Cycles to the next (or previous) window of the same app.
    static func cycle(app: NSRunningApplication, backwards: Bool) throws -> String {
        let root = AXNode.application(app.processIdentifier)
        let list = root.windows.filter { $0.flag(kAXMinimizedAttribute) != true && $0.subrole == "AXStandardWindow" }
        guard list.count > 1 else { throw LarkhandError.notFound("\(app.localizedName ?? "That app") has only one window open.") }
        // The window list is front-to-back; the next window is the one just behind the front.
        let target = backwards ? list[list.count - 1] : list[1]
        raise(target, app: app)
        return "Switched to \(target.title ?? "the next window")."
    }

    static func raise(_ w: AXNode, app: NSRunningApplication) {
        w.set(kAXMainAttribute, kCFBooleanTrue)
        w.perform(kAXRaiseAction as String)
        app.activate()
    }

    /// Finds a window by (part of) its title, across every app.
    static func switchTo(title spoken: String) throws -> String {
        var best: (AXNode, NSRunningApplication, Double)?
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            for w in AXNode.application(app.processIdentifier).windows {
                guard let t = w.title, !t.isEmpty else { continue }
                let s = max(Wording.fit(spoken: spoken, name: t), Wording.simplify(t).contains(Wording.simplify(spoken)) ? 0.8 : 0)
                if s > (best?.2 ?? 0) { best = (w, app, s) }
            }
        }
        guard let (w, app, score) = best, score >= 0.66 else { throw LarkhandError.notFound("I couldn't find a window called \"\(spoken)\".") }
        if w.flag(kAXMinimizedAttribute) == true { w.set(kAXMinimizedAttribute, kCFBooleanFalse) }
        raise(w, app: app)
        return "Switched to \(w.title ?? spoken)."
    }
}
