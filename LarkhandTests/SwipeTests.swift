import Carbon.HIToolbox
import XCTest
@testable import Larkhand

/// Moving between desktops by hand. Nothing here presses a real key.
@MainActor
final class SwipeTests: XCTestCase {
    private var keys: [Int] = [], words: [String] = [], slides: [Int] = []
    private var suite = ""
    private var h: HandControl!

    override func setUp() async throws {
        keys = []; words = []; slides = []
        suite = "larkhand-swipe-\(UUID().uuidString)"
        h = HandControl(store: UserDefaults(suiteName: suite)!)
        h.practice = false
        h.mayControl = { true }
        h.sendEvent = { _ in }
        h.learnedFlicks = { false }
        h.deskSwipe = { true }
        h.desktopKey = { [unowned self] in keys.append($0) }
        h.tapKey = { [unowned self] in slides.append($0) }
        h.runCommand = { [unowned self] in words.append($0) }
        h.beginWithoutCamera()
    }

    override func tearDown() async throws {
        h.stop()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func act(_ a: String, pinched: Bool = false) {
        h.take(["t": 1.0, "hand": true, "pose": "Open_Palm", "pinched": pinched, "acts": [a]])
    }

    func testLeftAndRightMoveOneDesktopAndTheWayBackIsIgnored() async throws {
        act("swipeleft")
        act("swiperight")
        act("left")
        XCTAssertEqual(keys, [kVK_RightArrow], "only one for 0.8 s, from either reader")
        try await Task.sleep(for: .seconds(0.9))
        act("swiperight")
        XCTAssertEqual(keys, [kVK_RightArrow, kVK_LeftArrow])
        XCTAssertEqual(words, [], "the flick words do not run as well")
    }

    func testTheBuiltInFlickMovesDesktopsToo() {
        act("right")
        XCTAssertEqual(keys, [kVK_LeftArrow])
    }

    func testSwitchedOffTheFlickSaysItsWordsAsBefore() {
        h.deskSwipe = { false }
        act("left")
        XCTAssertEqual(keys, [])
        XCTAssertEqual(words, ["press control right arrow"])
    }

    func testUpAndDownKeepTheirWords() {
        act("up")
        XCTAssertEqual(keys, [])
        XCTAssertEqual(words, ["press control up arrow"])
    }

    func testNothingMovesInPracticeWhilePinchedOrPaused() {
        h.practice = true
        act("swipeleft")
        h.practice = false
        act("swipeleft", pinched: true)
        act("back")
        act("swipeleft")
        XCTAssertEqual(keys, [])
    }

    func testPresentingASwipeTurnsTheSlide() {
        h.presenting = true
        act("swipeleft")
        XCTAssertEqual(slides, [kVK_RightArrow])
        XCTAssertEqual(keys, [])
    }

    func testThePageIsToldAboutTheSwitch() {
        XCTAssertTrue(HandSwitches().script.contains("swipe: false"))
        let e = Extras(store: UserDefaults(suiteName: suite)!)
        XCTAssertFalse(e.deskSwipe)
        e.deskSwipe = true
        XCTAssertTrue(e.handSwitches.swipe)
    }
}
