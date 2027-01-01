import XCTest
@testable import Larkhand

/// "Paused" must mean the microphone stays closed, whatever asks for it afterwards.
@MainActor
final class PauseTests: XCTestCase {
    func testPausedEarRefusesTheMicrophone() {
        let ear = Ear()
        ear.muted = true
        XCTAssertFalse(ear.mayOpenMicrophone)
        ear.setWakeListening(true)      // the settings being applied
        ear.resumeWakeIfWanted()        // what finishing a spoken reply does
        XCTAssertEqual(ear.state, .off)
        ear.muted = false
        XCTAssertTrue(ear.mayOpenMicrophone)
    }

    func testALockedScreenClosesTheMicrophoneAndNothingReopensIt() {
        let ear = Ear()
        ear.screenLocked = true
        XCTAssertFalse(ear.mayOpenMicrophone)
        ear.setWakeListening(true)
        ear.resumeWakeIfWanted()
        XCTAssertEqual(ear.state, .off)
        ear.setWakeListening(false)     // so unlocking here opens nothing
        ear.screenLocked = false
        XCTAssertTrue(ear.mayOpenMicrophone)
    }

    func testLockAndUnlockNoticesAreBothHeard() {
        let center = NotificationCenter()
        var heard: [String] = []
        let watch = LockWatch(center, onUnlock: { heard.append("unlocked") }, onLock: { heard.append("locked") })
        center.post(name: LockWatch.locked, object: nil)
        center.post(name: LockWatch.unlocked, object: nil)
        XCTAssertEqual(heard, ["locked", "unlocked"])
        withExtendedLifetime(watch) {}
    }
}
