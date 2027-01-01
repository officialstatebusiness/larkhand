import XCTest
@testable import Larkhand

/// No camera is opened: the permission question and the camera window are both stand-ins.
@MainActor
final class CameraPrivacyTests: XCTestCase {
    private var answers: [(Bool) -> Void] = []
    private var opened = 0
    private let locks = NotificationCenter()

    private func hands() -> HandControl {
        let suite = "larkhand-camera-\(UUID().uuidString)"
        let h = HandControl(store: UserDefaults(suiteName: suite)!, lockCenter: locks)
        h.askCamera = { self.answers.append($0) }
        h.cameraOpener = { self.opened += 1 }
        addTeardownBlock { @MainActor in h.stop(); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return h
    }

    private func settle() async throws { try await Task.sleep(nanoseconds: 100_000_000) }

    func testStartingTwiceOpensOneCamera() async throws {
        let h = hands()
        h.start()
        h.start()
        XCTAssertEqual(answers.count, 1)
        answers[0](true)
        try await settle()
        h.start()
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(h.running)
    }

    func testTurningOffBeforeTheAnswerOpensNothing() async throws {
        let h = hands()
        h.start()
        h.stop()
        answers[0](true)
        try await settle()
        XCTAssertEqual(opened, 0)
        XCTAssertFalse(h.running)
        // Asking again works, and only the new answer counts.
        h.start()
        answers[0](true)
        try await settle()
        XCTAssertEqual(opened, 0)
        answers[1](true)
        try await settle()
        XCTAssertEqual(opened, 1)
    }

    func testLockingTheScreenTurnsTheCameraOff() async throws {
        let h = hands()
        h.start()
        answers[0](true)
        try await settle()
        XCTAssertTrue(h.running)
        locks.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        try await settle()
        XCTAssertFalse(h.running)
    }

    func testLockingWhileStillAskingKeepsItOff() async throws {
        let h = hands()
        h.start()
        locks.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        try await settle()
        answers[0](true)
        try await settle()
        XCTAssertEqual(opened, 0)
        XCTAssertFalse(h.running)
    }
}
