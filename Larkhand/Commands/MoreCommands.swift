import AppKit
import Carbon.HIToolbox

/// Everyday helpers: timers, maths, conversions, files, clipboard, tabs, zoom.
enum HelperCommands {
    static var all: [Command] {
        [
            // MARK: Timers and reminders
            Command("timer.set", .helpers, "Start a timer",
                    examples: ["set a timer for 5 minutes", "timer for an hour and a half"],
                    say: ["(set | start) [a | the] timer (for | of) {d}", "timer [for] {d}", "{d} timer"],
                    accepts: { Duration.seconds(Array($0.utterance.keys[$0.spans["d"]!])) != nil }) { s, _ in
                let secs = Duration.seconds(Array(s.utterance.keys[s.spans["d"]!]))!
                TimerCenter.shared.add(after: secs, label: "Your \(Duration.spoken(secs).replacingOccurrences(of: "minutes", with: "minute").replacingOccurrences(of: "hours", with: "hour").replacingOccurrences(of: "seconds", with: "second")) timer", reminder: false)
                return Outcome("Timer set for \(Duration.spoken(secs)).")
            },
            Command("timer.remind", .helpers, "Remind you of something later (while Larkhand is running)",
                    examples: ["remind me in 20 minutes to check the oven", "remind me to call Sam in an hour"],
                    say: ["remind me in {d} to {task}", "remind me to {task} in {d}"],
                    accepts: { Duration.seconds(Array($0.utterance.keys[$0.spans["d"]!])) != nil }) { s, _ in
                let secs = Duration.seconds(Array(s.utterance.keys[s.spans["d"]!]))!
                let task = s.text("task") ?? "your reminder"
                TimerCenter.shared.add(after: secs, label: task, reminder: true)
                return Outcome("I'll remind you to \(task) in \(Duration.spoken(secs)).")
            },
            Command("timer.status", .helpers, "Say what timers are running",
                    examples: ["how much time is left"],
                    say: ["how much time is left [on the timer]", "(check | show) [my | the] (timer | timers | reminders)",
                          "what timers are (running | set)"]) { _, _ in
                Outcome(TimerCenter.shared.summary())
            },
            Command("timer.cancel", .helpers, "Cancel all timers and reminders",
                    examples: ["cancel the timer"],
                    say: ["(cancel | stop | clear | delete) [all] [the | my] (timer | timers | reminder | reminders)"]) { _, _ in
                let n = TimerCenter.shared.cancelAll()
                return Outcome(n == 0 ? "There were no timers." : "Cancelled \(n == 1 ? "it" : "all \(n)").")
            },

            // MARK: Maths and conversions
            Command("calc", .helpers, "Do arithmetic",
                    examples: ["what's 12 times 7", "calculate 15 percent of 80", "square root of 2"],
                    say: ["(what's | what is | calculate | compute | how much is) {expr}", "{expr} equals",
                          "square root of {expr}"],
                    accepts: { s in
                        guard let r = s.spans["expr"] else { return false }
                        var keys = Array(s.utterance.keys[r])
                        if s.utterance.keys.first == "square" { keys = ["square", "root", "of"] + keys }
                        // Needs an operator, or "square root": a bare number isn't a calculation.
                        return Calculator.evaluate(keys) != nil && (keys.count > 1)
                    }) { s, _ in
                var keys = Array(s.utterance.keys[s.spans["expr"]!])
                if s.utterance.keys.first == "square" { keys = ["square", "root", "of"] + keys }
                let value = Calculator.evaluate(keys)!
                return Outcome("That's \(Amount.format(value)).")
            },
            Command("convert", .helpers, "Convert units (length, weight, temperature, volume, speed, time, area)",
                    examples: ["convert 5 miles to kilometers", "how many cups in a liter", "what's 70 fahrenheit in celsius"],
                    say: ["convert {what} (to | into | in) {target}", "(what's | what is) {what} in {target}",
                          "how many {target} (in | are in | is in) {what}"],
                    accepts: { s in
                        guard let w = s.spans["what"], let t = s.spans["target"] else { return false }
                        let parts = Amount.split(Array(s.utterance.keys[w])) ?? (s.utterance.keys[w].first.map { ["a", "an", "one"].contains($0) } == true ? (1, Array(s.utterance.keys[w].dropFirst())) : nil)
                        guard let (_, fromWords) = parts, let from = Units.unit(fromWords), let to = Units.unit(Array(s.utterance.keys[t])) else { return false }
                        return type(of: from) == type(of: to)
                    }) { s, _ in
                let whatKeys = Array(s.utterance.keys[s.spans["what"]!])
                let (amount, fromWords) = Amount.split(whatKeys) ?? (1, Array(whatKeys.dropFirst()))
                let targetWords = Array(s.utterance.keys[s.spans["target"]!])
                let from = Units.unit(fromWords)!, to = Units.unit(targetWords)!
                let result = Units.convert(amount, from: from, to: to)!
                return Outcome("\(Amount.format(amount)) \(Units.name(fromWords)) is \(Amount.format(result)) \(Units.name(targetWords)).")
            },
            Command("define", .helpers, "Look a word up in the Dictionary app",
                    examples: ["define serendipity", "look up the word ephemeral"],
                    say: ["define [the word] {word}", "(look up | find) the (word | definition of) {word}", "what does [the word] {word} mean",
                          "(open | show) [the] dictionary [for {word}]"]) { s, _ in
                let word = s.text("word") ?? ""
                let url = URL(string: "dict://" + (word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))!
                guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("The Dictionary app didn't open.") }
                return Outcome(word.isEmpty ? "Opened the Dictionary." : "Looking up “\(word)”.")
            },
            Command("say", .helpers, "Say something out loud",
                    examples: ["say good morning everyone"],
                    say: ["(say | speak) {text}", "say out loud {text}"]) { s, _ in
                let t = s.text("text") ?? ""
                return Outcome(t, readAloud: t)
            },
            Command("random.coin", .helpers, "Flip a coin",
                    examples: ["flip a coin"],
                    say: ["(flip | toss) a coin", "heads or tails"]) { _, _ in
                Outcome(Bool.random() ? "Heads." : "Tails.")
            },
            Command("random.die", .helpers, "Roll a die (or pick a random number)",
                    examples: ["roll a die", "pick a number between 1 and 100"],
                    say: ["roll a (die | dice)", "(pick | choose | give me) a [random] number (between | from) {lo:number} (and | to) {hi:number}"]) { s, _ in
                let lo = s.number("lo") ?? 1, hi = s.number("hi") ?? 6
                return Outcome("\(Int.random(in: min(lo, hi)...max(lo, hi))).")
            },

            // MARK: Files
            Command("file.open", .files, "Open a file by name (found with Spotlight)",
                    examples: ["open the file called budget", "find my file resume"],
                    say: ["(open | find | show) [me] [the | my] (file | document) [called | named] {name}"]) { s, ctx in
                let name = s.text("name") ?? ""
                ctx.progress("Looking for “\(name)”…")
                guard let url = await Files.locateFile(name) else { throw LarkhandError.notFound("I couldn't find a file called “\(name)” in your home folder.") }
                guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("\(url.lastPathComponent) wouldn't open.") }
                Extras.shared.remember(url)
                return Outcome("Opened \(url.lastPathComponent).")
            },
            Command("file.latestDownload", .files, "Open or show your newest download",
                    examples: ["open my latest download", "show the last download"],
                    say: ["(open | show | reveal) [me] [my | the] (latest | newest | last | most recent) download"]) { s, _ in
                guard let url = Files.newestDownload() else { throw LarkhandError.notFound("Your Downloads folder is empty.") }
                if s.utterance.keys.first == "open" {
                    guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("\(url.lastPathComponent) wouldn't open.") }
                    Extras.shared.remember(url)
                    return Outcome("Opened \(url.lastPathComponent).")
                }
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return Outcome("Your newest download is \(url.lastPathComponent).")
            },

            // MARK: Clipboard
            Command("clip.read", .reading, "Read what's on the clipboard",
                    examples: ["what's on the clipboard"],
                    say: ["(what's | what is) on [the | my] clipboard", "read [me] [the | my] clipboard"]) { _, _ in
                guard let t = NSPasteboard.general.string(forType: .string), !t.isEmpty else {
                    return Outcome("The clipboard has no text on it.")
                }
                return Outcome(t.count > 120 ? String(t.prefix(120)) + "…" : t, readAloud: t)
            },
            Command("clip.clear", .reading, "Empty the clipboard", risk: .changes,
                    examples: ["clear the clipboard"],
                    say: ["(clear | empty | wipe) [the | my] clipboard"]) { _, ctx in
                try await ctx.approve(.changes, "Clear the clipboard?")
                NSPasteboard.general.clearContents()
                return Outcome("Clipboard cleared.")
            },

            // MARK: Tabs, zoom, where am I
            Command("tab.number", .typing, "Go to a browser tab by number (1–9)",
                    examples: ["go to tab 3", "last tab"],
                    say: ["(go to | switch to | show | open) tab [number] {n:number}", "tab [number] {n:number}", "[go to] [the] last tab"]) { s, ctx in
                try ctx.needAccessibility(for: "switch tabs")
                let n = s.has("n") ? max(1, min(9, s.number("n") ?? 1)) : 9 // ⌘9 = last tab in browsers
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
                try Keyboard.press(KeyCombo.make(keys[n - 1], .maskCommand, "tab \(n)"))
                return Outcome(n == 9 && !s.has("n") ? "Last tab." : "Tab \(n).")
            },
            Command("zoom.in", .typing, "Zoom in (make things bigger)",
                    examples: ["zoom in"],
                    say: ["zoom in", "make [the] (text | page | it) bigger", "bigger text"]) { _, ctx in
                try ctx.needAccessibility(for: "zoom")
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                try Keyboard.press(KeyCombo.make(kVK_ANSI_Equal, .maskCommand, "zoom in"))
                return Outcome("Zoomed in.")
            },
            Command("zoom.out", .typing, "Zoom out (make things smaller)",
                    examples: ["zoom out"],
                    say: ["zoom out", "make [the] (text | page | it) smaller", "smaller text"]) { _, ctx in
                try ctx.needAccessibility(for: "zoom")
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                try Keyboard.press(KeyCombo.make(kVK_ANSI_Minus, .maskCommand, "zoom out"))
                return Outcome("Zoomed out.")
            },
            Command("zoom.reset", .typing, "Back to actual size",
                    examples: ["actual size"],
                    say: ["(actual | normal | default) size", "reset [the] zoom"]) { _, ctx in
                try ctx.needAccessibility(for: "zoom")
                if let app = ctx.frontApp { try await Do.bringForward(app, ctx) }
                try Keyboard.press(KeyCombo.make(kVK_ANSI_0, .maskCommand, "actual size"))
                return Outcome("Actual size.")
            },
            Command("where", .reading, "Say which app and window are in front",
                    examples: ["what app is this", "where am I"],
                    say: ["(what | which) (app | application | program | window) is this", "where am i", "what am i looking at"]) { _, ctx in
                guard let app = ctx.frontApp else { return Outcome("No app is in front.") }
                var line = "You're in \(app.localizedName ?? "an app")"
                if AXIsProcessTrusted(), let title = AXNode.application(app.processIdentifier).focusedWindow?.title { line += ", in the window “\(title)”" }
                return Outcome(line + ".")
            },
            Command("missionControl", .windows, "Show all windows (Mission Control)",
                    examples: ["show all windows"],
                    say: ["(show | open) [all] [the] windows", "(show | open) mission control", "mission control"]) { _, _ in
                let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
                guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("Mission Control didn't open.") }
                return Outcome("")
            },
        ]
    }
}

/// Commands that use Apple Intelligence directly (on-device, macOS 26+).
enum IntelligenceCommands {
    static var all: [Command] {
        [
            Command("ai.ask", .intelligence, "Ask Apple Intelligence a question (answers may be wrong)",
                    examples: ["ask how far away is the moon", "ask apple intelligence for a dinner idea"],
                    say: ["ask [apple intelligence | intelligence | the ai] [about | for] {question}"]) { s, ctx in
                ctx.progress("Asking Apple Intelligence…")
                return Outcome(try await AppleIntelligence.shared.answer(s.text("question") ?? ""))
            },
            Command("ai.summarize", .intelligence, "Summarise the selected text",
                    examples: ["summarize this", "summarize the selected text"],
                    say: ["(summarize | summarise | sum up) [the | this | that] [selection | selected text | text]",
                          "give me [a | the] summary [of this]", "tldr", "tl dr"]) { _, ctx in
                let text = try await Reader.selectedText(in: ctx.frontApp)
                ctx.progress("Summarising…")
                return Outcome(try await AppleIntelligence.shared.summarize(text))
            },
            Command("ai.explain", .intelligence, "Explain the selected text in plain words",
                    examples: ["explain this"],
                    say: ["explain [the | this | that] [selection | selected text | text | to me]", "what does this mean"]) { _, ctx in
                let text = try await Reader.selectedText(in: ctx.frontApp)
                ctx.progress("Reading it…")
                return Outcome(try await AppleIntelligence.shared.explain(text))
            },
            Command("ai.translate", .intelligence, "Translate the selected text",
                    examples: ["translate this to Spanish"],
                    say: ["translate [the | this | that] [selection | selected text | text] (to | into) {language}"]) { s, ctx in
                let text = try await Reader.selectedText(in: ctx.frontApp)
                let language = s.text("language") ?? "English"
                ctx.progress("Translating…")
                let result = try await AppleIntelligence.shared.translate(text, into: language)
                return Outcome(result, readAloud: result)
            },
        ]
    }
}

/// Your own shortcuts, and reading the page in front of you.
enum PersonalCommands {
    /// Page text from the screen, or (for browsers that hide it) the fetched page, with permission.
    @MainActor
    static func pageText(_ ctx: ActionContext) async throws -> String {
        try ctx.needAccessibility(for: "read the page")
        let app = try Do.requireFront(ctx)
        ctx.progress("Reading the page…")
        do {
            return try await Reader.pageText(in: app)
        } catch let need as Reader.PageNeedsFetch {
            try await Web.permitFetch(ctx, from: need.url.host ?? "the page")
            ctx.progress("Fetching \(need.url.host ?? "the page")…")
            let gist = try await Web.gist(of: need.url)
            return gist.spoken
        }
    }

    static var all: [Command] {
        [
            Command("my.teach", .larkhand, "Make your own voice shortcut",
                    examples: ["when I say good morning do open Mail then open Calendar"],
                    say: ["when i say {trigger} (do | run | then | you should | please) {action}",
                          "(add | make | create) a shortcut [called | named] {trigger} (that does | to do | for) {action}"]) { s, _ in
                let trigger = s.text("trigger") ?? "", action = s.text("action") ?? ""
                switch MyCommands.shared.add(trigger: trigger, action: action) {
                case .success(let sc): return Outcome("Got it. When you say “\(sc.trigger)”, I'll \(sc.action).")
                case .failure(.actionNotUnderstood): throw LarkhandError.notFound("I don't know how to “\(action)”, so I can't make that shortcut.")
                case .failure(.loops): throw LarkhandError.cannotDo("A shortcut can't run itself.")
                case .failure(.empty): throw LarkhandError.cannotDo("Say it like: when I say good morning, do open Mail.")
                }
            },
            Command("my.forget", .larkhand, "Remove one of your shortcuts",
                    examples: ["forget the shortcut good morning"],
                    say: ["(forget | delete | remove) [the | my] (shortcut | command) [called | named | for] {trigger}"]) { s, _ in
                let t = s.text("trigger") ?? ""
                return Outcome(MyCommands.shared.remove(trigger: t) ? "Forgot “\(t)”." : "You don't have a shortcut called “\(t)”.")
            },
            Command("my.list", .larkhand, "List your shortcuts",
                    examples: ["what are my shortcuts"],
                    say: ["(what are | list | show | tell me) [all] my (shortcuts | custom commands)"]) { _, _ in
                let list = MyCommands.shared.shortcuts
                guard !list.isEmpty else { return Outcome("You haven't made any shortcuts yet. Try: when I say good morning, do open Mail.") }
                return Outcome(list.map { "“\($0.trigger)” → \($0.action)" }.joined(separator: ". ") + ".")
            },

            Command("page.read", .reading, "Read the web page (or document) in front of you aloud",
                    examples: ["read this page", "read the article to me"],
                    say: ["read [me] [this | the] (page | article | web page | website | document) [to me | aloud | out loud]"]) { _, ctx in
                let text = try await pageText(ctx)
                let preview = text.count > 140 ? String(text.prefix(140)) + "…" : text
                return Outcome(preview, readAloud: String(text.prefix(12_000)))
            },
            Command("page.summarize", .intelligence, "Summarise the web page (or document) in front of you",
                    examples: ["summarize this page", "sum up the article"],
                    say: ["(summarize | summarise | sum up | give me the gist of) [this | the] (page | article | web page | website | document)",
                          "what's this (page | article) about", "what is this (page | article) about"]) { _, ctx in
                let text = try await pageText(ctx)
                ctx.progress("Summarising…")
                return Outcome(try await AppleIntelligence.shared.summarize(text))
            },
        ]
    }
}

/// Reading what's on screen: all of it, the window, under the pointer, or what can be clicked.
enum ScreenCommands {
    static var all: [Command] {
        [
            Command("screen.read", .reading, "Read all the text on the screen aloud (needs Screen Recording)",
                    examples: ["read the screen", "what's on my screen"],
                    say: ["read [me] [the | my | everything on the | what's on the | what's on my] screen [to me | aloud | out loud]",
                          "(what's | what is) on [the | my] screen"]) { _, ctx in
                ctx.progress("Reading the screen…")
                let text = ScreenText.join(try await ScreenText.read())
                guard !text.isEmpty else { return Outcome("I don't see any text on the screen.") }
                return Outcome(text.count > 140 ? String(text.prefix(140)) + "…" : text, readAloud: String(text.prefix(8000)))
            },
            Command("screen.summarize", .intelligence, "Summarise what's on the screen (Apple Intelligence + Screen Recording)",
                    examples: ["summarize my screen"],
                    say: ["(summarize | summarise | sum up | describe) [the | my | what's on the | what's on my] screen"]) { _, ctx in
                ctx.progress("Reading the screen…")
                let text = ScreenText.join(try await ScreenText.read())
                guard !text.isEmpty else { return Outcome("I don't see any text on the screen.") }
                ctx.progress("Summarising…")
                return Outcome(try await AppleIntelligence.shared.summarize(text))
            },
            Command("screen.window", .reading, "Read the front window's text aloud",
                    examples: ["read this window"],
                    say: ["read [me] [this | the | the front | the current] window [to me | aloud | out loud]"]) { _, ctx in
                try ctx.needAccessibility(for: "read the window")
                let app = try Do.requireFront(ctx)
                let pid = app.processIdentifier
                var text = await Task.detached { PageText.collect(pid: pid) }.value.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.count < 20, ScreenText.allowed {
                    // The app hides its text from Accessibility: read the window's pixels instead.
                    let region = (try? WindowControl.window(of: app))?.frame
                    text = ScreenText.join(try await ScreenText.read(region: region))
                }
                guard !text.isEmpty else { throw LarkhandError.notFound("I couldn't find text in \(Do.appName(app))'s window.") }
                return Outcome(text.count > 140 ? String(text.prefix(140)) + "…" : text, readAloud: String(text.prefix(8000)))
            },
            Command("screen.pointer", .reading, "Say what's under the mouse pointer",
                    examples: ["what's under the mouse", "what am I pointing at"],
                    say: ["(what's | what is) under [the | my] (mouse | pointer | cursor)", "read [what's] under the (mouse | pointer | cursor)",
                          "what am i pointing at", "what's this button", "what is this button"]) { _, ctx in
                try ctx.needAccessibility(for: "read under the pointer")
                if let d = PointerReader.describe() { return Outcome(d) }
                if ScreenText.allowed {
                    let p = ScreenText.currentPointer()
                    let lines = try await ScreenText.read(region: CGRect(x: p.x - 160, y: p.y - 40, width: 320, height: 80))
                    if let nearest = lines.min(by: { hypot($0.frame.midX - p.x, $0.frame.midY - p.y) < hypot($1.frame.midX - p.x, $1.frame.midY - p.y) }) {
                        return Outcome(nearest.text)
                    }
                }
                return Outcome("There's nothing with a name under the pointer.")
            },
            Command("screen.controls", .reading, "List the buttons, tabs and boxes you can use in the front window",
                    examples: ["what can I click", "read the buttons"],
                    say: ["what can i (click | press | do here)", "(read | list | show) [me] [the | all the] (buttons | controls | options)",
                          "what (buttons | options | controls) are (there | here | on the screen)"]) { _, ctx in
                try ctx.needAccessibility(for: "list buttons")
                let app = try Do.requireFront(ctx)
                let pid = app.processIdentifier
                guard let names = await Task.detached(operation: { UIFinder.listControls(pid: pid) }).value else {
                    return Outcome("\(Do.appName(app)) has no window open.")
                }
                guard !names.isEmpty else {
                    return Outcome("\(Do.appName(app)) doesn't show its buttons to Accessibility. With Screen Recording on, I can still click words I read on the screen.")
                }
                return Outcome("In \(Do.appName(app)): " + names.joined(separator: ", ") + ".")
            },
            Command("screen.find", .reading, "Find words on the screen and move the pointer to them",
                    examples: ["find the word library on screen", "where is settings on the screen"],
                    say: ["(find | where is | where's | show me | point to) [the word | the words] {text} on [the] screen",
                          "move [the] (mouse | pointer | cursor) to {text}"]) { s, ctx in
                let wanted = s.text("text") ?? ""
                ctx.progress("Reading the screen…")
                let lines = try await ScreenText.read()
                guard let spot = ScreenText.locate(wanted, in: lines) else { throw LarkhandError.notFound("I don't see “\(wanted)” on the screen.") }
                let p = CGPoint(x: spot.frame.midX, y: spot.frame.midY)
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                return Outcome("The pointer is on “\(spot.label)”. Say “click” to click it.")
            },
            Command("click.here", .clicking, "Click where the pointer is", risk: .changes,
                    examples: ["click here", "click"],
                    say: ["click [it | here | there | that]", "double click [it | here | there | that]"]) { s, ctx in
                try ctx.needAccessibility(for: "click")
                try await ctx.approve(.changes, "Click where the pointer is?")
                let p = ScreenText.currentPointer()
                _ = Pointer.click(at: p)
                if s.utterance.keys.first == "double" { try await ctx.pause(0.08); _ = Pointer.click(at: p) }
                return Outcome("Clicked.")
            },
        ]
    }
}
