import XCTest
@testable import Larkhand

@MainActor
final class HelperTests: XCTestCase {
    private let interpreter = Interpreter(registry: BuiltIns.registry())

    private func id(_ text: String) -> String {
        if case .steps(let s) = interpreter.understand(text) { return s.map(\.command.id).joined(separator: " → ") }
        return "?"
    }

    private func keys(_ s: String) -> [String] { Utterance(s).keys }

    func testCalculator() {
        XCTAssertEqual(Calculator.evaluate(keys("12 times 7")), 84)
        XCTAssertEqual(Calculator.evaluate(keys("15 percent of 80")), 12)
        XCTAssertEqual(Calculator.evaluate(keys("2 plus 3 times 4")), 14)
        XCTAssertEqual(Calculator.evaluate(keys("one hundred divided by eight")), 12.5)
        XCTAssertEqual(Calculator.evaluate(keys("5 squared")), 25)
        XCTAssertEqual(Calculator.evaluate(keys("2 to the power of 10")), 1024)
        XCTAssertEqual(Calculator.evaluate(keys("square root of 81")), 9)
        XCTAssertEqual(Calculator.evaluate(keys("three point five minus one")), 2.5)
        XCTAssertNil(Calculator.evaluate(keys("the weather")))
        XCTAssertNil(Calculator.evaluate(keys("plus plus")))
        XCTAssertTrue(Calculator.evaluate(keys("1 divided by 0"))?.isNaN ?? false)
    }

    func testUnits() {
        XCTAssertEqual(Units.convert(5, from: Units.unit(["miles"])!, to: Units.unit(["kilometers"])!)!, 8.047, accuracy: 0.001)
        XCTAssertEqual(Units.convert(212, from: Units.unit(["degrees", "fahrenheit"])!, to: Units.unit(["celsius"])!)!, 100, accuracy: 0.001)
        XCTAssertNil(Units.convert(1, from: Units.unit(["miles"])!, to: Units.unit(["pounds"])!))
        XCTAssertEqual(Amount.split(keys("5.5 miles"))?.0, 5.5)
        XCTAssertEqual(Amount.split(keys("five point five miles"))?.0, 5.5)
        XCTAssertEqual(Amount.split(keys("two and a half cups"))?.0, 2.5)
    }

    func testDurations() {
        XCTAssertEqual(Duration.seconds(keys("5 minutes")), 300)
        XCTAssertEqual(Duration.seconds(keys("an hour and a half")), 5400)
        XCTAssertEqual(Duration.seconds(keys("1 hour 30 minutes")), 5400)
        XCTAssertEqual(Duration.seconds(keys("half an hour")), 1800)
        XCTAssertEqual(Duration.seconds(keys("ninety seconds")), 90)
        XCTAssertNil(Duration.seconds(keys("a while")))
        XCTAssertEqual(Duration.spoken(5400), "1 hour and 30 minutes")
    }

    func testTimerCenter() {
        let center = TimerCenter()
        center.add(after: 600, label: "tea", reminder: true)
        XCTAssertTrue(center.summary().contains("tea"))
        XCTAssertEqual(center.cancelAll(), 1)
        XCTAssertEqual(center.summary(), "No timers or reminders are running.")
    }

    func testNewPhrases() {
        XCTAssertEqual(id("set a timer for 10 minutes"), "timer.set")
        XCTAssertEqual(id("remind me to call Sam in an hour"), "timer.remind")
        XCTAssertEqual(id("what's 12 times 7"), "calc")
        XCTAssertEqual(id("what's the weather"), "web.weather")        // not arithmetic
        XCTAssertEqual(id("what's the volume"), "vol.get")
        XCTAssertEqual(id("what's 70 fahrenheit in celsius"), "convert")
        XCTAssertEqual(id("how many cups in a liter"), "convert")
        XCTAssertEqual(id("go to tab 3"), "tab.number")
        XCTAssertEqual(id("go to Safari"), "app.switch")
        XCTAssertEqual(id("zoom in"), "zoom.in")
        XCTAssertEqual(id("zoom the window"), "win.maximize")
        XCTAssertEqual(id("say good morning"), "say")
        XCTAssertEqual(id("say that again"), "k.repeat")
        XCTAssertEqual(id("summarize this"), "ai.summarize")
        XCTAssertEqual(id("what does this mean"), "ai.explain")
        XCTAssertEqual(id("what does serendipity mean"), "define")
        XCTAssertEqual(id("translate this into French"), "ai.translate")
        XCTAssertEqual(id("open the file called budget"), "file.open")
        XCTAssertEqual(id("stop the timer"), "timer.cancel")
        XCTAssertEqual(id("show all windows"), "missionControl")
    }

    func testQuestionDetection() {
        XCTAssertTrue(AppleIntelligence.looksLikeQuestion("how far away is the moon"))
        XCTAssertTrue(AppleIntelligence.looksLikeQuestion("Who wrote Hamlet?"))
        XCTAssertFalse(AppleIntelligence.looksLikeQuestion("crank it"))
    }

    /// Understanding must stay fast: every request goes through it.
    func testUnderstandingIsFast() {
        let sentences = interpreter.registry.commands.flatMap(\.examples)
        let start = Date()
        for s in sentences { _ = interpreter.understand(s) }
        let perSentence = Date().timeIntervalSince(start) / Double(sentences.count)
        XCTAssertLessThan(perSentence, 0.02, "understanding took \(perSentence * 1000) ms per sentence")
    }
}
