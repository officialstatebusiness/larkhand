import AppKit

enum WebCommands {
    static var all: [Command] {
        [
            Command("web.open", .web, "Open a website in your browser",
                    examples: ["go to apple dot com", "open the website wikipedia dot org", "visit example.com"],
                    say: ["(open | go to | visit | show | load | pull up) [the] (website | site | web site | web page | page | url) {site}",
                          "(visit | browse to | navigate to) {site}",
                          "(open | go to | visit | pull up) {site} dot {tld}"]) { s, ctx in
                let spoken = s.text(from: "site", through: "tld") ?? s.text("site") ?? ""
                guard let url = Web.address(from: spoken) else { throw LarkhandError.notFound("“\(spoken)” doesn't look like a web address.") }
                try await ctx.approve(.harmless, "Open \(url.host ?? spoken)?")
                try Web.open(url)
                return Outcome("Opening \(url.host ?? spoken).")
            },

            Command("web.search", .web, "Search the web (in your browser, with the search engine from Settings)",
                    examples: ["search for pasta recipes", "look up the population of Peru"],
                    say: ["(search | look up | google) [for] {query}",
                          "search (the web | online | the internet) for {query}",
                          "(do a | run a) (search | web search) for {query}"]) { s, ctx in
                let query = s.text("query") ?? ""
                guard let url = ctx.settings.searchEngine.url(for: query) else { throw LarkhandError.cannotDo("Couldn't build that search.") }
                try await ctx.approve(.harmless, "Search the web for “\(query)”?")
                try Web.open(url)
                return Outcome("Searching for “\(query)”.")
            },

            Command("web.read", .web, "Fetch a web page and read its title and opening paragraphs",
                    examples: ["read the website example dot com", "summarize the page apple dot com"],
                    say: ["(read | summarize | summarise | fetch) [me] [the] (website | site | web page | page) {site}",
                          "what does [the] (website | site | page) {site} say"]) { s, ctx in
                let spoken = s.text("site") ?? ""
                guard let url = Web.address(from: spoken) else { throw LarkhandError.notFound("“\(spoken)” doesn't look like a web address.") }
                try await Web.permitFetch(ctx, from: url.host ?? spoken)
                ctx.progress("Fetching \(url.host ?? spoken)…")
                let gist = try await Web.gist(of: url)
                return Outcome(gist.title, readAloud: gist.spoken)
            },

            Command("web.weather", .web, "Current weather and today's forecast (online, when allowed)",
                    examples: ["what's the weather", "weather in Chicago", "how's the weather in Tokyo today"],
                    say: ["(what's | what is | how's | how is) the weather [like] [(in | at | for) {place}] [today | right now | now]",
                          "weather [(in | at | for) {place}] [today | right now | now]",
                          "(what's | what is) the (forecast | temperature) [(in | at | for) {place}] [today]"]) { s, ctx in
                let place = s.text("place") ?? ctx.settings.homePlace
                guard !place.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw LarkhandError.notFound("Where? Say “weather in Paris”, or set a home place in Settings.")
                }
                try await Web.permitFetch(ctx, from: "open-meteo.com")
                ctx.progress("Checking the weather…")
                return Outcome(try await Web.weather(at: place))
            },
        ]
    }
}

enum ReadingCommands {
    static var all: [Command] {
        [
            Command("read.selection", .reading, "Read the selected text aloud",
                    examples: ["read this", "read the selected text"],
                    say: ["read [me] [the | this | that] (selection | selected text | highlighted text | text)",
                          "read (this | that | it) [to me] [out loud | aloud]", "what does (this | that) say"]) { _, ctx in
                let text = try await Reader.selectedText(in: ctx.frontApp)
                let preview = text.count > 120 ? String(text.prefix(120)) + "…" : text
                return Outcome(preview, readAloud: text)
            },
            Command("read.notifications", .reading, "Read notifications that are on screen",
                    examples: ["read my notifications"],
                    say: ["read [me] [my | the] notifications", "(what are | any | do i have any) [new] [my] notifications",
                          "what notifications do i have"]) { _, ctx in
                try ctx.needAccessibility(for: "read notifications")
                let list = try Reader.visibleNotifications()
                guard !list.isEmpty else {
                    return Outcome("No notifications are showing. Open Notification Center (click the clock) and ask again.")
                }
                let spoken = list.prefix(8).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                return Outcome("\(list.count) notification\(list.count == 1 ? "" : "s").", readAloud: spoken)
            },
        ]
    }
}

enum LarkhandCommands {
    static var all: [Command] {
        [
            Command("k.pause", .larkhand, "Stop listening until you resume (kill switch: ⌃⌥Esc)",
                    examples: ["stop listening", "go to sleep"],
                    say: ["(stop | pause) listening", "go to sleep", "pause (yourself | larkhand | voice control)",
                          "turn [yourself] off", "goodbye"]) { _, ctx in
                ctx.controls?.pauseListening()
                return Outcome("Paused. Click the menu bar icon or press your talk shortcut to wake me.")
            },
            Command("k.hush", .larkhand, "Stop talking",
                    examples: ["stop", "be quiet"],
                    say: ["stop [talking | reading | speaking | that]", "(be quiet | quiet | hush | shut up | enough | silence)"]) { _, ctx in
                ctx.controls?.stopSpeaking()
                return Outcome("")
            },
            Command("k.help", .larkhand, "Show everything you can say",
                    examples: ["what can you do", "help"],
                    say: ["help [me]", "what can (you do | i say)", "(show | list) [me] [the | all] [your] commands",
                          "what are [the | your] commands"]) { _, ctx in
                ctx.controls?.showCommands()
                return Outcome("Here's what I can do.")
            },
            Command("k.history", .larkhand, "Show what you've asked recently",
                    examples: ["show history"],
                    say: ["(show | open) [me] [the | my] [command] history", "what did i (say | ask) [before | earlier | last]"]) { _, ctx in
                ctx.controls?.showHistory()
                return Outcome("Here's your history.")
            },
            Command("k.settings", .larkhand, "Open Larkhand's settings",
                    examples: ["open your settings"],
                    say: ["(open | show) (your | larkhand | larkhand's | voice) (settings | preferences | options)",
                          "larkhand (settings | preferences)"]) { _, ctx in
                ctx.controls?.showSettings()
                return Outcome("Opening settings.")
            },
            Command("k.repeat", .larkhand, "Say the last reply again",
                    examples: ["say that again"],
                    say: ["(repeat | say) that [again]", "say it again", "what did you say", "come again", "pardon"]) { _, ctx in
                guard let last = ctx.controls?.lastReply, !last.isEmpty else { return Outcome("I haven't said anything yet.") }
                return Outcome(last)
            },
            Command("k.cancel", .larkhand, "Never mind",
                    examples: ["never mind", "cancel"],
                    say: ["(cancel | never mind | nevermind | forget it | nothing | ignore that | ignore me | no)"]) { _, _ in
                Outcome("Okay.")
            },
            Command("k.hello", .larkhand, "Check that Larkhand is listening",
                    examples: ["are you there"],
                    say: ["(are you there | are you listening | can you hear me | hello | hi | test | testing)"]) { _, _ in
                Outcome("I'm here.")
            },
        ]
    }
}

/// Every built-in command, in one registry.
enum BuiltIns {
    static func registry() -> CommandRegistry {
        let r = CommandRegistry()
        r.add(AppCommands.all)
        r.add(BareAppCommands.all)
        r.add(WindowCommands.all)
        r.add(SystemCommands.all)
        r.add(FileCommands.all)
        r.add(TypingCommands.all)
        r.add(ClickCommands.all)
        r.add(WebCommands.all)
        r.add(ReadingCommands.all)
        r.add(HelperCommands.all)
        r.add(IntelligenceCommands.all)
        r.add(PersonalCommands.all)
        r.add(ScreenCommands.all)
        r.add(LarkhandCommands.all)
        r.add(GestureCommands.all)
        return r
    }
}
