import XCTest
@testable import Larkhand

@MainActor
final class ExtrasTests: XCTestCase {
    private var suite = ""
    private var store: UserDefaults!

    override func setUp() async throws {
        suite = "larkhand-extras-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws { store.removePersistentDomain(forName: suite) }

    func testEverythingStartsOff() {
        let e = Extras(store: store)
        for on in [e.pauseWordOn, e.micBadge, e.dictation, e.tiltScroll, e.localAsk, e.perAppGestures, e.quietNight, e.howTo, e.clearLogsVoice,
                   e.timerCard, e.undoWord, e.voiceNotes, e.layouts, e.mediaGesture,
                   e.lists, e.whereWasI, e.wordCount, e.sumCard, e.curtain, e.nudge] {
            XCTAssertFalse(on)
        }
        XCTAssertNil(e.activePauseWord)
        XCTAssertFalse(e.isQuiet())
        XCTAssertEqual(e.gestureWords("swipe.left", app: "a.b", normal: "x"), "x")
        for s in ["blackout", "start dictation", "stop dictation", "ask local what time is it", "clear logs", "larkhand ask my model hi",
                  "that's not what I said", "voice note buy milk", "snap left", "save my layout", "restore my layout",
                  "add milk to my shopping list", "tick off milk", "read my to do list", "remove ticked items", "where was I",
                  "word count", "privacy curtain", "uncover"] {
            XCTAssertNil(ExtraIntent.read(s, extras: e), s)
        }
    }

    func testSwitchesSurviveRestart() {
        let e = Extras(store: store)
        e.pauseWordOn = true; e.pauseWord = "curtain"; e.dictation = true; e.localAsk = true; e.quietNight = true
        e.quietFrom = 21; e.tiltScroll = true; e.perAppGestures = true; e.appGestures = ["a.b": ["swipe.up": "copy"]]
        let again = Extras(store: store)
        XCTAssertEqual(again.activePauseWord, "curtain")
        XCTAssertTrue(again.dictation && again.localAsk && again.quietNight && again.tiltScroll && again.perAppGestures)
        XCTAssertEqual(again.quietFrom, 21)
        XCTAssertEqual(again.appGestures["a.b"]?["swipe.up"], "copy")
    }

    func testPauseWord() {
        let e = Extras(store: store)
        e.pauseWordOn = true
        XCTAssertEqual(ExtraIntent.read("blackout", extras: e), .pause)
        XCTAssertEqual(ExtraIntent.read("larkhand blackout now", extras: e), .pause)
        XCTAssertNil(ExtraIntent.read("open notes", extras: e))
        for bad in ["", "go", "two words", "larkhand"] {
            e.pauseWord = bad
            XCTAssertNil(e.activePauseWord, bad)
        }
    }

    func testDictationAndAsking() {
        let e = Extras(store: store)
        e.dictation = true; e.localAsk = true; e.clearLogsVoice = true
        XCTAssertEqual(ExtraIntent.read("larkhand start dictation", extras: e), .startDictation)
        XCTAssertEqual(ExtraIntent.read("stop dictation", extras: e, dictating: true), .stopDictation)
        XCTAssertNil(ExtraIntent.read("please stop dictation at noon", extras: e, dictating: true))
        XCTAssertNil(ExtraIntent.read("clear logs", extras: e, dictating: true))
        XCTAssertEqual(ExtraIntent.read("clear the logs", extras: e), .clearLogs)
        XCTAssertEqual(ExtraIntent.read("Ask the local model why is the sky blue", extras: e), .askLocal("why is the sky blue"))
        XCTAssertNil(ExtraIntent.read("ask how far away is the moon", extras: e))
        XCTAssertNil(ExtraIntent.read("ask local", extras: e))
    }

    func testDictationNeverPressesReturn() {
        XCTAssertEqual(DictationText.prepare("hello comma world new line bye", punctuate: true), "hello, world Bye ")
        XCTAssertFalse(DictationText.prepare("one new paragraph two", punctuate: true).contains("\n"))
        XCTAssertEqual(DictationText.prepare("new line", punctuate: true), "")
        XCTAssertEqual(DictationText.prepare("  ", punctuate: false), "")
    }

    func testQuietHours() {
        XCTAssertTrue(Extras.inQuietHours(23, from: 22, until: 7))
        XCTAssertTrue(Extras.inQuietHours(6, from: 22, until: 7))
        XCTAssertFalse(Extras.inQuietHours(7, from: 22, until: 7))
        XCTAssertFalse(Extras.inQuietHours(12, from: 22, until: 7))
        XCTAssertTrue(Extras.inQuietHours(2, from: 1, until: 5))
        XCTAssertFalse(Extras.inQuietHours(2, from: 3, until: 3))
    }

    func testGesturesPerApp() {
        let e = Extras(store: store)
        e.appGestures = ["a.b": ["swipe.up": "copy", "swipe.down": "Nothing", "swipe.left": "  "]]
        XCTAssertEqual(e.gestureWords("swipe.up", app: "a.b", normal: "n"), "n")     // switch off
        e.perAppGestures = true
        XCTAssertEqual(e.gestureWords("swipe.up", app: "a.b", normal: "n"), "copy")
        XCTAssertEqual(e.gestureWords("swipe.down", app: "a.b", normal: "n"), "")
        XCTAssertEqual(e.gestureWords("swipe.left", app: "a.b", normal: "n"), "n")
        XCTAssertEqual(e.gestureWords("swipe.up", app: "other", normal: "n"), "n")
    }

    func testHeadTilt() {
        var t = TiltScroller()
        XCTAssertEqual(t.read(roll: 0.05, at: 0), 0)
        XCTAssertEqual(t.read(roll: 0.1, at: 1), 0)          // small tilt
        XCTAssertEqual(t.read(roll: -0.4, at: 2), 0)         // not held yet
        XCTAssertLessThan(t.read(roll: -0.4, at: 2.5), 0)    // right shoulder: down the page
        XCTAssertEqual(t.read(roll: 0.05, at: 3), 0)
        XCTAssertEqual(t.read(roll: 0.5, at: 4), 0)
        XCTAssertGreaterThan(t.read(roll: 0.5, at: 4.5), 0)
    }

    func testLocalModelRequestAndReply() throws {
        let r = try LocalModel.request("hi")
        XCTAssertEqual(r.url?.host, "127.0.0.1")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "Qwen4")
        XCTAssertNil(body["tools"])
        let listed = Data(#"{"data":[{"id":"other"},{"id":"Qwen4-big"}]}"#.utf8)
        XCTAssertEqual(LocalModel.pick(from: listed), "Qwen4-big")
        XCTAssertEqual(LocalModel.pick(from: nil), "Qwen4")
        func reply(_ content: String) -> String? {
            LocalModel.answer(from: try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]]))
        }
        XCTAssertEqual(reply("<think>\nhmm\n</think>\n\nBlue."), "Blue.")
        XCTAssertNil(reply("<think>cut off"))
        XCTAssertNil(LocalModel.answer(from: Data("oops".utf8)))
    }

    func testNewVoiceWords() {
        let e = Extras(store: store)
        e.undoWord = true; e.voiceNotes = true; e.layouts = true; e.dictation = true
        XCTAssertEqual(ExtraIntent.read("Larkhand, that's not what I said", extras: e), .undo)
        XCTAssertEqual(ExtraIntent.read("that's not what I said", extras: e, dictating: true), .undo)
        XCTAssertEqual(ExtraIntent.read("voice note call the bank now", extras: e), .note("call the bank now"))
        XCTAssertEqual(ExtraIntent.read("snap left", extras: e), .snap("left"))
        XCTAssertEqual(ExtraIntent.read("save my layout", extras: e), .saveLayout)
        XCTAssertEqual(ExtraIntent.read("restore my layout", extras: e), .restoreLayout)
        XCTAssertNil(ExtraIntent.read("snap the window left", extras: e))      // the built-in command's job
    }

    /// Reading highlighted text aloud was already there.
    func testReadThisToMeExists() {
        guard case .steps(let s) = Interpreter(registry: BuiltIns.registry()).understand("read this to me") else { return XCTFail() }
        XCTAssertEqual(s.first?.command.id, "read.selection")
    }

    func testUndoKinds() {
        XCTAssertEqual(UndoKind.of(["vol.up"]), .volume)
        XCTAssertEqual(UndoKind.of(["win.place"]), .window)
        XCTAssertEqual(UndoKind.of(["type.text"]), .typing)
        XCTAssertNil(UndoKind.of(["files.trash"]))
        XCTAssertNil(UndoKind.of(["app.open", "type.text"]))
        for id in ["vol.set", "vol.down", "vol.mute", "vol.unmute", "win.maximize", "win.nextDisplay", "app.open", "app.switch", "app.bare", "media.playPause", "type.text"] {
            XCTAssertNotNil(BuiltIns.registry().command(id: id), id)
        }
    }

    func testVoiceNotesNeverOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let when = Date()
        let a = try VoiceNote.save("one", in: dir, at: when), b = try VoiceNote.save("two", in: dir, at: when)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "one\n")
        let e = Extras(store: store)
        XCTAssertNil(e.noteFolder)
        e.noteFolderPath = dir.path
        XCTAssertNotNil(Extras(store: store).noteFolder)
    }

    func testLayoutMatchingAndSaving() {
        let saved = [SavedWindow(app: "a", title: "two", frame: .zero), SavedWindow(app: "a", title: "gone", frame: .zero),
                     SavedWindow(app: "b", title: "x", frame: .zero)]
        XCTAssertEqual(WindowLayout.match(saved, to: [(app: "a", title: "one"), (app: "a", title: "two")]), [1, 0, nil])
        Extras(store: store).layout = saved
        XCTAssertEqual(Extras(store: store).layout, saved)
    }

    func testTimerCardText() {
        XCTAssertEqual(TimerCard.left(65), "1:05")
        XCTAssertEqual(TimerCard.left(3600), "1:00:00")
        XCTAssertEqual(TimerCard.left(-2), "0:00")
    }

    func testSoundGesture() {
        var g = MediaGesture()
        XCTAssertNil(g.read(pose: "Open_Palm", y: 0.5, at: 0))
        XCTAssertNil(g.read(pose: "ILoveYou", y: 0.5, at: 1))
        XCTAssertNil(g.read(pose: "ILoveYou", y: 0.5, at: 1.5))
        XCTAssertEqual(g.read(pose: "ILoveYou", y: 0.5, at: 1.9), .playPause)
        XCTAssertNil(g.read(pose: "ILoveYou", y: 0.3, at: 2.2))              // already used
        XCTAssertNil(g.read(pose: "", y: 0.3, at: 3))
        XCTAssertNil(g.read(pose: "ILoveYou", y: 0.6, at: 4))
        XCTAssertEqual(g.read(pose: "ILoveYou", y: 0.5, at: 4.1), .louder)
        XCTAssertEqual(g.read(pose: "ILoveYou", y: 0.6, at: 4.2), .quieter)
        XCTAssertNil(g.read(pose: "ILoveYou", y: 0.6, at: 6))                // no play/pause after adjusting
    }
}
