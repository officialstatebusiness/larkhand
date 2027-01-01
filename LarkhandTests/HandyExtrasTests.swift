import XCTest
@testable import Larkhand

@MainActor
final class HandyExtrasTests: XCTestCase {
    private var suite = ""
    private var store: UserDefaults!

    override func setUp() async throws {
        suite = "larkhand-handy-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws { store.removePersistentDomain(forName: suite) }

    private let said = ["start presenting", "next slide", "previous slide", "stop presenting", "find my pointer",
                        "clip this", "what's switched on", "how do i turn up the volume"]

    func testAllFiveStartOff() {
        let e = Extras(store: store)
        for on in [e.presentWords, e.findPointer, e.saveSelection, e.whatsOn, e.howDoI, e.clickMagnet, e.mouthClick, e.handShapes, e.headPicksScreen, e.eyePointing, e.learnedFlicks, e.handZoom] { XCTAssertFalse(on) }
        for s in said { XCTAssertNil(ExtraIntent.read(s, extras: e), s) }
        XCTAssertTrue(e.switchedOn.isEmpty)
    }

    func testTheirWords() {
        let e = Extras(store: store)
        e.presentWords = true; e.findPointer = true; e.saveSelection = true; e.whatsOn = true; e.howDoI = true
        let want: [ExtraIntent] = [.startShow, .slide(true), .slide(false), .stopShow, .findPointer,
                                   .saveSelection, .whatsOn, .howDoI("turn up the volume")]
        for (s, intent) in zip(said, want) { XCTAssertEqual(ExtraIntent.read("larkhand " + s, extras: e), intent, s) }
        XCTAssertNil(ExtraIntent.read("next slide", extras: e, dictating: true), "dictated words are only words")
        XCTAssertNil(ExtraIntent.read("how do i become a better person", extras: e), "nothing to suggest: left alone")
        XCTAssertEqual(e.switchedOn.count, 4, "the list itself has no line of its own")
        XCTAssertTrue(Extras(store: store).presentWords)
    }

    func testHowDoIFindsTheCommand() {
        XCTAssertEqual(HowDoI.find("turn up the volume").first?.say, "volume up")
        XCTAssertTrue(HowDoI.find("set a timer").contains { $0.say.contains("timer") })
        XCTAssertTrue(HowDoI.find("zzz qqq").isEmpty)
        XCTAssertTrue(HowDoI.find("the a my").isEmpty)
    }

    func testPresentedTime() {
        XCTAssertEqual(Assistant.presented(20), "Presented for under a minute.")
        XCTAssertEqual(Assistant.presented(61), "Presented for 1 minute.")
        XCTAssertEqual(Assistant.presented(600), "Presented for 10 minutes.")
    }

    func testClippingsNeverOverwrite() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        let a = try VoiceNote.save("one", in: folder, at: now, prefix: "Clipping")
        let b = try VoiceNote.save("two", in: folder, at: now, prefix: "Clipping")
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.lastPathComponent.hasPrefix("Clipping "))
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "one\n")
    }

    /// The key presses are caught; nothing is typed.
    func testFlicksTurnSlidesOnlyWhilePresenting() {
        let h = HandControl(store: store)
        h.practice = false
        h.mayControl = { true }
        h.sendEvent = { _ in }
        var keys: [Int] = [], words: [String] = []
        h.tapKey = { keys.append($0) }
        h.runCommand = { words.append($0) }
        h.beginWithoutCamera()
        defer { h.stop() }
        func flick(_ way: String) { h.take(["t": 1.0, "hand": true, "pose": "Open_Palm", "pinched": false, "acts": [way]]) }
        flick("left")
        XCTAssertEqual(words, ["press control right arrow"], "as before when not presenting")
        h.presenting = true
        flick("left"); flick("right"); flick("up")
        XCTAssertEqual(keys, [124, 123])
        XCTAssertEqual(words.count, 1)
        h.practice = true
        flick("left")
        XCTAssertEqual(keys.count, 2)
    }
}
