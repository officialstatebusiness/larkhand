import XCTest
@testable import Larkhand

final class VoiceGateTests: XCTestCase {
    private func play(_ gate: inout VoiceGate, _ loudness: Float, seconds: Double) {
        for _ in 0..<Int((seconds / 0.085).rounded()) { _ = gate.hear(loudness, seconds: 0.085) }
    }

    func testAQuietRoomStaysShut() {
        var gate = VoiceGate()
        play(&gate, -65, seconds: 20)
        XCTAssertFalse(gate.isOpen)
    }

    func testAVoiceOpensItAtOnceAndItShutsAfterAWhile() {
        var gate = VoiceGate()
        play(&gate, -65, seconds: 5)
        XCTAssertTrue(gate.hear(-35, seconds: 0.085))
        play(&gate, -65, seconds: 2)
        XCTAssertTrue(gate.isOpen, "a pause between words does not shut it")
        play(&gate, -65, seconds: 1)
        XCTAssertFalse(gate.isOpen)
    }

    func testASteadyNoiseBecomesTheRoomAndAVoiceOverItStillOpens() {
        var gate = VoiceGate()
        play(&gate, -48, seconds: 30)
        XCTAssertFalse(gate.isOpen, "a fan must not keep it open")
        XCTAssertTrue(gate.hear(-30, seconds: 0.085))
    }

    func testTheStartOfAWordIsKept() {
        var earlier = PreRoll<Int>()
        for i in 0..<40 { earlier.add(i, seconds: 0.085) }
        let held = earlier.take()
        XCTAssertEqual(held.last, 39)
        XCTAssertEqual(held.first, 28, "about the last second")
        XCTAssertTrue(earlier.take().isEmpty)
    }
}
