import XCTest
@testable import Larkhand

final class ZoomAndRestTests: XCTestCase {
    private func lesson(_ spans: (Int) -> Double, looks: Int = 300) -> ZoomLesson {
        var l = ZoomLesson(at: 0)
        for i in 0..<looks { l.take(spans(i), at: 2 + Double(i) / 30) }
        return l
    }

    /// Back and forth between the two sizes.
    private func sweep(_ far: Double, _ near: Double) -> (Int) -> Double {
        { i in far + (near - far) * (0.5 - 0.5 * cos(Double(i) / 15)) }
    }

    func testAWideSweepGivesBiggerStepsThanANarrowOne() throws {
        let wide = try XCTUnwrap(lesson(sweep(0.12, 0.2)).step)
        let narrow = try XCTUnwrap(lesson(sweep(0.15, 0.18)).step)
        XCTAssertGreaterThan(wide, narrow)
        XCTAssertGreaterThanOrEqual(narrow, 1.06)
        XCTAssertLessThanOrEqual(wide, 1.25)
        // About two steps to a comfortable sweep.
        XCTAssertEqual(log(1.55) / log(wide), 2.2, accuracy: 0.5)
    }

    func testAStillHandOrTooFewLooksChangesNothing() {
        XCTAssertNil(lesson({ _ in 0.15 }).step)
        XCTAssertNil(lesson(sweep(0.12, 0.2), looks: 40).step)
        var early = ZoomLesson(at: 0)
        early.take(0.2, at: 1)
        XCTAssertTrue(early.spans.isEmpty, "the first moment is for lifting the hand")
        XCTAssertFalse(early.done(at: 11))
        XCTAssertTrue(early.done(at: 12))
    }

    func testAStrayLookDoesNotStretchTheFit() throws {
        let clean = try XCTUnwrap(lesson(sweep(0.14, 0.18)).step)
        let stray = try XCTUnwrap(lesson({ i in i % 50 == 0 ? 0.6 : self.sweep(0.14, 0.18)(i) }).step)
        XCTAssertEqual(clean, stray, accuracy: 0.01)
    }

    func testThePageIsToldOnlyWhatWasSwitchedOn() {
        XCTAssertTrue(HandSwitches().script.contains("away: false, zoomStep: 0.0"))
        let suite = "larkhand-rest-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let e = Extras(store: store)
        XCTAssertFalse(e.lookAwayRests)
        e.lookAwayRests = true
        XCTAssertFalse(e.handSwitches.away, "means nothing without eye pointing")
        e.eyePointing = true
        XCTAssertTrue(e.handSwitches.away)
    }

    /// Eyes that come back after a rest must hold still again before they click. Nothing reaches the real pointer.
    @MainActor
    func testComingBackFromARestDoesNotClickAtOnce() async throws {
        let suite = "larkhand-rest-\(UUID().uuidString)"
        let h = HandControl(store: UserDefaults(suiteName: suite)!)
        defer { h.stop(); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var downs = 0
        h.practice = false
        h.mayControl = { true }
        h.magnetOn = { false }
        h.eyePointing = { true }
        h.dwellClick = true
        h.sendEvent = { if $0.type == .leftMouseDown { downs += 1 } }
        h.beginWithoutCamera()
        let looking: [String: Any] = ["t": 1.0, "hand": false, "pose": "", "acts": [String](), "gaze": ["x": 0.5, "y": 0.5]]
        let resting: [String: Any] = ["t": 1.0, "hand": false, "pose": "", "acts": [String]()]

        h.take(looking)
        h.take(looking)
        try await Task.sleep(for: .seconds(0.5))
        h.take(resting)
        try await Task.sleep(for: .seconds(1.5))
        h.take(looking)
        XCTAssertEqual(downs, 0, "back after two seconds away: not yet")
        try await Task.sleep(for: .seconds(0.2))
        h.take(looking)
        XCTAssertEqual(downs, 0)
        // Then holding still clicks as before.
        for _ in 0..<12 {
            try await Task.sleep(for: .seconds(0.2))
            h.take(looking)
        }
        XCTAssertEqual(downs, 1)
    }
}
