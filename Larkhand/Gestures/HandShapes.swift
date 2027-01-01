import Foundation

// Your own hand shapes: show one for a couple of seconds, give it words, and holding it says those words to Larkhand.
// Nothing but 63 numbers per look is kept: the hand's joints, measured from the wrist. No pictures.

/// A taught shape.
struct HandShape: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// What holding the shape says to Larkhand.
    var words: String
    var samples: [[Double]]

    /// The joints measured from the wrist, in palm lengths, so distance from the camera and place don't matter.
    /// `raw` is 21 points as x, y, z. Nil if it isn't a whole hand.
    static func features(_ raw: [Double]) -> [Double]? {
        guard raw.count == 63 else { return nil }
        let wrist = Array(raw[0..<3])
        let out = raw.enumerated().map { $0.element - wrist[$0.offset % 3] }
        let palm = hypot(hypot(out[27], out[28]), out[29])
        return palm > 1e-4 ? out.map { $0 / palm } : nil
    }

    /// How different two shapes are: the average distance between matching joints, in palm lengths.
    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == 63, b.count == 63 else { return .infinity }
        var total = 0.0
        for i in stride(from: 0, to: 63, by: 3) {
            let x = a[i] - b[i], y = a[i + 1] - b[i + 1], z = a[i + 2] - b[i + 2]
            total += (x * x + y * y + z * z).squareRoot()
        }
        return total / 21
    }

    func nearest(_ features: [Double]) -> Double {
        samples.map { Self.distance($0, features) }.min() ?? .infinity
    }

    /// How close counts as this shape: wider if the examples themselves varied, within fixed limits.
    var reach: Double {
        guard let first = samples.first else { return 0 }
        let spread = samples.map { Self.distance($0, first) }.max() ?? 0
        return min(0.3, max(0.16, spread * 1.5))
    }

    /// The one shape this look is, or nil if none is close enough or two are too alike to tell.
    static func match(_ features: [Double], in shapes: [HandShape]) -> HandShape? {
        let ranked = shapes.map { ($0, $0.nearest(features)) }.sorted { $0.1 < $1.1 }
        guard let best = ranked.first, best.1 <= best.0.reach else { return nil }
        if ranked.count > 1 && ranked[1].1 - best.1 < 0.04 { return nil }
        return best.0
    }
}

/// The taught shapes, kept in a small file.
struct HandShapeStore {
    var file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Larkhand/handshapes.json")

    func load() -> [HandShape] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([HandShape].self, from: $0) } ?? []
    }

    func save(_ shapes: [HandShape]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(shapes).write(to: file, options: .atomic)
    }
}

/// Turns a stream of looks into "that shape was held".
struct HandShapeReader {
    var hold = 0.6
    private var current: UUID?
    private var since: TimeInterval = 0
    private var fired = false
    private var lost: TimeInterval?

    /// The shape to act on, once for each time it is shown and held.
    mutating func read(_ match: HandShape?, at now: TimeInterval) -> HandShape? {
        guard let match else {
            // One bad look is not letting go.
            if lost == nil { lost = now }
            if now - (lost ?? now) > 0.25 { current = nil; fired = false }
            return nil
        }
        lost = nil
        if match.id != current { current = match.id; since = now; fired = false; return nil }
        guard !fired, now - since >= hold else { return nil }
        fired = true
        return match
    }
}

/// Collects the examples of a new shape: a short countdown, then a couple of seconds of looking.
struct HandShapeRecorder {
    var countdown = 3.0
    var length = 2.0
    var wanted = 8
    private(set) var began: TimeInterval
    private(set) var samples: [[Double]] = []

    init(at now: TimeInterval) { began = now }

    enum Step: Equatable {
        case getReady(Int)
        case hold
        case done([[Double]])
        case failed
    }

    mutating func take(_ features: [Double]?, at now: TimeInterval) -> Step {
        let t = now - began
        if t < countdown { return .getReady(Int((countdown - t).rounded(.up))) }
        if t < countdown + length {
            if let features { samples.append(features) }
            return .hold
        }
        return samples.count >= wanted ? .done(samples) : .failed
    }
}
