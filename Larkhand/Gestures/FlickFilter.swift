import Foundation

// Learning your flicks. The built-in rule still finds them; what is learned here can only turn one down, when it
// looks like your hand coming back or just moving about. It never adds one. Only a few hand positions are kept.

/// The last moment of the hand's movement.
struct FlickTrail {
    var window = 0.9
    private var looks: [(t: TimeInterval, x: Double, y: Double)] = []

    mutating func add(x: Double, y: Double, at now: TimeInterval) {
        looks.append((now, x, y))
        looks.removeAll { now - $0.t > window }
    }

    mutating func clear() { looks = [] }

    /// Eight places at even moments across the window, each measured from where the hand is now.
    func path(at now: TimeInterval) -> [Double]? {
        guard looks.count >= 3, let last = looks.last, let first = looks.first else { return nil }
        return (0..<8).flatMap { i -> [Double] in
            let t = now - window + window * Double(i) / 7
            var at = (x: first.x, y: first.y)
            if let after = looks.firstIndex(where: { $0.t >= t }) {
                if after > 0 {
                    let a = looks[after - 1], b = looks[after]
                    let share = (t - a.t) / max(0.001, b.t - a.t)
                    at = (a.x + (b.x - a.x) * share, a.y + (b.y - a.y) * share)
                }
            } else {
                at = (last.x, last.y)
            }
            return [at.x - last.x, at.y - last.y]
        }
    }
}

struct FlickExample: Codable, Equatable {
    /// True for a flick you meant.
    var real: Bool
    /// What the built-in rule called it.
    var act: String
    var path: [Double]
}

struct FlickFilter: Codable, Equatable {
    var examples: [FlickExample] = []

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var total = 0.0
        for i in stride(from: 0, to: a.count - 1, by: 2) { total += hypot(a[i] - b[i], a[i + 1] - b[i + 1]) }
        return total / Double(a.count / 2)
    }

    /// False only when this is clearly closer to a movement you didn't mean than to any flick you did.
    func keeps(_ act: String, _ path: [Double]) -> Bool {
        func nearest(_ real: Bool) -> Double? {
            examples.filter { $0.real == real && $0.act == act }.map { Self.distance($0.path, path) }.min()
        }
        guard let meant = nearest(true), let stray = nearest(false) else { return true }
        return stray >= meant * 0.8
    }

    /// Each example judged by all the others.
    func score() -> (real: Int, kept: Int, stray: Int, stopped: Int) {
        var s = (real: 0, kept: 0, stray: 0, stopped: 0)
        for (i, e) in examples.enumerated() {
            var others = self
            others.examples.remove(at: i)
            let keeps = others.keeps(e.act, e.path)
            if e.real { s.real += 1; s.kept += keeps ? 1 : 0 } else { s.stray += 1; s.stopped += keeps ? 0 : 1 }
        }
        return s
    }

    /// Used only if, on your own movements, it stops some strays and loses hardly any real flick.
    var worthUsing: Bool {
        let s = score()
        return s.real > 0 && s.stopped > 0 && (s.real - s.kept) * 20 <= s.real
    }

    var report: String {
        let s = score()
        if s.stray == 0 { return "Nothing stray set off a flick, so there is nothing to learn. Flicks stay as they are." }
        let what = "Of \(s.stray) stray flicks it would stop \(s.stopped), keeping \(s.kept) of your \(s.real) real ones."
        return worthUsing ? "Learned. \(what)" : "\(what) Not good enough, so flicks stay as they are."
    }
}

/// The lesson: a few flicks each way, then moving about without flicking.
struct FlickLesson {
    static let ways = ["left", "right", "up", "down"]
    var wanted = 5
    var patience = 15.0
    var freeTime = 25.0
    /// Time to read the words and move the hand into place.
    var settle = 1.5
    private(set) var examples: [FlickExample] = []
    private var step = 0
    private var since: TimeInterval
    private var got = 0

    init(at now: TimeInterval) { since = now }

    var done: Bool { step > Self.ways.count }
    private var way: String? { step < Self.ways.count ? Self.ways[step] : nil }

    var prompt: String {
        if done { return "Done." }
        guard let way else { return "Now move your hand about as you normally would, without meaning to flick." }
        return "Flick \(way.uppercased()) with an open hand (\(got) of \(wanted))."
    }

    /// The built-in rule called a flick.
    mutating func take(_ act: String, path: [Double]?, at now: TimeInterval) {
        tick(at: now)
        guard !done, let path, now - since >= settle else { return }
        let real = act == way
        examples.append(FlickExample(real: real, act: act, path: path))
        if real { got += 1 }
        if way != nil && got >= wanted { next(at: now) }
    }

    /// Moves on when a part has taken long enough.
    mutating func tick(at now: TimeInterval) {
        if !done && now - since >= (way == nil ? freeTime : patience) { next(at: now) }
    }

    private mutating func next(at now: TimeInterval) { step += 1; got = 0; since = now }
}

/// What was learned, kept in a small file.
struct FlickStore {
    var file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Larkhand/flicks.json")

    func load() -> FlickFilter? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(FlickFilter.self, from: $0) }
    }

    func save(_ filter: FlickFilter) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(filter).write(to: file, options: .atomic)
    }

    /// Forgetting moves the file to the Trash.
    func forget() { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
}
