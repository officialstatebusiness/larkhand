import XCTest
@testable import Larkhand

@MainActor
final class ShortcutTests: XCTestCase {
    private func setUpPair() -> (Interpreter, MyCommands) {
        let interpreter = Interpreter(registry: BuiltIns.registry())
        let store = UserDefaults(suiteName: "larkhand-test-\(UUID().uuidString)")!
        let mine = MyCommands(store: store)
        mine.understands = { if case .steps = interpreter.understandBuiltIn($0) { return true } else { return false } }
        interpreter.shortcuts = mine
        return (interpreter, mine)
    }

    private func ids(_ i: Interpreter, _ text: String) -> String {
        if case .steps(let s) = i.understand(text) { return s.map(\.command.id).joined(separator: " → ") }
        return "?"
    }

    func testTeachPhraseKeepsWholeAction() {
        let (i, _) = setUpPair()
        guard case .steps(let s) = i.understand("when I say good morning do open Mail then open Calendar") else { return XCTFail() }
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].command.id, "my.teach")
        XCTAssertEqual(s[0].slots.text("trigger"), "good morning")
        XCTAssertEqual(s[0].slots.text("action"), "open Mail then open Calendar")
    }

    func testShortcutExpands() {
        let (i, mine) = setUpPair()
        if case .failure = mine.add(trigger: "good morning", action: "open Mail then open Calendar") { return XCTFail() }
        XCTAssertEqual(ids(i, "good morning"), "app.open → app.open")
        XCTAssertEqual(ids(i, "Hey Larkhand, good morning please"), "app.open → app.open")
        XCTAssertTrue(mine.remove(trigger: "good morning"))
        XCTAssertEqual(ids(i, "good morning"), "?")
    }

    func testShortcutRules() {
        let (_, mine) = setUpPair()
        XCTAssertEqual(mine.add(trigger: "x", action: "blorp the frobnicator"), .failure(.actionNotUnderstood))
        XCTAssertEqual(mine.add(trigger: "loud", action: "loud"), .failure(.loops))
        XCTAssertEqual(mine.add(trigger: "", action: "mute"), .failure(.empty))
        // A shortcut can't call another shortcut (no loops).
        _ = mine.add(trigger: "quiet time", action: "mute")
        XCTAssertEqual(mine.add(trigger: "bedtime", action: "quiet time"), .failure(.actionNotUnderstood))
    }

    func testPagePhrases() {
        let (i, _) = setUpPair()
        XCTAssertEqual(ids(i, "read this page"), "page.read")
        XCTAssertEqual(ids(i, "summarize this page"), "page.summarize")
        XCTAssertEqual(ids(i, "summarize this"), "ai.summarize")
        XCTAssertEqual(ids(i, "what's this article about"), "page.summarize")
        XCTAssertEqual(ids(i, "read this"), "read.selection")
    }
}

/// Speech recognition mishears made-up names; Larkhand must still find the right app, and never a wrong one.
@MainActor
final class SoundAlikeTests: XCTestCase {
    private func fits(_ spoken: String, _ name: String) -> Bool { AppCatalog.score(spoken: spoken, name: name) >= 0.72 }

    func testMisheardNamesStillMatch() {
        // All real guesses the on-device recognizer produced for made-up names.
        for heard in ["Tweaker room", "tweak crew", "Tweaker", "Tweed guru", "tweak a roo"] {
            XCTAssertTrue(fits(heard, "Tweakaroo"), heard)
        }
        XCTAssertTrue(fits("Kang a roo", "Kangaroo"))
        XCTAssertTrue(fits("text edit", "TextEdit"))
    }

    func testNoFalseMatches() {
        XCTAssertFalse(fits("Twitter", "Weather"))
        XCTAssertFalse(fits("safari", "Zotero"))
        XCTAssertFalse(fits("mail", "Music"))
        XCTAssertFalse(fits("notes", "Photos"))
        XCTAssertFalse(fits("maps", "Mail"))
    }

    func testGuessPickerPrefersInstalledApps() {
        let interpreter = Interpreter(registry: BuiltIns.registry())
        let apps = AppCatalog()
        let picked = GuessPicker.pick(["Open zqxv blorp", "Open Calculator"], interpreter: interpreter, apps: apps)
        XCTAssertEqual(picked, "Open Calculator")
        // The top guess wins when it's already sensible.
        XCTAssertEqual(GuessPicker.pick(["Set the volume to 40", "Set the volume to 14"], interpreter: interpreter, apps: apps), "Set the volume to 40")
    }
}

@MainActor
final class ScreenTests: XCTestCase {
    func testScreenPhrases() {
        let i = Interpreter(registry: BuiltIns.registry())
        func id(_ t: String) -> String { if case .steps(let s) = i.understand(t) { return s.map(\.command.id).joined(separator: " → ") }; return "?" }
        XCTAssertEqual(id("read the screen"), "screen.read")
        XCTAssertEqual(id("what's on my screen"), "screen.read")
        XCTAssertEqual(id("summarize my screen"), "screen.summarize")
        XCTAssertEqual(id("read this window"), "screen.window")
        XCTAssertEqual(id("what's under the mouse"), "screen.pointer")
        XCTAssertEqual(id("what can I click"), "screen.controls")
        XCTAssertEqual(id("where is settings on the screen"), "screen.find")
        XCTAssertEqual(id("click here"), "click.here")
        XCTAssertEqual(id("click library"), "click")
        XCTAssertEqual(id("hey larkhand click library on steam"), "click")
        XCTAssertEqual(id("what's on the clipboard"), "clip.read")
    }

    func testLocateWordsInsideALine() {
        let words: [(String, CGRect)] = [("Store", CGRect(x: 0, y: 0, width: 50, height: 20)),
                                         ("Library", CGRect(x: 60, y: 0, width: 60, height: 20)),
                                         ("Community", CGRect(x: 130, y: 0, width: 90, height: 20))]
        let lines = [ScreenText.Line(text: "Store Library Community", frame: CGRect(x: 0, y: 0, width: 220, height: 20), words: words),
                     ScreenText.Line(text: "Settings", frame: CGRect(x: 0, y: 100, width: 80, height: 20), words: [])]
        let hit = ScreenText.locate("library", in: lines)
        XCTAssertEqual(hit?.label, "Library")
        XCTAssertEqual(hit?.frame.midX, 90)
        XCTAssertEqual(ScreenText.locate("settings", in: lines)?.frame.minY, 100)
        XCTAssertNil(ScreenText.locate("downloads", in: lines))
    }
}
