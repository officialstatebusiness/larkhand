import XCTest
@testable import Larkhand

/// Checks that everyday sentences turn into the right actions with the right details.
@MainActor
final class UnderstandingTests: XCTestCase {
    private let interpreter = Interpreter(registry: BuiltIns.registry())

    /// "id(slot=value, …) → id(…)" for compact assertions.
    private func plan(_ text: String) -> String {
        switch interpreter.understand(text) {
        case .nothing: return "nothing"
        case .notUnderstood: return "?"
        case .steps(let steps):
            return steps.map { s in
                let slots = s.slots.spans.keys.sorted().map { "\($0)=\(s.slots.text($0) ?? "")" }.joined(separator: ", ")
                return slots.isEmpty ? s.command.id : "\(s.command.id)(\(slots))"
            }.joined(separator: " → ")
        }
    }

    // MARK: The six core flows

    func testOpenApp() {
        XCTAssertEqual(plan("open Safari"), "app.open(app=Safari)")
        XCTAssertEqual(plan("Hey Larkhand, could you launch the Calculator app please"), "app.open(app=Calculator)")
        XCTAssertEqual(plan("start text edit"), "app.open(app=text edit)")
    }

    func testSwitchWindow() {
        XCTAssertEqual(plan("switch to Mail"), "app.switch(app=Mail)")
        XCTAssertEqual(plan("next window"), "win.next")
        XCTAssertEqual(plan("switch to the window called Budget 2026"), "win.switchTitle(title=Budget 2026)")
        XCTAssertEqual(plan("move this window to the left half"), "win.place(where=left half)")
        XCTAssertEqual(plan("move the window to the next display"), "win.nextDisplay")
        XCTAssertEqual(plan("minimize"), "win.minimize")
    }

    func testSetVolume() {
        XCTAssertEqual(plan("set volume to 40"), "vol.set(n=40)")
        XCTAssertEqual(plan("set the volume to fifty percent"), "vol.set(n=fifty percent)")
        XCTAssertEqual(plan("volume seventy five"), "vol.set(n=seventy five)")
        XCTAssertEqual(plan("turn the volume up by 20"), "vol.up(n=20)")
        XCTAssertEqual(plan("louder"), "vol.up")
        XCTAssertEqual(plan("mute"), "vol.mute")
    }

    func testCreateFolder() {
        XCTAssertEqual(plan("create a folder called Taxes"), "folder.create(name=Taxes)")
        XCTAssertEqual(plan("make a new folder named Summer Trip in documents"), "folder.create(name=Summer Trip, place=documents)")
        XCTAssertEqual(plan("new folder"), "folder.create")
        XCTAssertEqual(plan("open the downloads folder"), "folder.open(folder=downloads)")
        XCTAssertEqual(plan("move the selected files to the trash"), "files.trash")
    }

    func testOpenWebsite() {
        XCTAssertEqual(plan("go to the website apple dot com"), "web.open(site=apple dot com)")
        XCTAssertEqual(plan("visit example.org"), "web.open(site=example.org)")
    }

    func testSearch() {
        XCTAssertEqual(plan("search for pasta recipes"), "web.search(query=pasta recipes)")
        XCTAssertEqual(plan("look up the population of Peru"), "web.search(query=the population of Peru)")
    }

    // MARK: The rest

    func testChains() {
        XCTAssertEqual(plan("open notes then type shopping list"), "app.open(app=notes) → type.text(text=shopping list)")
        XCTAssertEqual(plan("open safari and go to the website apple dot com"), "app.open(app=safari) → web.open(site=apple dot com)")
        // "then" inside dictation stays typed unless a command follows it.
        XCTAssertEqual(plan("type first we eat then we sleep"), "type.text(text=first we eat then we sleep)")
        XCTAssertEqual(plan("type hello then press enter"), "type.text(text=hello) → key.press(keys=enter)")
    }

    func testTypingKeepsItsWords() {
        XCTAssertEqual(plan("type I'll be there now"), "type.text(text=I'll be there now)")
        XCTAssertEqual(plan("type please call me"), "type.text(text=please call me)")
    }

    func testKeysAndClicks() {
        XCTAssertEqual(plan("press command shift t"), "key.press(keys=command shift t)")
        XCTAssertEqual(plan("click the Reply button"), "click(target=the Reply button)")
        XCTAssertEqual(plan("choose Save As from the File menu"), "menu.choose(item=Save As, menu=File)")
        XCTAssertEqual(plan("select all"), "key.selectAll")
        XCTAssertEqual(plan("close this tab"), "key.closeTab")
        XCTAssertEqual(plan("close this window"), "win.close")
        XCTAssertEqual(plan("quit Safari"), "app.quit(app=Safari)")
        XCTAssertEqual(plan("force quit Preview"), "app.forceQuit(app=Preview)")
    }

    func testSystemAndReading() {
        XCTAssertEqual(plan("set brightness to 60"), "bright.set(n=60)")
        XCTAssertEqual(plan("dim the screen"), "bright.down")
        XCTAssertEqual(plan("turn on dark mode"), "sys.dark")
        XCTAssertEqual(plan("what's the weather in Chicago"), "web.weather(place=Chicago)")
        XCTAssertEqual(plan("what's the weather"), "web.weather")
        XCTAssertEqual(plan("read this"), "read.selection")
        XCTAssertEqual(plan("read my notifications"), "read.notifications")
        XCTAssertEqual(plan("what time is it"), "info.time")
        XCTAssertEqual(plan("stop listening"), "k.pause")
        XCTAssertEqual(plan("what can you do"), "k.help")
        XCTAssertEqual(plan("open your settings"), "k.settings")
        XCTAssertEqual(plan("open settings"), "app.open(app=settings)")
    }

    func testUnknownGetsSuggestion() {
        guard case .notUnderstood(_, let suggestion) = interpreter.understand("opn safaree") else { return XCTFail() }
        XCTAssertNotNil(suggestion)
    }

    func testEveryExampleIsUnderstood() {
        for c in interpreter.registry.commands {
            for e in c.examples {
                guard case .steps(let steps) = interpreter.understand(e) else { XCTFail("Example not understood: “\(e)”"); continue }
                XCTAssertEqual(steps.first?.command.id, c.id, "“\(e)” went to \(steps.first?.command.id ?? "-")")
            }
        }
    }
}

final class WordsTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(NumberWords.parse(["50"]), 50)
        XCTAssertEqual(NumberWords.parse(["50%"]), 50)
        XCTAssertEqual(NumberWords.parse(["fifty", "percent"]), 50)
        XCTAssertEqual(NumberWords.parse(["seventy", "five"]), 75)
        XCTAssertEqual(NumberWords.parse(["twenty-five"]), 25)
        XCTAssertEqual(NumberWords.parse(["a", "hundred"]), 100)
        XCTAssertEqual(NumberWords.parse(["one", "hundred", "and", "five"]), 105)
        XCTAssertEqual(NumberWords.parse(["half"]), 50)
        XCTAssertEqual(NumberWords.parse(["max"]), 100)
        XCTAssertNil(NumberWords.parse(["loud"]))
        XCTAssertNil(NumberWords.parse(["to"]))
    }

    func testPhraseNotation() {
        let p = Phrase("(open | launch) [the] {app} [app]")
        XCTAssertEqual(p.sequences.count, 8)
        let m = p.match(Utterance("launch the Photo Booth app"))
        XCTAssertNotNil(m)
        XCTAssertEqual(m?.slots["app"], 2..<4)
        XCTAssertNil(p.match(Utterance("close Safari")))
    }

    func testOriginalTextKept() {
        let u = Utterance("Type Hello, World!")
        XCTAssertEqual(u.keys, ["type", "hello", "world"])
        XCTAssertEqual(u.original(1..<3), "Hello, World")
    }

    func testWakeWordVariants() {
        let w = WakeWord(name: "larkhand", threshold: 0.8, requireHey: false)
        for heard in ["larkhand", "larkand", "larchand", "larkhands"] {
            XCTAssertTrue(w.isName(heard), heard)
        }
        for other in ["lakeland", "landmark", "marking", "listen", "lark", "hand"] {
            XCTAssertFalse(w.isName(other), other)
        }
        XCTAssertFalse(w.isName("larkham"), "too loose for the stricter setting")
        XCTAssertTrue(WakeWord(threshold: 0.7).isName("larkham"), "close enough when sensitivity is turned up")
        XCTAssertEqual(w.locate(in: ["hey", "larkhand", "open", "notes"]), 2)
        XCTAssertEqual(w.locate(in: ["hey", "lark", "hand", "open", "notes"]), 3)
        XCTAssertNil(w.locate(in: ["my", "left", "hand", "hurts"]))
        XCTAssertNil(w.locate(in: ["turn", "on", "hand", "control"]))
        let strict = WakeWord(name: "larkhand", threshold: 0.8, requireHey: true)
        XCTAssertNil(strict.locate(in: ["lark", "hand", "glasses"]))
        XCTAssertEqual(strict.locate(in: ["hey", "larkhand", "mute"]), 2)
        XCTAssertEqual(w.strip(from: Utterance("Hey lark hand, open notes")).keys, ["open", "notes"])
        XCTAssertEqual(w.strip(from: Utterance("hand control on")).keys, ["hand", "control", "on"])
    }

    func testFuzzyFit() {
        XCTAssertEqual(Wording.fit(spoken: "safari", name: "Safari"), 1)
        XCTAssertGreaterThan(Wording.fit(spoken: "text edit", name: "TextEdit"), 0.9)
        XCTAssertGreaterThan(Wording.fit(spoken: "system settings", name: "System Settings"), 0.9)
        XCTAssertGreaterThan(Wording.fit(spoken: "save", name: "Save As…"), 0.66)
        XCTAssertLessThan(Wording.fit(spoken: "mail", name: "Music"), 0.66)
    }

    func testKeyCombos() {
        XCTAssertEqual(KeyCombo.parse("command shift t")?.flags, [.maskCommand, .maskShift])
        XCTAssertNotNil(KeyCombo.parse("enter"))
        XCTAssertNotNil(KeyCombo.parse("escape"))
        XCTAssertNotNil(KeyCombo.parse("command see"))
        XCTAssertNotNil(KeyCombo.parse("f5"))
        XCTAssertNil(KeyCombo.parse("save"))
    }

    @MainActor
    func testDictationPunctuation() {
        XCTAssertEqual(Keyboard.applyDictationPunctuation("hello comma how are you question mark fine period"),
                       "hello, how are you? Fine.")
        XCTAssertEqual(Keyboard.applyDictationPunctuation("line one new line line two"), "line one\nLine two")
    }
}

@MainActor
final class ActionTests: XCTestCase {
    func testWebAddresses() {
        XCTAssertEqual(Web.address(from: "apple dot com")?.absoluteString, "https://apple.com")
        XCTAssertEqual(Web.address(from: "www.example.org")?.absoluteString, "https://www.example.org")
        XCTAssertEqual(Web.address(from: "wikipedia")?.absoluteString, "https://wikipedia.com")
        XCTAssertEqual(Web.address(from: "news dot example dot co dot uk slash world")?.absoluteString, "https://news.example.co.uk/world")
        XCTAssertNil(Web.address(from: "!!!"))
    }

    func testSearchURL() {
        let url = SearchEngine.duckDuckGo.url(for: "pasta & beans")
        XCTAssertEqual(url?.host, "duckduckgo.com")
        XCTAssertTrue(url?.absoluteString.contains("pasta%20%26%20beans") ?? false)
    }

    func testCreateFolderNeverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("larkhand-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try Files.makeFolder(named: "taxes", in: dir)
        let b = try Files.makeFolder(named: "taxes", in: dir)
        XCTAssertEqual(a.lastPathComponent, "Taxes")
        XCTAssertEqual(b.lastPathComponent, "Taxes 2")
        XCTAssertEqual(Files.cleanName("a/b:c"), "Abc")
    }

    func testWellKnownFolders() {
        XCTAssertEqual(Files.wellKnown("downloads")?.lastPathComponent, "Downloads")
        XCTAssertEqual(Files.wellKnown("my documents folder")?.lastPathComponent, "Documents")
        XCTAssertNil(Files.wellKnown("something else"))
    }

    func testAppCatalogFindsSystemApps() {
        let apps = AppCatalog()
        XCTAssertEqual(apps.find("text edit")?.bundleID, "com.apple.TextEdit")
        XCTAssertEqual(apps.find("calculator")?.bundleID, "com.apple.calculator")
        XCTAssertEqual(apps.find("settings")?.bundleID, "com.apple.systempreferences")
        XCTAssertNil(apps.find("zzqx nonexistent"))
    }

    func testWindowPlacement() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(WindowControl.Placement.leftHalf.rect(in: area, current: .zero), CGRect(x: 0, y: 0, width: 500, height: 800))
        XCTAssertEqual(WindowCommands.placement("the right side of the screen"), .rightHalf)
        XCTAssertEqual(WindowCommands.placement("top left corner"), .topLeft)
    }

    func testRiskyButtonWords() {
        XCTAssertTrue(UIFinder.isRisky("Send"))
        XCTAssertTrue(UIFinder.isRisky("Buy Now"))
        XCTAssertTrue(UIFinder.isRisky("Delete Account"))
        XCTAssertFalse(UIFinder.isRisky("Reply"))
        XCTAssertFalse(UIFinder.isRisky("Sender details"))
    }

    func testConfirmLevelsNeverSkipRisky() {
        for level in ConfirmLevel.allCases { XCTAssertTrue(level.asks(about: .risky)) }
        XCTAssertFalse(ConfirmLevel.standard.asks(about: .changes))
        XCTAssertTrue(ConfirmLevel.careful.asks(about: .changes))
    }

    func testHTMLGist() {
        let html = """
        <html><head><title>Test &amp; Page</title><meta name="description" content="A short page."></head>
        <body><nav><p>Menu menu menu menu menu menu menu menu menu menu menu menu menu menu</p></nav>
        <p>This is the first real paragraph of the page, long enough to count as content.</p></body></html>
        """
        let g = HTMLGist.extract(html, fallbackTitle: "x")
        XCTAssertEqual(g.title, "Test & Page")
        XCTAssertEqual(g.description, "A short page.")
        XCTAssertEqual(g.paragraphs.count, 1)
    }

    func testHistoryKeepsNewestFirst() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("larkhand-hist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let h = History(folder: dir)
        h.add(HistoryEntry(date: Date(), heard: "one", actions: [], result: "", ok: true))
        h.add(HistoryEntry(date: Date(), heard: "two", actions: [], result: "", ok: true))
        XCTAssertEqual(h.entries.first?.heard, "two")
    }

    /// Real volume change, put back afterwards.
    func testVolumeRoundTrip() throws {
        let before = try SoundLevel.get()
        defer { try? SoundLevel.set(before) }
        try SoundLevel.set(23)
        XCTAssertEqual(try SoundLevel.get(), 23, accuracy: 1)
    }
}
