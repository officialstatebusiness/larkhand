import XCTest
@testable import Larkhand

final class SwipePracticeTests: XCTestCase {
    private let each = SwipePractice.ready + SwipePractice.open
    private let hand: [String: Any] = ["points": [["x": 0.5, "y": 0.5, "z": 0.0]], "world": [["x": 0.0, "y": 0.0, "z": 0.0]],
                                       "gesture": "Open_Palm", "score": 0.9, "picture": "must not be kept"]

    func testEachCueIsCaughtMissedOrWrongAndTheWayBackIsIgnored() {
        var p = SwipePractice(at: 0, cues: ["left", "right", "left"])
        p.take("right", hand: hand, at: 0.5)                 // getting ready: a way back, not counted
        p.take("left", hand: hand, at: 2)
        p.take("right", hand: hand, at: 3)                   // already marked
        p.take("left", hand: hand, at: each + 2)             // wanted right
        XCTAssertEqual(p.marks, [.caught, .wrong, nil])
        XCTAssertEqual(p.prompt(at: 2 * each + 0.5), "Get ready: LEFT")
        XCTAssertEqual(p.prompt(at: 2 * each + 2), "NOW: swipe LEFT")
        XCTAssertFalse(p.done(at: 2 * each + 4))
        p.settle(at: 3 * each)
        XCTAssertTrue(p.done(at: 3 * each))
        XCTAssertEqual(p.marks, [.caught, .wrong, .missed])
        XCTAssertEqual(p.report, "Caught 1 of 3. Missed 1, wrong way 1.")
    }

    func testTheMixIsFiveEachWay() {
        let cues = SwipePractice.mix()
        XCTAssertEqual(cues.count, 10)
        XCTAssertEqual(cues.filter { $0 == "left" }.count, 5)
    }

    func testOnlyHandPositionsAreKept() throws {
        var p = SwipePractice(at: 0, cues: ["left"])
        p.take(nil, hand: hand, at: 0.1)
        p.take(nil, hand: nil, at: 0.2)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kv-practice-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        SwipePracticeStore(folder: folder).save(p)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(lines.count, 3)
        XCTAssertNotNil(lines[0]["meta"])
        XCTAssertEqual(Set(lines[1].keys), ["t", "cue", "hand"])
        XCTAssertEqual(Set((lines[1]["hand"] as? [String: Any])?.keys.map { $0 } ?? []), ["points", "world", "gesture", "score"])
        XCTAssertTrue(lines[2]["hand"] is NSNull)
    }

    /// While practising, nothing on the Mac moves, and the file is written when it ends.
    @MainActor
    func testPractisingTouchesNothingElse() throws {
        let suite = "larkhand-practice-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let h = HandControl(store: UserDefaults(suiteName: suite)!)
        defer {
            h.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        var now = 100.0, events = 0, keys = 0, words = 0
        h.practice = false
        h.mayControl = { true }
        h.sendEvent = { _ in events += 1 }
        h.deskSwipe = { true }
        h.desktopKey = { _ in keys += 1 }
        h.runCommand = { _ in words += 1 }
        h.showTrial = { _ in }
        h.trialStore = SwipePracticeStore(folder: folder)
        h.clock = { now }
        h.startSwipePractice()
        XCTAssertEqual(h.trialPrompt, "Turn hand control on first.")
        h.beginWithoutCamera()
        h.startSwipePractice()
        now += 2
        h.take(["t": 1.0, "hand": true, "pose": "Open_Palm", "aim": ["x": 0.5, "y": 0.5], "acts": ["swipeleft", "right", "up", "long"],
                "trial": ["way": "left", "hand": hand]])
        XCTAssertEqual([events, keys, words], [0, 0, 0])
        XCTAssertNotNil(h.trialMarks.first ?? nil)
        now += 100
        h.take(["t": 1.0, "hand": false, "pose": "", "acts": [String]()])
        XCTAssertTrue(h.trialPrompt.hasPrefix("Caught "), h.trialPrompt)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }

    /// The window itself, opened in the test copy. LARKHAND_PICTURE=<file> also keeps a picture of it.
    @MainActor
    func testTheWindowOpensAndShowsTheCue() async throws {
        let suite = "larkhand-practice-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let h = HandControl(store: UserDefaults(suiteName: suite)!)
        defer {
            h.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        var now = 100.0
        var shown: NSView?
        h.trialStore = SwipePracticeStore(folder: folder)
        h.clock = { now }
        h.showTrial = { control in
            SwipePracticeWindow.shared.show(control)
            shown = SwipePracticeWindow.shared.content
        }
        h.beginWithoutCamera()
        h.startSwipePractice()
        now += 2
        h.take(["t": 1.0, "hand": true, "pose": "Open_Palm", "acts": [String](), "trial": ["way": "left", "hand": hand]])
        try await Task.sleep(nanoseconds: 500_000_000)
        let view = try XCTUnwrap(shown)
        XCTAssertGreaterThan(view.fittingSize.height, 100)
        if let path = ProcessInfo.processInfo.environment["LARKHAND_PICTURE"],
           let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        h.stopSwipePractice()
        view.window?.close()
    }
}
