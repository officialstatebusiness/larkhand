import XCTest
@testable import Larkhand

@MainActor
final class DailyExtrasTests: XCTestCase {
    private var suite = ""
    private var store: UserDefaults!
    private var folder: URL!

    override func setUp() async throws {
        suite = "larkhand-daily-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    func testVoiceWords() {
        let e = Extras(store: store)
        e.lists = true; e.whereWasI = true; e.wordCount = true; e.curtain = true
        func read(_ s: String) -> ExtraIntent? { ExtraIntent.read(s, extras: e) }
        XCTAssertEqual(read("Larkhand add oat milk to my shopping list"), .listAdd("oat milk", .shopping))
        XCTAssertEqual(read("put call the bank on the to do list"), .listAdd("call the bank", .todo))
        XCTAssertEqual(read("add eggs to my to-do list"), .listAdd("eggs", .todo))
        XCTAssertEqual(read("tick off oat milk"), .listTick("oat milk", nil))
        XCTAssertEqual(read("check off eggs on my shopping list"), .listTick("eggs", .shopping))
        XCTAssertEqual(read("tick eggs off"), .listTick("eggs", nil))
        XCTAssertEqual(read("cross eggs off my shopping list"), .listTick("eggs", .shopping))
        XCTAssertEqual(read("what's on my shopping list"), .listRead(.shopping))
        XCTAssertEqual(read("read my to do list"), .listRead(.todo))
        XCTAssertEqual(read("remove ticked items"), .removeTicked)
        XCTAssertNil(read("add milk"))
        XCTAssertNil(read("check the weather"))
        XCTAssertEqual(read("where was I"), .whereWasI)
        XCTAssertEqual(read("how many words is this"), .countWords)
        XCTAssertEqual(read("cover my screen"), .curtain(true))
        XCTAssertEqual(read("larkhand uncover"), .curtain(false))
    }

    func testRepeatAndHeardAreOptIn() {
        let e = Extras(store: store)
        XCTAssertNil(ExtraIntent.read("say that again", extras: e))
        XCTAssertNil(ExtraIntent.read("what did you hear", extras: e))
        e.sayAgain = true; e.whatHeard = true
        XCTAssertEqual(ExtraIntent.read("Larkhand say that again", extras: e), .sayAgain)
        XCTAssertEqual(ExtraIntent.read("what did you hear", extras: e), .whatHeard)
        XCTAssertNil(ExtraIntent.read("do that again", extras: e))
    }

    func testLists() throws {
        let s = ListStore(folder: folder)
        XCTAssertEqual(try s.add("oat milk, eggs.", to: .shopping), ["oat milk", "eggs"])
        _ = try s.add("almond milk", to: .shopping)
        XCTAssertEqual(try s.tick("milk", on: nil), .several(["oat milk", "almond milk"]))
        XCTAssertEqual(try s.tick("Eggs", on: .todo), .notFound)
        XCTAssertEqual(try s.tick("Eggs", on: nil), .done("eggs"))
        XCTAssertEqual(try s.tick("eggs", on: nil), .notFound)
        XCTAssertEqual(ListStore(folder: folder).items, s.items)
        XCTAssertEqual(try s.removeTicked(), 1)
        XCTAssertEqual(ListStore(folder: folder).list(.shopping).map(\.text), ["oat milk", "almond milk"])
        try Data("broken".utf8).write(to: s.file)
        let damaged = ListStore(folder: folder)
        XCTAssertThrowsError(try damaged.add("tea", to: .shopping))
        XCTAssertEqual(try String(contentsOf: s.file, encoding: .utf8), "broken")
    }

    func testLastPlace() throws {
        let page = URL(string: "https://example.com/a")!
        let e = Extras(store: store)
        e.remember(page)
        XCTAssertNil(e.lastPlace)                       // switch off: nothing is noted
        e.whereWasI = true
        e.remember(page, at: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(Extras(store: store).lastPlace?.url, page)
        let doc = LastPlace.Found(url: URL(fileURLWithPath: "/Users/x/Documents/a.pdf"), date: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(LastPlace.choose(e.lastPlace, doc) { _ in true }, doc)
        XCTAssertEqual(LastPlace.choose(e.lastPlace, doc) { !$0.isFileURL }?.url, page)
        for bad in ["/Users/x/a.command", "/Users/x/a.sh", "/Users/x/a.app", "/Users/x/a.mp4", "/Users/x/Library/a.pdf", "/Users/x/.a/b.txt"] {
            XCTAssertFalse(LastPlace.isDocument(URL(fileURLWithPath: bad)), bad)
        }
        XCTAssertTrue(LastPlace.isDocument(URL(fileURLWithPath: "/Users/x/notes.txt")))
        e.whereWasI = false
        XCTAssertNil(e.lastPlace)                       // switching off forgets it
    }

    func testWordCount() {
        XCTAssertEqual(WordCount.words("It's a test, isn't it?"), 5)
        XCTAssertEqual(WordCount.report("one"), "1 word. Under a minute to read.")
        XCTAssertEqual(WordCount.report(String(repeating: "word ", count: 600)), "600 words. About 3 minutes to read.")
    }

    func testSumCardUsesTheCalculator() {
        let i = Interpreter(registry: BuiltIns.registry())
        for (said, id) in [("what's 12 times 7", "calc"), ("convert 5 miles to kilometers", "convert")] {
            guard case .steps(let s) = i.understand(said) else { return XCTFail(said) }
            XCTAssertEqual(s.first?.command.id, id)
        }
        XCTAssertEqual(SumCard.text(actions: ["calc"], message: "That's 84.", ok: true), "84")
        XCTAssertNil(SumCard.text(actions: ["vol.up"], message: "Louder.", ok: true))
        XCTAssertNil(SumCard.text(actions: ["calc"], message: "No.", ok: false))
    }

    func testCurtainGesture() {
        var g = CurtainGesture()
        let still = CGPoint(x: 0.5, y: 0.5)
        XCTAssertFalse(g.read(open: true, at: still, time: 0))
        XCTAssertFalse(g.read(open: true, at: still, time: 1))
        XCTAssertFalse(g.read(open: true, at: CGPoint(x: 0.7, y: 0.5), time: 1.6))   // moved: a flick
        XCTAssertFalse(g.read(open: true, at: still, time: 2))
        XCTAssertTrue(g.read(open: true, at: still, time: 3.6))
        XCTAssertFalse(g.read(open: true, at: still, time: 6))                       // once only
        XCTAssertFalse(g.read(open: false, at: still, time: 6.2))                    // a blink does not re-arm
        XCTAssertFalse(g.read(open: true, at: still, time: 8))
        XCTAssertFalse(g.read(open: false, at: still, time: 9))
        XCTAssertFalse(g.read(open: true, at: still, time: 10))
        XCTAssertTrue(g.read(open: true, at: still, time: 11.6))
    }

    func testNudge() {
        XCTAssertEqual(Extras(store: store).nudgeMinutes, 30)
        XCTAssertEqual(NudgeKind.number(0), .eyes)
        XCTAssertEqual(NudgeKind.number(1), .stretch)
    }
}
