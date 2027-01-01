import XCTest
@testable import Larkhand

final class FlickFilterTests: XCTestCase {
    /// A trail through these x places, one every 0.1 s, ending at 0.9 s.
    private func path(_ xs: [Double]) -> [Double] {
        var trail = FlickTrail()
        for (i, x) in xs.enumerated() { trail.add(x: x, y: 0.5, at: Double(i) / 10) }
        return trail.path(at: Double(xs.count - 1) / 10)!
    }

    /// A meant flick to the left: the hand rests, then moves.
    private func meant(_ j: Double) -> [Double] { path([0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.68 + j, 0.62 + j, 0.56 + j, 0.5 + j]) }
    /// The hand coming back after a flick to the right: out first, then back.
    private func coming(_ j: Double) -> [Double] { path([0.5, 0.5, 0.56 + j, 0.64 + j, 0.7 + j, 0.7, 0.66, 0.6 + j, 0.56 + j, 0.5 + j]) }

    private var filter: FlickFilter {
        FlickFilter(examples: [0, 0.004, 0.008, -0.004, -0.008].map { FlickExample(real: true, act: "left", path: meant($0)) }
            + [0, 0.006, -0.006].map { FlickExample(real: false, act: "left", path: coming($0)) })
    }

    func testAPathIsEightPlacesMeasuredFromTheHandNow() {
        let p = meant(0)
        XCTAssertEqual(p.count, 16)
        XCTAssertEqual(p[14], 0, accuracy: 1e-9)
        XCTAssertGreaterThan(p[0], 0.15)
        var short = FlickTrail()
        short.add(x: 0.5, y: 0.5, at: 0)
        XCTAssertNil(short.path(at: 0))
    }

    func testItTurnsDownTheHandComingBackAndKeepsTheFlick() {
        XCTAssertTrue(filter.keeps("left", meant(0.002)))
        XCTAssertFalse(filter.keeps("left", coming(0.002)))
        // A way it was never shown is left to the built-in rule.
        XCTAssertTrue(filter.keeps("up", coming(0)))
        XCTAssertTrue(filter.worthUsing)
        XCTAssertEqual(filter.score().stopped, 3)
        XCTAssertEqual(filter.score().kept, 5)
    }

    func testItIsNotUsedWhenItCannotTellThemApart() {
        let same = FlickFilter(examples: [true, false, true, false, true, false].enumerated().map {
            FlickExample(real: $0.element, act: "left", path: meant(Double($0.offset) * 0.001))
        })
        XCTAssertFalse(same.worthUsing)
        XCTAssertFalse(FlickFilter(examples: [FlickExample(real: true, act: "left", path: meant(0))]).worthUsing)
    }

    func testTheLessonAsksEachWayThenForMovingAbout() {
        var lesson = FlickLesson(at: 0)
        var t = 0.0
        lesson.take("left", path: meant(0), at: 0.5)
        XCTAssertTrue(lesson.examples.isEmpty, "the first moment is for reading")
        for way in FlickLesson.ways {
            XCTAssertTrue(lesson.prompt.contains(way.uppercased()))
            t += 2
            for _ in 0..<5 { lesson.take(way, path: meant(0), at: t) }
        }
        XCTAssertTrue(lesson.prompt.contains("move your hand about"))
        lesson.take("left", path: coming(0), at: t + 2)
        lesson.tick(at: t + 30)
        XCTAssertTrue(lesson.done)
        XCTAssertEqual(lesson.examples.filter(\.real).count, 20)
        XCTAssertEqual(lesson.examples.filter { !$0.real }.count, 1)
    }

    func testAWayThatIsNeverFlickedIsPassedOver() {
        var lesson = FlickLesson(at: 0)
        lesson.tick(at: 16)
        XCTAssertTrue(lesson.prompt.contains("RIGHT"))
    }

    func testWhatWasLearnedSurvivesInItsFile() {
        let store = FlickStore(file: FileManager.default.temporaryDirectory.appendingPathComponent("flicks-\(UUID()).json"))
        XCTAssertNil(store.load())
        store.save(filter)
        XCTAssertEqual(store.load(), filter)
        try? FileManager.default.removeItem(at: store.file)
    }
}
