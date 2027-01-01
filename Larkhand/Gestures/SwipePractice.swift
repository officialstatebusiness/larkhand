import AppKit
import SwiftUI

// A one-minute swipe practice: ten cues, each marked caught, missed or the wrong way. What is kept is where the
// hand was at each look, as numbers, in a folder on this Mac. Never a picture.

struct SwipePractice {
    enum Mark: String { case caught, missed, wrong }

    static let ready: TimeInterval = 1.5
    static let open: TimeInterval = 3
    static let ways = ["left", "right"]

    let cues: [String]
    private(set) var marks: [Mark?]
    private(set) var lines: [[String: Any]] = []
    private let began: TimeInterval

    /// Five each way, mixed.
    static func mix() -> [String] { (ways + ways + ways + ways + ways).shuffled() }

    init(at now: TimeInterval, cues: [String] = SwipePractice.mix()) {
        began = now
        self.cues = cues
        marks = Array(repeating: nil, count: cues.count)
    }

    private var each: TimeInterval { Self.ready + Self.open }

    /// Which cue the clock is on, and whether it is time to swipe.
    func moment(at now: TimeInterval) -> (cue: Int, go: Bool) {
        let t = max(0, now - began)
        return (Int(t / each), t.truncatingRemainder(dividingBy: each) >= Self.ready)
    }

    func done(at now: TimeInterval) -> Bool { moment(at: now).cue >= cues.count }

    /// One look from the camera page: the hand, and the swipe it read there, if any.
    mutating func take(_ way: String?, hand: Any?, at now: TimeInterval) {
        settle(at: now)
        let (cue, go) = moment(at: now)
        guard cue < cues.count else { return }
        lines.append(["t": ((now - began) * 1000).rounded(), "cue": cue + 1, "hand": Self.positions(hand)])
        // A swipe while getting ready is the way back from the last one.
        guard go, marks[cue] == nil, let way, Self.ways.contains(way) else { return }
        marks[cue] = way == cues[cue] ? .caught : .wrong
    }

    /// Cues whose time has passed with nothing read were missed.
    mutating func settle(at now: TimeInterval) {
        for i in 0..<min(moment(at: now).cue, cues.count) where marks[i] == nil { marks[i] = .missed }
    }

    /// Only positions and the hand's shape name go into the file, whatever the page sent.
    static func positions(_ hand: Any?) -> Any {
        guard let hand = hand as? [String: Any] else { return NSNull() }
        func points(_ list: Any?) -> Any {
            guard let list = list as? [[String: Any]] else { return NSNull() }
            return list.map { p in ["x": p["x"] as? Double ?? 0, "y": p["y"] as? Double ?? 0, "z": p["z"] as? Double ?? 0] }
        }
        return ["points": points(hand["points"]), "world": points(hand["world"]),
                "gesture": hand["gesture"] as? String ?? "", "score": hand["score"] as? Double ?? 0]
    }

    func prompt(at now: TimeInterval) -> String {
        let (cue, go) = moment(at: now)
        guard cue < cues.count else { return report }
        let way = cues[cue].uppercased()
        if !go { return "Get ready: \(way)" }
        switch marks[cue] {
        case .caught: return "Caught. Bring your hand back."
        case .wrong: return "Read the wrong way. Bring your hand back."
        default: return "NOW: swipe \(way)"
        }
    }

    var report: String {
        func n(_ m: Mark) -> Int { marks.filter { $0 == m }.count }
        return "Caught \(n(.caught)) of \(n(.caught) + n(.missed) + n(.wrong)). Missed \(n(.missed)), wrong way \(n(.wrong))."
    }

    /// The file, in the same shape as the research recordings: a first line about the run, then one line per look.
    func file(savedAt: String) -> String {
        let meta: [String: Any] = ["meta": ["label": "practice-open-left-right", "expect": cues, "cues": cues.count,
                                            "marks": marks.map { $0?.rawValue ?? "" }, "savedAt": savedAt]]
        return ([meta] + lines).compactMap { line in
            (try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
        }.joined(separator: "\n") + "\n"
    }
}

struct SwipePracticeStore {
    var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Larkhand/swipe-practice")

    func save(_ practice: SwipePractice, at date: Date = Date()) {
        guard !practice.lines.isEmpty else { return }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let name = stamp.string(from: date)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? practice.file(savedAt: name).write(to: folder.appendingPathComponent(name + "_practice-open-left-right.jsonl"),
                                                atomically: true, encoding: .utf8)
    }

    /// Forgetting moves the folder to the Trash.
    func forget() { try? FileManager.default.trashItem(at: folder, resultingItemURL: nil) }
}

@MainActor
final class SwipePracticeWindow {
    static let shared = SwipePracticeWindow()
    private var panel: NSPanel?
    private var watch: NSObjectProtocol?
    var content: NSView? { panel?.contentView }

    func show(_ control: HandControl) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 220), styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.title = "Practice swipes"
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: SwipePracticeView(hands: control))
            p.center()
            watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { [weak control] _ in
                Task { @MainActor in control?.stopSwipePractice() }
            }
            panel = p
        }
        panel?.orderFrontRegardless()
    }
}

private struct SwipePracticeView: View {
    @ObservedObject var hands: HandControl

    var body: some View {
        VStack(spacing: 16) {
            Text(hands.trialPrompt).font(.title.weight(.semibold)).multilineTextAlignment(.center)
            HStack(spacing: 6) {
                ForEach(Array(hands.trialMarks.enumerated()), id: \.offset) { _, mark in
                    Image(systemName: mark == .caught ? "checkmark.circle.fill" : mark == .wrong ? "arrow.uturn.left.circle.fill"
                        : mark == .missed ? "xmark.circle.fill" : "circle")
                        .foregroundStyle(mark == .caught ? Color.green : mark == nil ? Color.secondary : Color.orange)
                        .font(.title2)
                        .accessibilityLabel(mark?.rawValue ?? "to come")
                }
            }
            Text("Use an open hand. Nothing on the Mac moves while you practise.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Again") { hands.startSwipePractice() }.disabled(!hands.running)
                Button("Stop") { hands.stopSwipePractice() }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
