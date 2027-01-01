import XCTest
@testable import Larkhand

/// The hand rules themselves are Web/gestures.js, tested in the game menu project.
final class GestureTests: XCTestCase {
    func testHeadStartsInTheMiddleAndTurns() {
        var h = HeadPointer()
        XCTAssertEqual(h.read(yaw: 0.1, pitch: 0, at: 0).x, 0.5, accuracy: 0.001)
        var p = CGPoint.zero
        for i in 1...20 { p = h.read(yaw: 0.3, pitch: 0, at: Double(i) * 0.05) }
        XCTAssertLessThan(p.x, 0.4)
    }

    @MainActor
    private func hands(_ sent: @escaping (CGEvent) -> Void) -> (HandControl, () -> Void) {
        let suite = "larkhand-drag-\(UUID().uuidString)"
        let h = HandControl(store: UserDefaults(suiteName: suite)!)
        h.practice = false
        h.mayControl = { true }
        h.sendEvent = { sent($0) }
        h.beginWithoutCamera()
        return (h, { h.stop(); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) })
    }

    private func look(_ acts: [String], pinched: Bool = true) -> [String: Any] {
        ["t": 1.0, "hand": true, "pose": "", "pinched": pinched, "aim": ["x": 0.5, "y": 0.5], "acts": acts]
    }

    /// Nothing here reaches the real pointer: the events are caught.
    @MainActor
    func testADragHoldsTheButtonAndAlwaysLetsGo() {
        var sent: [CGEventType] = [], numbers: [Int64] = []
        let (h, done) = hands { sent.append($0.type); numbers.append($0.getIntegerValueField(.mouseEventNumber)) }
        defer { done() }
        func buttons() -> [CGEventType] { sent.filter { $0 == .leftMouseDown || $0 == .leftMouseUp } }

        h.take(look(["pick"]))
        XCTAssertTrue(h.dragging)
        h.take(look(["drop"], pinched: false))
        XCTAssertFalse(h.dragging)
        XCTAssertEqual(buttons(), [.leftMouseDown, .leftMouseUp])
        XCTAssertEqual(Set(numbers).count, 1, "one drag, one number")
        XCTAssertNotEqual(numbers.first, 0)

        // A fist pausing, and the camera being turned off, both let go.
        sent = []
        h.take(look(["pick"]))
        h.take(look(["back"], pinched: false))
        XCTAssertFalse(h.dragging)
        h.take(look(["back"], pinched: false))
        h.take(look(["pick"]))
        h.stop()
        XCTAssertFalse(h.dragging)
        XCTAssertEqual(buttons(), [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
    }

    func testTheMagnetOnlyMovesAClickThatJustMisses() {
        let button = CGRect(x: 100, y: 100, width: 60, height: 24)
        var risky = false
        func at(_ q: CGPoint) -> ClickMagnet.Target? { button.contains(q) ? .init(frame: button, risky: risky) : nil }
        XCTAssertNil(ClickMagnet.spot(near: CGPoint(x: 120, y: 110), at: at), "already on it")
        XCTAssertEqual(ClickMagnet.spot(near: CGPoint(x: 90, y: 110), at: at), CGPoint(x: 104, y: 110))
        XCTAssertNil(ClickMagnet.spot(near: CGPoint(x: 40, y: 110), at: at), "too far away")
        risky = true
        XCTAssertNil(ClickMagnet.spot(near: CGPoint(x: 90, y: 110), at: at), "a near miss is never pulled onto send or delete")
    }

    @MainActor
    func testAMouthClickUsesTheMagnetAndWaitsWhileTalking() {
        var points: [CGPoint] = [], sent: [CGEventType] = []
        let (h, done) = hands { sent.append($0.type); points.append($0.location) }
        defer { done() }
        h.magnetOn = { true }
        h.magnet = { _ in CGPoint(x: 111, y: 222) }
        h.talking = { true }
        h.take(look(["mouth"], pinched: false))
        XCTAssertTrue(sent.filter { $0 == .leftMouseDown }.isEmpty)
        h.talking = { false }
        h.take(look(["mouth"], pinched: false))
        let down = sent.firstIndex(of: .leftMouseDown)
        XCTAssertNotNil(down)
        if let down { XCTAssertEqual(points[down], CGPoint(x: 111, y: 222)) }
    }

    func testTheHeadPicksTheScreen() {
        let main = CGRect(x: 0, y: 0, width: 100, height: 60), left = CGRect(x: -100, y: 0, width: 100, height: 60)
        let right = CGRect(x: 100, y: 0, width: 100, height: 60), all = [main, right, left]
        var p = ScreenPicker()
        p.read(yaw: 0.1)
        XCTAssertEqual(p.screen(of: all, main: main), main, "where you start is straight ahead")
        p.read(yaw: 0.4)
        XCTAssertEqual(p.screen(of: all, main: main), left, "turned to your left")
        p.read(yaw: 0.3)
        XCTAssertEqual(p.screen(of: all, main: main), left, "coming back a little does not flicker")
        p.read(yaw: 0.2)
        XCTAssertEqual(p.screen(of: all, main: main), main)
        p.read(yaw: -0.2)
        XCTAssertEqual(p.screen(of: all, main: main), right)
        p.read(yaw: -0.12)
        XCTAssertEqual(p.screen(of: all, main: main), right, "the same slack on that side")
        p.read(yaw: 2)
        XCTAssertEqual(p.screen(of: all, main: main), left, "never past the last screen")
        XCTAssertEqual(p.screen(of: [main], main: main), main)
    }

    func testTheEyeLessonGoesRoundEightDotsAndGivesUpIfStuck() {
        XCTAssertEqual(EyeLesson.places.count, 8)
        var lesson = EyeLesson(at: 0)
        for i in 0..<8 {
            XCTAssertNotNil(lesson.dot)
            XCTAssertFalse(lesson.stuck(at: Double(i) * 3 + 2))
            lesson.done(at: Double(i) * 3 + 3)
        }
        XCTAssertNil(lesson.dot)
        XCTAssertFalse(lesson.stuck(at: 1000))
        XCTAssertTrue(EyeLesson(at: 0).stuck(at: 11))
    }

    /// Only the turned-down flick and the lesson are tried: neither may set anything off.
    @MainActor
    func testALearnedStrayFlickIsIgnoredAndTheLessonSetsNothingOff() {
        let (h, done) = hands { _ in }
        defer { done() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("flicks-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let still = [Double](repeating: 0, count: 16)
        FlickStore(file: file).save(FlickFilter(examples: [
            FlickExample(real: true, act: "left", path: still.indices.map { $0 % 2 == 0 ? 0.2 : 0 }),
            FlickExample(real: false, act: "left", path: still),
        ]))
        h.flickStore = FlickStore(file: file)
        h.learnedFlicks = { true }
        func held(_ acts: [String]) -> [String: Any] {
            ["t": 1.0, "hand": true, "pose": "Open_Palm", "pinched": false, "point": ["x": 0.5, "y": 0.5], "acts": acts]
        }
        h.take(held([]))
        h.take(held([]))
        h.take(held(["left"]))
        XCTAssertEqual(h.lastGesture, "Ignored a stray flick")

        h.learnFlicks()
        h.take(held(["right"]))
        XCTAssertEqual(h.lastGesture, "Ignored a stray flick", "while learning, a flick does nothing")
        XCTAssertTrue(h.flickStatus.contains("LEFT"))
        h.stopLearningFlicks()
        XCTAssertEqual(h.flickStatus, "Stopped.")
    }

    @MainActor
    func testHandZoomStepsOnlyWhenSwitchedOn() {
        let (h, done) = hands { _ in }
        defer { done() }
        var steps: [Bool] = []
        h.zoomStep = { steps.append($0) }
        h.handZoom = { false }
        h.take(look(["zoomin"], pinched: false))
        XCTAssertTrue(steps.isEmpty)
        h.handZoom = { true }
        h.take(look(["zoomin"], pinched: false))
        h.take(look(["zoomout"], pinched: false))
        XCTAssertEqual(steps, [true, false])
        h.practice = true
        h.take(look(["zoomin"], pinched: false))
        XCTAssertEqual(steps.count, 2, "practice only says what it would do")
    }

    @MainActor
    func testPracticeNeverHoldsTheButton() {
        var sent: [CGEventType] = []
        let (h, done) = hands { sent.append($0.type) }
        defer { done() }
        h.practice = true
        h.take(look(["pick"]))
        h.take(look(["drop"], pinched: false))
        h.take(look(["edgedown"], pinched: false))
        XCTAssertFalse(h.dragging)
        XCTAssertTrue(sent.isEmpty)
    }

    @MainActor
    func testHandSwitchesStartOffAndReachThePage() {
        let suite = "larkhand-switches-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Extras(store: store)
        XCTAssertEqual(e.handSwitches, HandSwitches())
        XCTAssertEqual(e.handSwitches.script, "{clutch: false, drag: false, precise: false, edges: false, easy: false, mouth: false, shapes: false, zoom: false, away: false, zoomStep: 0.0, swipe: false}")
        e.raiseToStart = true
        e.pinchDrag = true
        XCTAssertEqual(Extras(store: store).handSwitches, HandSwitches(clutch: true, drag: true))
        XCTAssertEqual(HandSwitches.edgeScroll("edgedown")?.dy, -80)
        XCTAssertEqual(HandSwitches.edgeScroll("edgeright")?.dx, -80)
        XCTAssertNil(HandSwitches.edgeScroll("down"))
    }

    @MainActor
    func testGestureWords() {
        let interpreter = Interpreter(registry: BuiltIns.registry())
        func id(_ text: String) -> String? {
            if case .steps(let s) = interpreter.understand(text) { return s.first?.command.id }
            return nil
        }
        XCTAssertEqual(id("larkhand turn on hand control"), "hand.on")
        XCTAssertEqual(id("stop motion control"), "hand.off")
        XCTAssertEqual(id("right click that"), "mouse.right")
        XCTAssertEqual(id("open this"), "mouse.open")
        for words in HandControl.defaultActions.values where !words.isEmpty {
            XCTAssertNotNil(id(words), "A default gesture says something Larkhand doesn't know: \(words)")
        }
        XCTAssertTrue(Assistant.isRepeat("Larkhand, do that again"))
        XCTAssertFalse(Assistant.isRepeat("open notes again"))
    }
}
