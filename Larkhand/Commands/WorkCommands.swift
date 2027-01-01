import AppKit
import Carbon.HIToolbox

enum FileCommands {
    static var all: [Command] {
        [
            Command("folder.open", .files, "Open a folder in Finder",
                    examples: ["open the downloads folder", "show my documents folder", "open folder Projects"],
                    say: ["(open | show | go to) [me] [the | my] {folder} folder",
                          "(open | show) [me] [the] (folder | directory) [called | named] {folder}"]) { s, ctx in
                let name = s.text("folder") ?? ""
                ctx.progress("Looking for \(name)…")
                guard let url = await Files.locateFolder(name) else {
                    throw LarkhandError.notFound("I couldn't find a folder called “\(name)” in your home folder.")
                }
                try Files.open(url)
                return Outcome("Opened \(FileManager.default.displayName(atPath: url.path)).")
            },

            Command("folder.create", .files, "Make a new folder (in the open Finder window, or on the Desktop)", risk: .changes,
                    examples: ["create a folder called Taxes", "new folder named Trips in documents", "make a new folder"],
                    say: ["(create | make | add) [a] [new] folder [called | named] {name} (in | on | inside) [the | my] {place} [folder]",
                          "(create | make | add) [a] [new] folder [called | named] {name}",
                          "new folder [called | named] {name}",
                          "(create | make | add) [a] new folder", "new folder"]) { s, ctx in
                var name = s.text("name") ?? "untitled folder"
                var parent: URL?
                if let place = s.text("place") {
                    parent = await Files.locateFolder(place)
                    // "a folder called notes in progress": no folder "progress", so it's all one name.
                    if parent == nil, let whole = s.text(from: "name", through: "place") { name = whole }
                }
                let where_ = parent ?? Files.frontFinderFolder()
                    ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
                try await ctx.approve(.changes, "Make a folder “\(Files.cleanName(name))” in \(where_.lastPathComponent)?")
                let made = try Files.makeFolder(named: name, in: where_)
                NSWorkspace.shared.activateFileViewerSelecting([made])
                return Outcome("Made “\(made.lastPathComponent)” in \(FileManager.default.displayName(atPath: where_.path)).")
            },

            Command("files.trash", .files, "Move the items selected in Finder to the Trash (always asks)", risk: .risky,
                    examples: ["move the selection to the trash", "delete the selected files"],
                    say: ["(move | put | send | throw) [the] (selection | selected | selected files | selected items | selected file | selected item | selected folder | this | these | this file | these files | it | them | that) to [the] (trash | bin)",
                          "(delete | trash | bin) [the] (selection | selected files | selected items | selected file | selected item | selected folder | this file | these files)"]) { _, ctx in
                let items = try Files.finderSelection()
                guard !items.isEmpty else { throw LarkhandError.notFound("Nothing is selected in Finder.") }
                let names = items.prefix(5).map(\.lastPathComponent).joined(separator: ", ") + (items.count > 5 ? ", and \(items.count - 5) more" : "")
                // Deleting always asks, whatever the confirmation level.
                guard await ctx.confirmer.confirm("Move \(items.count == 1 ? "this item" : "these \(items.count) items") to the Trash?",
                                                  detail: names + "\nYou can put them back from the Trash.") else {
                    throw LarkhandError.declined
                }
                let moved = try await Files.trash(items)
                return Outcome(moved == 1 ? "Moved it to the Trash." : "Moved \(moved) items to the Trash.")
            },

            Command("finder.newWindow", .files, "Open a new Finder window",
                    examples: ["new finder window"],
                    say: ["[open] [a] new finder window", "open finder window"]) { _, _ in
                try Files.open(FileManager.default.homeDirectoryForCurrentUser)
                return Outcome("Opened your home folder.")
            },
        ]
    }
}

enum TypingCommands {
    /// Fixed shortcuts that read better as words than as key names.
    private static func shortcut(_ id: String, _ summary: String, _ phrases: [String], _ key: Int, _ flags: CGEventFlags,
                                 risk: Risk = .harmless) -> Command {
        let sample = Phrase(phrases[0]).sequences.last.map { seq in
            seq.map { atom -> String in if case .word(let w) = atom { return w } else { return "…" } }.joined(separator: " ")
        } ?? summary.lowercased()
        return Command(id, .typing, summary, risk: risk, examples: [sample],
                say: phrases) { _, ctx in
            try ctx.needAccessibility(for: "press keys")
            if risk > .harmless { try await ctx.approve(risk, "\(summary) in \(Do.appName(ctx.frontApp))?") }
            if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
            try Keyboard.press(KeyCombo.make(key, flags, summary))
            return Outcome("\(summary).")
        }
    }

    static var all: [Command] {
        [
            Command("type.text", .typing, "Type text where the cursor is (never into password fields)", risk: .changes,
                    examples: ["type hello world", "write see you soon period"],
                    say: ["(type | write | dictate) {text}", "type out {text}"]) { s, ctx in
                try ctx.needAccessibility(for: "type")
                var text = s.text("text") ?? ""
                if ctx.settings.dictationPunctuation { text = Keyboard.applyDictationPunctuation(text) }
                let preview = text.count > 60 ? String(text.prefix(60)) + "…" : text
                try await ctx.approve(.changes, "Type “\(preview)” into \(Do.appName(ctx.frontApp))?")
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                try await Keyboard.type(text)
                return Outcome("Typed it.")
            },

            Command("key.press", .typing, "Press a key or shortcut (or a button, if it isn't a key name)", risk: .changes, priority: 1,
                    examples: ["press enter", "press command shift t", "hit escape"],
                    say: ["(press | hit | push) [the] {keys} [key | keys]", "(press | hit) {keys} key"]) { s, ctx in
                let spoken = s.text("keys") ?? ""
                guard let combo = KeyCombo.parse(spoken) else {
                    // "press Save" means the Save button.
                    return try await ClickCommands.click(spoken, ctx)
                }
                try ctx.needAccessibility(for: "press keys")
                let app = ctx.frontApp
                let sends = Do.isMessaging(app) && combo.key == CGKeyCode(kVK_Return)
                if sends {
                    try await ctx.approve(.risky, "Press \(spoken) in \(Do.appName(app))?", detail: "In \(Do.appName(app)), this usually sends the message.")
                } else {
                    try await ctx.approve(.changes, "Press \(spoken) in \(Do.appName(app))?")
                }
                if let app { try await Do.bringForward(app, ctx) }
                try Keyboard.press(combo)
                return Outcome("Pressed \(spoken).")
            },

            shortcut("key.copy", "Copy", ["copy [that | this | it | the selection]"], kVK_ANSI_C, .maskCommand),
            shortcut("key.paste", "Paste", ["paste [that | this | it]"], kVK_ANSI_V, .maskCommand, risk: .changes),
            shortcut("key.cut", "Cut", ["cut [that | this | it | the selection]"], kVK_ANSI_X, .maskCommand, risk: .changes),
            shortcut("key.undo", "Undo", ["undo [that | this | it | the last thing]"], kVK_ANSI_Z, .maskCommand, risk: .changes),
            shortcut("key.redo", "Redo", ["redo [that | this | it]"], kVK_ANSI_Z, [.maskCommand, .maskShift], risk: .changes),
            shortcut("key.selectAll", "Select all", ["select all", "select everything"], kVK_ANSI_A, .maskCommand),
            shortcut("key.save", "Save", ["save [this | it | that | the file | the document]"], kVK_ANSI_S, .maskCommand, risk: .changes),
            shortcut("key.newTab", "New tab", ["[open] [a] new tab"], kVK_ANSI_T, .maskCommand),
            shortcut("key.closeTab", "Close tab", ["close [the | this] tab"], kVK_ANSI_W, .maskCommand, risk: .changes),
            shortcut("key.reopenTab", "Reopen closed tab", ["(reopen | restore) [the] [last] [closed] tab"], kVK_ANSI_T, [.maskCommand, .maskShift]),
            shortcut("key.nextTab", "Next tab", ["next tab"], kVK_Tab, .maskControl),
            shortcut("key.prevTab", "Previous tab", ["previous tab"], kVK_Tab, [.maskControl, .maskShift]),
            shortcut("key.reload", "Reload", ["(reload | refresh) [the | this] [page]"], kVK_ANSI_R, .maskCommand),
            shortcut("key.back", "Back", ["go back", "back [a page]"], kVK_ANSI_LeftBracket, .maskCommand),
            shortcut("key.forward", "Forward", ["go forward", "forward [a page]"], kVK_ANSI_RightBracket, .maskCommand),
            shortcut("key.newWindow", "New window", ["[open] [a] new window"], kVK_ANSI_N, .maskCommand),
            shortcut("key.top", "Go to the top", ["(scroll | go) to the top", "top of [the] page"], kVK_UpArrow, .maskCommand),
            shortcut("key.bottom", "Go to the bottom", ["(scroll | go) to the bottom", "bottom of [the] page"], kVK_DownArrow, .maskCommand),

            Command("scroll", .typing, "Scroll up or down",
                    examples: ["scroll down", "scroll up a lot"],
                    say: ["scroll (down | up) [a bit | a little | a lot | more | some]", "page (down | up)"]) { s, ctx in
                try ctx.needAccessibility(for: "scroll")
                let keys = s.utterance.keys
                let up = keys.contains("up")
                let amount: Int32 = keys.contains("lot") || keys.first == "page" ? 25 : (keys.contains("bit") || keys.contains("little") ? 5 : 12)
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                for _ in 0..<3 {
                    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: up ? amount / 3 : -amount / 3, wheel2: 0, wheel3: 0)
                    e?.post(tap: .cghidEventTap)
                    try await ctx.pause(0.03)
                }
                return Outcome(up ? "Scrolled up." : "Scrolled down.")
            },

            Command("find.text", .typing, "Find text in the current app (⌘F, then types it)", risk: .changes,
                    examples: ["find invoice"],
                    say: ["(find | search) [for] {text} (on | in) [this | the] (page | document | window)",
                          "find {text}"]) { s, ctx in
                try ctx.needAccessibility(for: "search the page")
                let text = s.text("text") ?? ""
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                try Keyboard.press(KeyCombo.make(kVK_ANSI_F, .maskCommand, "find"))
                try await ctx.pause(0.25)
                try await Keyboard.type(text)
                return Outcome("Searching for “\(text)”.")
            },
        ]
    }
}

enum ClickCommands {
    /// Shared by "click X" and "press X" when X isn't a key name.
    @MainActor
    static func click(_ spokenTarget: String, _ ctx: ActionContext) async throws -> Outcome {
        try ctx.needAccessibility(for: "click things")
        let app = try Do.requireFront(ctx)
        var words = Wording.simplify(spokenTarget).split(separator: " ").map(String.init)
        var ordinal: Int?
        if words.first == "the" { words.removeFirst() }
        if let first = words.first, let n = NumberWords.ordinal(first), words.count > 1 { ordinal = n; words.removeFirst() }
        for tail in ["button", "link", "tab", "checkbox", "check box", "menu item", "item", "field", "box", "icon"] {
            if words.count > 1, words.last == tail { words.removeLast() }
        }
        let target = words.joined(separator: " ")
        guard !target.isEmpty else { throw LarkhandError.notFound("Click what?") }
        ctx.progress("Looking for “\(target)”…")
        let pid = app.processIdentifier
        // Searching happens off the main thread, so Larkhand stays responsive (and Esc works) meanwhile.
        var found = await Task.detached(priority: .userInitiated) {
            UIFinder.find(target, pid: pid, ordinal: ordinal)
        }.value
        // An app that was just opened may still be drawing its window (Pages shows its template chooser a moment after
        // launch), so keep looking for a few seconds before giving up.
        var waited = 0
        while waited < 16 {
            if case .success(let h?) = found { break }
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 500_000_000)
            found = await Task.detached(priority: .userInitiated) {
                UIFinder.find(target, pid: pid, ordinal: ordinal)
            }.value
            waited += 1
        }
        try Task.checkCancellation()
        let hit: UIFinder.Hit
        switch found {
        case .success(let h?):
            hit = h
        default:
            // Apps that draw their own interface (games, Steam, some web apps) hide their buttons from
            // Accessibility. Then read the text on screen and click the words themselves.
            return try await clickByScreenText(target, app: app, ctx)
        }
        guard hit.node.isEnabled else { throw LarkhandError.cannotDo("“\(hit.label)” is greyed out right now.") }
        let risky = UIFinder.isRisky(hit.label)
        try await ctx.approve(risky ? .risky : .changes, "Click “\(hit.label)” in \(Do.appName(app))?",
                              detail: risky ? "This button may send, delete, buy or change something." : nil)
        try await Do.bringForward(app, ctx)
        guard UIFinder.press(hit) else { throw LarkhandError.cannotDo("“\(hit.label)” didn't respond to a click.") }
        return Outcome("Clicked \(hit.label).")
    }

    /// Click by reading the screen: finds the words in the app's window with on-device text recognition.
    @MainActor
    static func clickByScreenText(_ target: String, app: NSRunningApplication, _ ctx: ActionContext) async throws -> Outcome {
        guard ScreenText.allowed else {
            throw LarkhandError.needsPermission(.screen,
                "I couldn't find “\(target)” through Accessibility in \(Do.appName(app)). Apps like that need Screen Recording permission so I can read the screen and click the words (Larkhand's Settings › Permissions).")
        }
        ctx.progress("Reading the screen for “\(target)”…")
        try await Do.bringForward(app, ctx)
        let region = (try? WindowControl.window(of: app))?.frame
        let lines = try await ScreenText.read(region: region)
        guard let spot = ScreenText.locate(target, in: lines) else {
            throw LarkhandError.notFound("I couldn't find “\(target)” in \(Do.appName(app)), not even by reading the screen.")
        }
        let risky = UIFinder.isRisky(spot.label)
        try await ctx.approve(risky ? .risky : .changes, "Click “\(spot.label)” in \(Do.appName(app))?",
                              detail: risky ? "This may send, delete, buy or change something." : nil)
        guard Pointer.click(at: CGPoint(x: spot.frame.midX, y: spot.frame.midY)) else {
            throw LarkhandError.cannotDo("macOS didn't accept the click.")
        }
        return Outcome("Clicked \(spot.label).")
    }

    static var all: [Command] {
        [
            Command("click", .clicking, "Click a button, link, tab, checkbox or menu item by its name", risk: .changes,
                    examples: ["click Reply", "click the second Edit button", "tap on Settings", "click in the search field"],
                    say: ["(click | tap | select | choose | pick) [on | in | into] {target}"]) { s, ctx in
                try await click(s.text("target") ?? "", ctx)
            },

            Command("menu.choose", .clicking, "Choose an item from a menu in the menu bar", risk: .changes,
                    examples: ["choose Save As from the File menu", "open the View menu and choose Show Sidebar"],
                    say: ["(choose | select | pick | click | open) {item} (from | in | under | on) [the] {menu} menu",
                          "(open | go to | click) [the] {menu} menu [and] (choose | select | pick | click) {item}",
                          "{menu} menu {item}"]) { s, ctx in
                try ctx.needAccessibility(for: "use menus")
                let app = try Do.requireFront(ctx)
                let menu = s.text("menu") ?? "", item = s.text("item") ?? ""
                let risky = UIFinder.isRisky(item)
                try await ctx.approve(risky ? .risky : .changes, "Choose \(menu) › \(item) in \(Do.appName(app))?")
                try await Do.bringForward(app, ctx)
                switch MenuWalker.choose(menu: menu, path: [item], in: app) {
                case .success(let path): return Outcome("Chose \(path).")
                case .failure(let e): throw e
                }
            },
        ]
    }
}
