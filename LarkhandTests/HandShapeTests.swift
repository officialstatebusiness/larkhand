import XCTest
@testable import Larkhand

/// Made-up hands: 21 joints in a fan, with each finger out or curled. No camera.
final class HandShapeTests: XCTestCase {
    private func hand(_ fingers: [Bool], at offset: Double = 0, size: Double = 1, wobble: Double = 0) -> [Double] {
        var out = [offset, offset, 0]
        for finger in 0..<5 {
            let angle = Double(finger - 2) * 0.35
            for joint in 1...4 {
                let length = fingers[finger] || joint == 1 ? Double(joint) * 0.03 : 0.03 - Double(joint - 1) * 0.004
                let shake = wobble * (joint % 2 == 0 ? 1 : -1)
                out += [offset + size * (sin(angle) * length + shake), offset - size * cos(angle) * length, 0]
            }
        }
        return out
    }

    private let horns = [false, true, false, false, true]
    private let three = [false, true, true, true, false]

    private func shape(_ name: String, _ fingers: [Bool]) -> HandShape {
        HandShape(name: name, words: "say " + name,
                  samples: (0..<10).map { HandShape.features(hand(fingers, wobble: Double($0 % 3) * 0.001))! })
    }

    func testPlaceAndSizeDoNotMatter() {
        let a = HandShape.features(hand(horns))!, b = HandShape.features(hand(horns, at: 0.3, size: 2))!
        XCTAssertLessThan(HandShape.distance(a, b), 0.001)
        XCTAssertNil(HandShape.features([1, 2, 3]))
        XCTAssertNil(HandShape.features(Array(repeating: 0, count: 63)))
    }

    func testTheTaughtShapeIsToldFromOthers() {
        let taught = [shape("horns", horns), shape("three", three)]
        XCTAssertEqual(HandShape.match(HandShape.features(hand(horns, wobble: 0.001))!, in: taught)?.name, "horns")
        XCTAssertEqual(HandShape.match(HandShape.features(hand(three))!, in: taught)?.name, "three")
        XCTAssertNil(HandShape.match(HandShape.features(hand([true, true, true, true, true]))!, in: taught))
        XCTAssertNil(HandShape.match(HandShape.features(hand(horns))!, in: []))
        XCTAssertNil(HandShape.match(HandShape.features(hand(horns))!, in: [shape("a", horns), shape("b", horns)]),
                     "two alike shapes: neither")
    }

    func testAShapeActsOnceAfterBeingHeld() {
        var reader = HandShapeReader()
        let s = shape("horns", horns)
        XCTAssertNil(reader.read(s, at: 0))
        XCTAssertNil(reader.read(s, at: 0.3))
        XCTAssertNil(reader.read(nil, at: 0.4), "one bad look")
        XCTAssertEqual(reader.read(s, at: 0.7)?.name, "horns")
        XCTAssertNil(reader.read(s, at: 3))
        XCTAssertNil(reader.read(nil, at: 3.1))
        XCTAssertNil(reader.read(nil, at: 3.5), "let go")
        XCTAssertNil(reader.read(s, at: 3.6))
        XCTAssertNotNil(reader.read(s, at: 4.3))
    }

    func testRecordingCountsDownThenCollects() {
        var r = HandShapeRecorder(at: 10)
        let f = HandShape.features(hand(horns))
        XCTAssertEqual(r.take(f, at: 10.5), .getReady(3))
        XCTAssertEqual(r.take(f, at: 12.5), .getReady(1))
        for i in 0..<12 { XCTAssertEqual(r.take(f, at: 13.1 + Double(i) * 0.1), .hold) }
        guard case .done(let samples) = r.take(f, at: 15.1) else { return XCTFail() }
        XCTAssertEqual(samples.count, 12)
        var empty = HandShapeRecorder(at: 0)
        _ = empty.take(nil, at: 3.5)
        XCTAssertEqual(empty.take(nil, at: 6), .failed)
    }

    func testShapesSurviveInTheirFile() {
        let store = HandShapeStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("larkhand-shapes-\(UUID().uuidString)/handshapes.json"))
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        XCTAssertTrue(store.load().isEmpty)
        let taught = [shape("horns", horns)]
        store.save(taught)
        XCTAssertEqual(store.load(), taught)
    }
}
