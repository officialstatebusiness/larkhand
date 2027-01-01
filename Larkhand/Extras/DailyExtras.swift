import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The second set of optional extras: lists, "where was I", word count, the sum card, the privacy curtain and
// the stretch nudge. Each is reached only when its switch in Settings › Extras is on.

// MARK: - A small card

/// A card at the top of the screen for an answer or a list. Click it to close; it also closes by itself.
@MainActor
final class AnswerCard {
    static let shared = AnswerCard()
    private var panel: NSPanel?
    private var closing: DispatchWorkItem?

    func show(title: String, lines: [String], seconds: TimeInterval = 12) {
        let view = VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.system(size: lines.count == 1 ? 20 : 14)).lineLimit(3) }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { [weak self] in self?.hide() }
        let p = panel ?? FloatingCard.make()
        FloatingCard.fill(p, with: view) { area, size in NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 16) }
        panel = p
        closing?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.hide() }
        closing = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func hide() {
        closing?.cancel()
        closing = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

@MainActor
enum FloatingCard {
    static func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return p
    }

    static func fill<V: View>(_ p: NSPanel, with view: V, place: (NSRect, NSSize) -> NSPoint) {
        let host = NSHostingView(rootView: view)
        p.contentView = host
        p.setContentSize(host.fittingSize)
        if let area = NSScreen.main?.visibleFrame { p.setFrameOrigin(place(area, p.frame.size)) }
        p.orderFrontRegardless()
    }
}

/// Which finished commands get the sum card, and what it says.
enum SumCard {
    static func text(actions: [String], message: String, ok: Bool) -> String? {
        guard ok, actions == ["calc"] || actions == ["convert"] else { return nil }
        var t = message
        if t.hasPrefix("That's ") { t.removeFirst(7) }
        return t.hasSuffix(".") ? String(t.dropLast()) : t
    }
}

// MARK: - Shopping and to-do lists

enum ListKind: String, Codable, Equatable {
    case shopping, todo
    var title: String { self == .shopping ? "Shopping list" : "To-do list" }
}

struct ListItem: Codable, Equatable {
    var text: String
    var kind: ListKind
    var done = false
}

/// The two lists, kept only on this Mac (Application Support/Larkhand/lists.json).
@MainActor
final class ListStore {
    static let shared = ListStore()
    let file: URL
    private(set) var items: [ListItem] = []

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Larkhand", isDirectory: true)
        file = base.appendingPathComponent("lists.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([ListItem].self, from: data) { items = saved }
    }

    private func save() throws {
        // A file that is there but unreadable is left alone rather than written over.
        if items.isEmpty == false, let old = try? Data(contentsOf: file), (try? JSONDecoder().decode([ListItem].self, from: old)) == nil {
            throw LarkhandError.cannotDo("The list file looks damaged, so I haven't written over it.")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: .atomic)
    }

    func add(_ text: String, to kind: ListKind) throws -> [String] {
        let new = text.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")) }.filter { !$0.isEmpty }
        items += new.map { ListItem(text: $0, kind: kind) }
        try save()
        return new
    }

    enum Ticked: Equatable { case done(String), notFound, several([String]) }

    /// Exact words first, then an item containing them. More than one different match ticks nothing.
    func tick(_ spoken: String, on kind: ListKind?) throws -> Ticked {
        let wanted = Utterance(spoken).keys
        guard !wanted.isEmpty else { return .notFound }
        let open = items.indices.filter { !items[$0].done && (kind == nil || items[$0].kind == kind) }
        var found = open.filter { Utterance(items[$0].text).keys == wanted }
        if found.isEmpty {
            found = open.filter { i in
                (" " + Utterance(items[i].text).keys.joined(separator: " ") + " ").contains(" " + wanted.joined(separator: " ") + " ")
            }
        }
        guard let first = found.first else { return .notFound }
        let names = Set(found.map { Utterance(items[$0].text).keys })
        if names.count > 1 { return .several(found.map { items[$0].text }) }
        items[first].done = true
        try save()
        return .done(items[first].text)
    }

    func list(_ kind: ListKind) -> [ListItem] { items.filter { $0.kind == kind } }

    func removeTicked() throws -> Int {
        let before = items.count
        items.removeAll(where: \.done)
        if items.count != before { try save() }
        return before - items.count
    }
}

/// The sentences for the lists.
enum ListWords {
    private static let names: [([String], ListKind)] = [
        (["shopping", "list"], .shopping), (["grocery", "list"], .shopping),
        (["to", "do", "list"], .todo), (["todo", "list"], .todo), (["to-do", "list"], .todo),
    ]

    /// Takes "… (to|on|from) [my|the] shopping list" off the end.
    private static func ending(_ keys: [String], after joins: [String]) -> (rest: Int, kind: ListKind)? {
        for (name, kind) in names where keys.count > name.count && Array(keys.suffix(name.count)) == name {
            var end = keys.count - name.count
            if end > 0, ["my", "the"].contains(keys[end - 1]) { end -= 1 }
            guard end > 0, joins.contains(keys[end - 1]) else { continue }
            return (end - 1, kind)
        }
        return nil
    }

    static func read(_ said: Utterance) -> ExtraIntent? {
        let keys = said.keys
        let line = keys.joined(separator: " ")
        if ["remove ticked items", "clear ticked items", "remove done items", "clear done items"].contains(line) { return .removeTicked }
        for (name, kind) in names {
            let list = name.joined(separator: " ")
            for lead in ["read", "read me", "read out", "show", "show me", "what's on", "whats on", "what is on"]
            where [" ", " my ", " the "].contains(where: { line == lead + $0 + list }) {
                return .listRead(kind)
            }
        }
        if let first = keys.first, ["add", "put"].contains(first), let e = ending(keys, after: ["to", "on"]), e.rest > 1 {
            return .listAdd(said.original(1..<e.rest), e.kind)
        }
        if keys.count > 2, ["tick", "check", "cross"].contains(keys[0]) {
            let e = ending(keys, after: ["on", "from", "off"])
            var from = 1, to = e?.rest ?? keys.count
            if keys[1] == "off" { from = 2 }
            else if to > 2, keys[to - 1] == "off" { to -= 1 }                       // "tick milk off"
            else if let e, keys[e.rest] == "off" { to = e.rest }                    // "tick milk off my list"
            else { return nil }
            guard from < to else { return nil }
            return .listTick(said.original(from..<to), e?.kind)
        }
        return nil
    }
}

// MARK: - Where was I

/// The last document or web page. Only what Larkhand opened itself (noted while the switch is on) and what
/// macOS lists as recently used. Nothing on the screen is watched.
enum LastPlace {
    struct Found: Equatable {
        var url: URL
        var date: Date
    }

    /// Files that would run something when opened are never reopened.
    static func isDocument(_ url: URL) -> Bool {
        if ["http", "https"].contains(url.scheme) { return true }
        guard url.isFileURL, !url.path.contains("/Library/"), !url.path.contains("/.") else { return false }
        if ["command", "tool", "terminal", "pkg", "mpkg", "dmg", "workflow", "shortcut", "fileloc", "inetloc", "jar", "app"]
            .contains(url.pathExtension.lowercased()) { return false }
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .content) else { return false }
        return !type.conforms(to: .executable) && !type.conforms(to: .script) && !type.conforms(to: .audiovisualContent)
    }

    static func choose(_ own: Found?, _ recent: Found?, exists: (URL) -> Bool = { !$0.isFileURL || FileManager.default.fileExists(atPath: $0.path) }) -> Found? {
        [own, recent].compactMap { $0 }.filter { isDocument($0.url) && exists($0.url) }.max { $0.date < $1.date }
    }

    /// The most recently used document in the home folder, from Spotlight (what Finder's Recents shows).
    @MainActor
    static func systemRecent() async -> Found? {
        await RecentQuery().run()
    }
}

@MainActor
private final class RecentQuery: NSObject {
    private let query = NSMetadataQuery()
    private var continuation: CheckedContinuation<LastPlace.Found?, Never>?

    func run() async -> LastPlace.Found? {
        await withCheckedContinuation { c in
            continuation = c
            query.predicate = NSPredicate(format: "%K > %@", "kMDItemLastUsedDate", Date().addingTimeInterval(-30 * 86400) as NSDate)
            query.searchScopes = [NSMetadataQueryUserHomeScope]
            NotificationCenter.default.addObserver(self, selector: #selector(done), name: .NSMetadataQueryDidFinishGathering, object: query)
            query.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in finish(nil) }
        }
    }

    @objc private func done() {
        query.stop()
        var best: LastPlace.Found?
        for i in 0..<query.resultCount {
            guard let item = query.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  let date = item.value(forAttribute: "kMDItemLastUsedDate") as? Date,
                  date > (best?.date ?? .distantPast) else { continue }
            let url = URL(fileURLWithPath: path)
            if LastPlace.isDocument(url) { best = LastPlace.Found(url: url, date: date) }
        }
        finish(best)
    }

    private func finish(_ found: LastPlace.Found?) {
        guard let c = continuation else { return }
        continuation = nil
        query.stop()
        NotificationCenter.default.removeObserver(self)
        c.resume(returning: found)
    }
}

// MARK: - Word count

enum WordCount {
    static let perMinute = 200

    static func words(_ text: String) -> Int {
        var n = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        return n
    }

    static func report(_ text: String) -> String {
        let n = words(text)
        let minutes = Int((Double(n) / Double(perMinute)).rounded())
        let time = n < perMinute ? "Under a minute" : "About \(minutes) minute\(minutes == 1 ? "" : "s")"
        return "\(n) word\(n == 1 ? "" : "s"). \(time) to read."
    }
}

// MARK: - Privacy curtain

/// An open hand, fingers up, held still. A flick moves too far to count, and no other gesture uses a still open
/// hand. After it fires, the hand has to drop or close before it can fire again.
struct CurtainGesture {
    var hold = 1.5
    var drift = 0.05
    private var since: TimeInterval?
    private var seen: TimeInterval = -10
    private var anchor = CGPoint.zero
    private var fired = false

    mutating func read(open: Bool, at point: CGPoint, time: TimeInterval) -> Bool {
        guard open else {
            if time - seen > 0.5 { since = nil; fired = false }
            return false
        }
        seen = time
        if fired { return false }
        if since == nil || hypot(point.x - anchor.x, point.y - anchor.y) > drift {
            since = time
            anchor = point
            return false
        }
        guard time - since! >= hold else { return false }
        fired = true
        return true
    }
}

/// Covers every screen. It hides what is showing; it does not lock the Mac, and the keyboard still reaches the
/// app underneath.
@MainActor
final class Curtain {
    static let shared = Curtain()
    static let note = "This is a visual cover, not a lock."
    static let level = NSWindow.Level.screenSaver

    private var panels: [NSPanel] = []
    private var screens: NSObjectProtocol?
    var isUp: Bool { !panels.isEmpty }
    var onChange: (Bool) -> Void = { _ in }

    func show() {
        guard !isUp else { return }
        build()
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isUp else { return }
                self.clear()
                self.build()
            }
        }
        onChange(true)
    }

    func hide() {
        guard isUp else { return }
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
        clear()
        onChange(false)
    }

    private func clear() {
        panels.forEach { $0.orderOut(nil); $0.contentView = nil }
        panels = []
    }

    private func build() {
        panels = NSScreen.screens.map { screen in
            let p = NSPanel(contentRect: screen.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = Curtain.level
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: screen.frame.size))
            blur.material = .fullScreenUI
            blur.blendingMode = .behindWindow
            blur.state = .active
            let top = CurtainView(rootView: CurtainText())
            top.frame = blur.bounds
            top.autoresizingMask = [.width, .height]
            blur.addSubview(top)
            p.contentView = blur
            p.setFrame(screen.frame, display: true)
            p.orderFrontRegardless()
            return p
        }
    }
}

private final class CurtainView: NSHostingView<CurtainText> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { Curtain.shared.hide() }
}

private struct CurtainText: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.82)
            VStack(spacing: 10) {
                Text("Privacy curtain").font(.title.weight(.semibold))
                Text("Click, press Esc, say “uncover”, or hold an open hand up.")
                Text(Curtain.note).font(.callout).opacity(0.7)
            }
            .foregroundStyle(.white)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Stretch and eye-rest nudge

enum NudgeKind: Equatable {
    case eyes, stretch
    static func number(_ n: Int) -> NudgeKind { n % 2 == 0 ? .eyes : .stretch }
    var title: String { self == .eyes ? "Rest your eyes" : "Time to stretch" }
    var words: String {
        self == .eyes ? "Look at something far away, about 6 metres or 20 feet, for 20 seconds. Blink a few times."
                      : "Stand up, reach both arms overhead, and breathe slowly for 20 seconds."
    }
}

/// Runs a timer only while the switch is on.
@MainActor
final class Nudge {
    static let shared = Nudge()
    private var timer: Timer?
    private var minutes = 0
    private var count = 0
    private var panel: NSPanel?
    private var closing: DispatchWorkItem?

    private init() {
        // Time asleep doesn't count: start the wait again on waking.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.minutes > 0 else { return }
                let m = self.minutes
                self.apply(on: false, minutes: 0)
                self.apply(on: true, minutes: m)
            }
        }
    }

    func apply(on: Bool, minutes wanted: Int) {
        let m = on ? max(1, wanted) : 0
        guard m != minutes else { return }
        minutes = m
        timer?.invalidate()
        timer = nil
        if m == 0 { hide(); return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(m) * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
    }

    private func fire() {
        guard !Curtain.shared.isUp else { return }
        let kind = NudgeKind.number(count)
        count += 1
        let p = panel ?? FloatingCard.make()
        FloatingCard.fill(p, with: NudgeView(kind: kind) { [weak self] in self?.hide() }) { area, size in
            NSPoint(x: area.minX + 16, y: area.maxY - size.height - 16)
        }
        panel = p
        closing?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.hide() }
        closing = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: item)
    }

    private func hide() {
        closing?.cancel()
        closing = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

struct NudgeView: View {
    let kind: NudgeKind
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind.title).font(.headline)
            NudgePicture(kind: kind).frame(width: 220, height: 110)
            Text(kind.words).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Button("Done", action: close)
        }
        .padding(14)
        .frame(width: 250, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Simple line drawings: an eye looking across to a far tree, or a figure reaching up.
struct NudgePicture: View {
    let kind: NudgeKind

    var body: some View {
        Canvas { context, _ in
            var line = Path()
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            func stroke(_ points: [CGPoint]) { line.addLines(points) }
            if kind == .eyes {
                line.move(to: at(16, 62))
                line.addQuadCurve(to: at(84, 62), control: at(50, 30))
                line.addQuadCurve(to: at(16, 62), control: at(50, 94))
                line.addEllipse(in: CGRect(x: 47, y: 51, width: 22, height: 22))
                for x in stride(from: CGFloat(96), to: 160, by: 16) { stroke([at(x, 62), at(x + 8, 62)]) }
                line.addEllipse(in: CGRect(x: 170, y: 36, width: 30, height: 36))
                stroke([at(185, 72), at(185, 96)])
                stroke([at(160, 96), at(212, 96)])
            } else {
                line.addEllipse(in: CGRect(x: 100, y: 22, width: 20, height: 20))
                stroke([at(110, 42), at(110, 74), at(94, 104)])
                stroke([at(110, 74), at(126, 104)])
                stroke([at(110, 50), at(90, 30), at(96, 6)])
                stroke([at(110, 50), at(130, 30), at(124, 6)])
                for x in [CGFloat(70), 150] { stroke([at(x, 30), at(x, 8)]); stroke([at(x - 6, 16), at(x, 8), at(x + 6, 16)]) }
            }
            context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if kind == .eyes { context.fill(Path(ellipseIn: CGRect(x: 54, y: 58, width: 8, height: 8)), with: .foreground) }
        }
        .accessibilityLabel(kind.words)
    }
}

// MARK: - What the assistant does with these

extension Assistant {
    func listAct(_ intent: ExtraIntent, store: ListStore = .shared) {
        do {
            var said: String
            var kind: ListKind?
            switch intent {
            case .listAdd(let text, let k):
                let added = try store.add(text, to: k)
                guard !added.isEmpty else { finish(message: "I didn't catch what to add.", ok: false, speak: true); return }
                said = "Added \(added.joined(separator: ", ")) to your \(k.title.lowercased())."
                kind = k
            case .listTick(let text, let k):
                switch try store.tick(text, on: k) {
                case .done(let item): said = "Ticked off \(item)."; kind = store.items.last { $0.text == item && $0.done }?.kind
                case .notFound: finish(message: "I couldn't find “\(text)” still to do on your list.", ok: false, speak: true); return
                case .several(let names): finish(message: "Which one: \(names.joined(separator: ", or "))?", ok: false, speak: true); return
                }
            case .listRead(let k):
                let left = store.list(k).filter { !$0.done }.map(\.text)
                said = left.isEmpty ? "Nothing left on your \(k.title.lowercased())." : "On your \(k.title.lowercased()): \(left.joined(separator: ", "))."
                kind = k
            case .removeTicked:
                let n = try store.removeTicked()
                said = n == 0 ? "Nothing was ticked." : "Removed \(n) ticked item\(n == 1 ? "" : "s")."
            default:
                return
            }
            if let kind {
                let rows = store.list(kind).map { ($0.done ? "☑ " : "☐ ") + $0.text }
                if !rows.isEmpty { AnswerCard.shared.show(title: kind.title, lines: Array(rows.suffix(15))) }
            }
            finish(message: said, ok: true, speak: true)
        } catch {
            finish(message: LarkhandError.wrap(error).errorDescription ?? "I couldn't save the list.", ok: false, speak: true)
        }
    }

    func reopenLastPlace() {
        Task { [weak self] in
            let recent = await LastPlace.systemRecent()
            guard let self, self.phase != .paused else { return }
            guard let found = LastPlace.choose(self.extras.lastPlace, recent) else {
                self.finish(message: "I don't have a recent document or page to reopen.", ok: false, speak: true)
                return
            }
            let name = found.url.isFileURL ? found.url.lastPathComponent : found.url.host ?? "the page"
            let ok = NSWorkspace.shared.open(found.url)
            self.finish(message: ok ? "Reopened \(name)." : "\(name) wouldn't open.", ok: ok, speak: true)
        }
    }
}
