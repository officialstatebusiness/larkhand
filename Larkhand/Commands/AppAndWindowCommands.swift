import AppKit

/// Shared helpers for command handlers.
@MainActor
enum Do {
    static func appName(_ app: NSRunningApplication?) -> String { app?.localizedName ?? "the front app" }

    static func requireFront(_ ctx: ActionContext) throws -> NSRunningApplication {
        guard let app = ctx.frontApp else { throw LarkhandError.notFound("No app is in front.") }
        return app
    }

    /// "apple dot com", "example.org" — but not "notes" or "safari".
    static func looksLikeAddress(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains(" dot ") || l.hasSuffix(" dot com") { return true }
        return l.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/.*)?$"#, options: .regularExpression) != nil
    }

    static func launch(_ entry: AppCatalog.Entry, _ ctx: ActionContext) async throws -> NSRunningApplication {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let app: NSRunningApplication
        do {
            app = try await NSWorkspace.shared.openApplication(at: entry.url, configuration: config)
        } catch {
            throw LarkhandError.cannotDo("\(entry.name) wouldn't open: \(error.localizedDescription)")
        }
        // Bring it forward from inside Larkhand (the public NSRunningApplication call, not a script), then wait until
        // macOS reports it as the front app, so a following "click…" or "type…" lands in it. Some apps (Pages among them)
        // launch without taking the front on their own.
        app.activate(options: [.activateAllWindows])
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { break }
            try await ctx.pause(0.1)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier && app.isActive == false {
                app.activate(options: [.activateAllWindows])
            }
        }
        return app
    }

    static func bringForward(_ app: NSRunningApplication, _ ctx: ActionContext) async throws {
        if app.isHidden { app.unhide() }
        app.activate()
        for _ in 0..<20 where !app.isActive { try await ctx.pause(0.05) }
    }

    /// Apps where Return usually sends a message.
    static let messagingApps: Set<String> = [
        "com.apple.MobileSMS", "com.apple.mail", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp",
        "desktop.WhatsApp", "ru.keepcoder.Telegram", "com.microsoft.teams2", "com.microsoft.Outlook", "us.zoom.xos",
        "com.facebook.archon", "org.whispersystems.signal-desktop", "com.apple.iChat",
    ]

    static func isMessaging(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return messagingApps.contains(id)
    }
}

enum AppCommands {
    static var all: [Command] {
        [
            Command("app.open", .apps, "Open an app (or a website, or a well-known folder)",
                    examples: ["open Safari", "launch Notes", "start Calculator"],
                    say: ["(open | launch | start | run) [up] [the] {app} [app | application]"]) { s, ctx in
                let name = s.text("app") ?? ""
                if Do.looksLikeAddress(name), let url = Web.address(from: name) {
                    try await ctx.approve(.harmless, "Open \(url.host ?? name)?")
                    try Web.open(url)
                    return Outcome("Opening \(url.host ?? name).")
                }
                if let entry = ctx.apps.find(name) {
                    try await ctx.approve(.harmless, "Open \(entry.name)?")
                    ctx.progress("Opening \(entry.name)…")
                    _ = try await Do.launch(entry, ctx)
                    return Outcome("Opened \(entry.name).")
                }
                if let folder = Files.wellKnown(name) {
                    try Files.open(folder)
                    return Outcome("Opened \(FileManager.default.displayName(atPath: folder.path)).")
                }
                throw LarkhandError.notFound("I couldn't find an app called “\(name)”. For a website, say “go to \(name) dot com”.")
            },

            Command("app.switch", .apps, "Bring an app to the front (opens it if needed)",
                    examples: ["switch to Mail", "go to Finder", "show Safari"],
                    say: ["(switch | change | go | swap) to [the] {app} [app | application]",
                          "(show | focus | activate | bring up) [the] {app} [app | application]"]) { s, ctx in
                let name = s.text("app") ?? ""
                if Do.looksLikeAddress(name), let url = Web.address(from: name) {
                    try Web.open(url)
                    return Outcome("Opening \(url.host ?? name).")
                }
                if let running = ctx.apps.findRunning(name) {
                    try await Do.bringForward(running, ctx)
                    return Outcome("Switched to \(running.localizedName ?? name).")
                }
                if let entry = ctx.apps.find(name) {
                    _ = try await Do.launch(entry, ctx)
                    return Outcome("Opened \(entry.name).")
                }
                throw LarkhandError.notFound("I couldn't find an app called “\(name)”.")
            },

            Command("app.quit", .apps, "Quit an app (it still asks about unsaved work)", risk: .changes,
                    examples: ["quit Safari", "close Notes app"],
                    say: ["(quit | exit) [the] {app} [app | application]",
                          "close [the] {app} (app | application)",
                          "close {app}"]) { s, ctx in
                let name = s.text("app") ?? ""
                let target: NSRunningApplication?
                if ["this", "this app", "it", "the app", "current app"].contains(Wording.simplify(name)) { target = ctx.frontApp }
                else { target = ctx.apps.findRunning(name) }
                guard let app = target else { throw LarkhandError.notFound("“\(name)” isn't open.") }
                if app.bundleIdentifier == "com.apple.finder" { throw LarkhandError.cannotDo("Finder stays open; I can close its windows instead.") }
                let label = app.localizedName ?? name
                try await ctx.approve(.changes, "Quit \(label)?")
                guard app.terminate() else { throw LarkhandError.cannotDo("\(label) didn't accept the request to quit.") }
                for _ in 0..<30 where !app.isTerminated { try await ctx.pause(0.1) }
                return Outcome(app.isTerminated ? "Quit \(label)." : "\(label) is asking something before it quits.")
            },

            Command("app.forceQuit", .apps, "Force an app to quit (loses unsaved work)", risk: .risky,
                    examples: ["force quit Preview"],
                    say: ["force (quit | close | stop) [the] {app} [app | application]"]) { s, ctx in
                let name = s.text("app") ?? ""
                guard let app = ctx.apps.findRunning(name) else { throw LarkhandError.notFound("“\(name)” isn't open.") }
                let label = app.localizedName ?? name
                try await ctx.approve(.risky, "Force quit \(label)?", detail: "Anything unsaved in \(label) will be lost.")
                guard app.forceTerminate() else { throw LarkhandError.cannotDo("macOS didn't let me force quit \(label).") }
                return Outcome("Force quit \(label).")
            },

            Command("app.hide", .apps, "Hide an app, or hide everything else",
                    examples: ["hide Music", "hide this app", "hide everything else"],
                    say: ["hide [the] {app} [app | application]"]) { s, ctx in
                let name = Wording.simplify(s.text("app") ?? "")
                if ["everything else", "others", "other apps", "all other apps", "the others", "all others"].contains(name) {
                    let keep = ctx.frontApp
                    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app != keep {
                        app.hide()
                    }
                    return Outcome("Hid the other apps.")
                }
                let app = ["this", "this app", "it", "current app", "this window"].contains(name) ? ctx.frontApp : ctx.apps.findRunning(name)
                guard let target = app else { throw LarkhandError.notFound("“\(name)” isn't open.") }
                target.hide()
                return Outcome("Hid \(target.localizedName ?? name).")
            },

            Command("app.list", .apps, "Say which apps are open",
                    examples: ["what apps are open"],
                    say: ["(what | which) apps are (open | running)", "list [the] (open | running) apps",
                          "what's (open | running)"]) { _, _ in
                let names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                    .compactMap(\.localizedName).sorted()
                return Outcome("Open apps: " + names.joined(separator: ", ") + ".")
            },
        ]
    }
}

enum WindowCommands {
    /// Spoken positions → placements.
    static func placement(_ spoken: String) -> WindowControl.Placement? {
        let s = Wording.simplify(spoken)
            .replacingOccurrences(of: " of the screen", with: "")
            .replacingOccurrences(of: " side", with: "")
            .replacingOccurrences(of: "the ", with: "")
        switch s {
        case "left", "left half", "half left": return .leftHalf
        case "right", "right half", "half right": return .rightHalf
        case "top", "top half", "upper half": return .topHalf
        case "bottom", "bottom half", "lower half": return .bottomHalf
        case "middle", "center", "centre": return .center
        case "top left", "upper left", "top left corner": return .topLeft
        case "top right", "upper right", "top right corner": return .topRight
        case "bottom left", "lower left", "bottom left corner": return .bottomLeft
        case "bottom right", "lower right", "bottom right corner": return .bottomRight
        case "full screen", "whole screen", "full", "everywhere": return .fill
        default: return nil
        }
    }

    static var all: [Command] {
        @MainActor func front(_ ctx: ActionContext, _ what: String) throws -> NSRunningApplication {
            try ctx.needAccessibility(for: what)
            return try Do.requireFront(ctx)
        }
        return [
            Command("win.minimize", .windows, "Minimise the front window",
                    examples: ["minimize this window"],
                    say: ["(minimize | minimise) [the | this] [window]"]) { _, ctx in
                Outcome(try WindowControl.minimize(app: try front(ctx, "minimise windows")))
            },
            Command("win.restore", .windows, "Bring back minimised windows",
                    examples: ["restore windows", "unminimize"],
                    say: ["(restore | unminimize | unminimise | bring back) [the] [minimized | minimised] [window | windows]"]) { _, ctx in
                Outcome(try WindowControl.restoreMinimized(app: try front(ctx, "restore windows")))
            },
            Command("win.maximize", .windows, "Make the window fill the screen (without full-screen mode)",
                    examples: ["maximize the window", "make the window bigger"],
                    say: ["(maximize | maximise | zoom | enlarge) [the | this] [window]",
                          "make [the | this] window (bigger | big | fill the screen | full size | larger)"]) { _, ctx in
                Outcome(try WindowControl.zoom(app: try front(ctx, "resize windows")))
            },
            Command("win.fullscreenOn", .windows, "Enter full-screen mode",
                    examples: ["full screen"],
                    say: ["[go | enter | turn on | switch to | make it | make this] full screen [mode]"]) { _, ctx in
                Outcome(try WindowControl.toggleFullScreen(app: try front(ctx, "change full screen"), on: true))
            },
            Command("win.fullscreenOff", .windows, "Leave full-screen mode",
                    examples: ["exit full screen"],
                    say: ["(exit | leave | turn off | quit | get out of) full screen [mode]"]) { _, ctx in
                Outcome(try WindowControl.toggleFullScreen(app: try front(ctx, "change full screen"), on: false))
            },
            Command("win.place", .windows, "Move the window to half or a corner of the screen",
                    examples: ["move window to the left", "put this window on the right half", "center the window"],
                    say: ["(move | put | snap | tile | send) [the | this] window [to | on | onto] [the] {where}",
                          "window [to] [the] {where}",
                          "(center | centre) [the | this] window"]) { s, ctx in
                let app = try front(ctx, "move windows")
                let where_ = s.text("where") ?? "center"
                guard let p = placement(where_) else {
                    throw LarkhandError.notFound("I can place windows on the left, right, top, bottom, a corner, or the center.")
                }
                return Outcome(try WindowControl.place(p, app: app))
            },
            Command("win.sideBySide", .windows, "Put the two front windows side by side",
                    examples: ["put these windows side by side", "side by side"],
                    say: ["[put | tile | place | show | snap] [the | these | my | both] [two] windows side by side",
                          "[put | tile | place | show | snap] [the | this] [window] side by side [with the (last | other) (one | window)]"]) { _, ctx in
                Outcome(try WindowControl.sideBySide(app: try front(ctx, "move windows")))
            },
            Command("win.nextDisplay", .windows, "Move the window to the other display",
                    examples: ["move window to the next display"],
                    say: ["(move | put | send) [the | this] window to [the] (next | other | second) (display | screen | monitor)"]) { _, ctx in
                Outcome(try WindowControl.moveToNextScreen(app: try front(ctx, "move windows")))
            },
            Command("win.close", .windows, "Close the front window", risk: .changes,
                    examples: ["close this window"],
                    say: ["close [the | this | that] window"]) { _, ctx in
                let app = try front(ctx, "close windows")
                try await ctx.approve(.changes, "Close the front \(Do.appName(app)) window?")
                return Outcome(try WindowControl.close(app: app))
            },
            Command("win.next", .windows, "Switch to the app's next window",
                    examples: ["next window", "switch window", "previous window"],
                    say: ["(next | switch | other | cycle) window", "switch windows", "cycle windows",
                          "(previous | last) window"]) { s, ctx in
                let back = s.utterance.keys.first == "previous" || s.utterance.keys.first == "last"
                return Outcome(try WindowControl.cycle(app: try front(ctx, "switch windows"), backwards: back))
            },
            Command("win.switchTitle", .windows, "Switch to a window by its title, in any app",
                    examples: ["switch to the window called Budget"],
                    say: ["(switch | go) to [the] window [called | named | titled] {title}",
                          "(show | find) [the] window [called | named | titled] {title}"]) { s, ctx in
                try ctx.needAccessibility(for: "find windows")
                return Outcome(try WindowControl.switchTo(title: s.text("title") ?? ""))
            },
        ]
    }
}

enum BareAppCommands {
    /// "Notes app", "Safari application": just the app's name, no verb.
    static var all: [Command] {
        [
            Command("app.bare", .apps, "Say an app's name followed by “app” to open or switch to it",
                    examples: ["Calculator app"],
                    say: ["[the] {app} (app | application)"],
                    accepts: { s in
                        guard let name = s.text("app") else { return false }
                        // Only when it really names an installed app; otherwise leave it for other commands.
                        return MainActor.assumeIsolated { AppCatalog.sharedForMatching.find(name) != nil }
                    }) { s, ctx in
                let name = s.text("app") ?? ""
                if let running = ctx.apps.findRunning(name) {
                    try await Do.bringForward(running, ctx)
                    return Outcome("Switched to \(running.localizedName ?? name).")
                }
                guard let entry = ctx.apps.find(name) else { throw LarkhandError.notFound("I couldn't find an app called “\(name)”.") }
                _ = try await Do.launch(entry, ctx)
                return Outcome("Opened \(entry.name).")
            },
        ]
    }
}
