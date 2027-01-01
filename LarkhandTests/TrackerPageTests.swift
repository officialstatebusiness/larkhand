import XCTest
@testable import Larkhand

/// Loads the real tracking page and its models in the web view, on a blank picture. No camera is opened.
/// Slow (the models load), so it only runs with TEST_RUNNER_LARKHAND_LIVE_PAGE=1.
@MainActor
final class TrackerPageTests: XCTestCase {
    func testThePageLoadsAndReadsABlankPictureWithEverySwitchOn() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LARKHAND_LIVE_PAGE"] == "1", "live page not asked for")
        let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web")
        let tracker = WebTracker(root: web)
        // WebKit holds back a page that is in no window, so it gets a tiny, all but invisible one.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.contentView = tracker.view
        window.orderFrontRegardless()
        defer { window.close() }
        let answered = expectation(description: "the page answered")
        var checked: String?, failure: String?, done = false
        tracker.onMessage = { m in
            guard !done else { return }
            if let c = m["checked"] as? String { checked = c }
            if let e = m["error"] as? String { failure = e }
            if checked != nil || failure != nil { done = true; answered.fulfill() }
        }
        let zeros = "[0,0,0,0,0,0]"
        let eyes = "{\"mean\":[0,0,0,0,0],\"spread\":[1,1,1,1,1],\"x\":\(zeros),\"y\":\(zeros)}"
        let all = HandSwitches(clutch: true, drag: true, precise: true, edges: true, easy: true, mouth: true, shapes: true, zoom: true)
        tracker.start(reach: 0.5, face: true, extras: all, eyes: eyes, check: true)
        await fulfillment(of: [answered], timeout: 150)
        tracker.stop()
        XCTAssertNil(failure)
        XCTAssertNotNil(checked)
    }

    /// The practice swipes in the real page: it starts a reader of its own, reads a flick there, and lets it go.
    func testThePageReadsAPracticeSwipe() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LARKHAND_LIVE_PAGE"] == "1", "live page not asked for")
        let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web")
        let tracker = WebTracker(root: web)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.contentView = tracker.view
        window.orderFrontRegardless()
        defer { window.close() }
        // The page loads only once started; "checked" means its scripts and models are in.
        let answered = expectation(description: "the page answered")
        var done = false
        tracker.onMessage = { m in
            guard !done, m["checked"] != nil || m["error"] != nil else { return }
            done = true
            answered.fulfill()
        }
        let zeros = "[0,0,0,0,0,0]"
        let eyes = "{\"mean\":[0,0,0,0,0],\"spread\":[1,1,1,1,1],\"x\":\(zeros),\"y\":\(zeros)}"
        tracker.start(reach: 0.5, face: true, extras: HandSwitches(), eyes: eyes, check: true)
        await fulfillment(of: [answered], timeout: 150)
        defer { tracker.stop() }
        // A made-up open hand: at rest in the middle, then swept to the person's right (left in the picture).
        let script = """
        (() => {
          const hand = x => {
            const points = Array.from({ length: 21 }, () => ({ x: x, y: 0.6, z: 0 }));
            [5, 9, 13, 17].forEach((b, f) => { for (let j = 0; j < 4; j++) points[b + j] = { x: x + (f - 1.5) * 0.03, y: 0.5 - j * 0.04, z: 0 }; });
            points[0] = { x: x, y: 0.65, z: 0 };
            return { points: points, world: points, gesture: 'Open_Palm', score: 0.9 };
          };
          practise(true);
          let way = null, t = 0;
          for (; t < 1500; t += 66) way = tryout.feed(hand(0.6), t) || way;
          for (let x = 0.6; x > 0.25; x -= 0.07, t += 66) way = larkhandWay(tryout.feed(hand(x), t), hand(x), true) || way;
          practise(false);
          return way + ' ' + (tryout === null);
        })()
        """
        let answer = try await tracker.view.evaluateJavaScript(script)
        XCTAssertEqual(answer as? String, "right true")
    }
}
