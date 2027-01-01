import Foundation

// Fitting the hand zoom to your own reach. You move your hand nearer and farther for a few seconds; one zoom step is
// then set so that a comfortable sweep gives about two. Only hand sizes are looked at, and only the result is kept.

struct ZoomLesson {
    static let key = "handZoomStep"
    var length: TimeInterval = 12
    /// Time to read the words and lift the hand.
    var settle: TimeInterval = 2
    /// Looks needed, about three seconds' worth.
    var needed = 90
    private let began: TimeInterval
    private(set) var spans: [Double] = []

    init(at now: TimeInterval) { began = now }

    var prompt: String { "Hold your hand up and move it nearer, then farther, a few times. As far as is comfortable." }

    mutating func take(_ span: Double, at now: TimeInterval) {
        if now - began >= settle && span > 0 { spans.append(span) }
    }

    func done(at now: TimeInterval) -> Bool { now - began >= length }

    /// How many times bigger the hand looks when near than when far, leaving out the stray extremes.
    var travel: Double? {
        guard spans.count >= needed else { return nil }
        let sorted = spans.sorted()
        let low = sorted[sorted.count / 10], high = sorted[sorted.count * 9 / 10]
        return low > 0 ? high / low : nil
    }

    /// Nil when the hand hardly moved: there is nothing to fit to.
    var step: Double? {
        guard let travel, travel >= 1.12 else { return nil }
        return min(1.25, max(1.06, pow(travel, 0.45)))
    }
}
