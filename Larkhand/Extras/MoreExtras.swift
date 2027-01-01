import AppKit
import SwiftUI
import ApplicationServices

// MARK: - Undo ("that's not what I said")

/// The kinds of action that can be taken back without risking anything.
enum UndoKind: Equatable {
    case volume, window, typing, frontApp, playPause

    /// Only a single step is taken back; anything else is left alone.
    static func of(_ actions: [String]) -> UndoKind? {
        guard actions.count == 1, let id = actions.first else { return nil }
        if ["vol.set", "vol.up", "vol.down", "vol.mute", "vol.unmute"].contains(id) { return .volume }
        if ["win.place", "win.maximize", "win.nextDisplay"].contains(id) { return .window }
        if id == "type.text" { return .typing }
        if ["app.open", "app.switch", "app.bare"].contains(id) { return .frontApp }
        if id == "media.playPause" { return .playPause }
        return nil
    }
}

struct UndoRecord {
    enum Change {
        case volume(level: Int, muted: Bool)
        case frames([(window: AXNode, frame: CGRect)])
        case typing(NSRunningApplication)
        case front(NSRunningApplication)
        case playPause
    }
    var change: Change
    var at = Date()

    /// How things were before a command ran.
    struct Before {
        var app: NSRunningApplication?
        var volume: Int?
        var muted = false
        var window: (AXNode, CGRect)?

        @MainActor
        static func capture(app: NSRunningApplication?) -> Before {
            var b = Before(app: app, volume: try? SoundLevel.get())
            b.muted = (try? SoundLevel.isMuted()) ?? false
            if let app, Permissions.accessibilityWorks(), let w = try? WindowControl.window(of: app), let f = w.frame { b.window = (w, f) }
            return b
        }

        func record(for kind: UndoKind) -> UndoRecord? {
            switch kind {
            case .volume: return volume.map { UndoRecord(change: .volume(level: $0, muted: muted)) }
            case .window: return window.map { UndoRecord(change: .frames([(window: $0.0, frame: $0.1)])) }
            case .typing: return app.map { UndoRecord(change: .typing($0)) }
            case .frontApp: return app.map { UndoRecord(change: .front($0)) }
            case .playPause: return UndoRecord(change: .playPause)
            }
        }
    }

    @MainActor
    func revert() throws -> String {
        switch change {
        case .volume(let level, let muted):
            try SoundLevel.set(level)
            try SoundLevel.setMuted(muted)
            return "Put the volume back."
        case .frames(let list):
            for item in list {
                item.window.setSize(item.frame.size)
                item.window.setOrigin(item.frame.origin)
                item.window.setSize(item.frame.size)
            }
            return list.count == 1 ? "Put the window back." : "Put the windows back."
        case .typing(let app):
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier, !Keyboard.passwordFieldFocused() else {
                throw LarkhandError.cannotDo("I only undo typing while that app is still in front.")
            }
            try Keyboard.press(KeyCombo.make(6 /* Z */, .maskCommand, "undo"))
            return "Undid the typing."
        case .front(let app):
            app.activate()
            return "Went back to \(app.localizedName ?? "the app before")."
        case .playPause:
            try Keyboard.tap(.playPause)
            return "Done."
        }
    }
}

// MARK: - Voice notes

enum VoiceNote {
    /// Writes a new text file named for the date and time. Never replaces an existing one.
    static func save(_ text: String, in folder: URL, at date: Date = Date(), prefix: String = "Voice note") throws -> URL {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = prefix + " " + stamp.string(from: date)
        var url = folder.appendingPathComponent(name + ".txt")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(n).txt")
            n += 1
        }
        try Data((text + "\n").utf8).write(to: url, options: .withoutOverwriting)
        return url
    }
}

// MARK: - Saved window layout

struct SavedWindow: Codable, Equatable {
    var app: String
    var title: String
    var frame: CGRect
}

@MainActor
enum WindowLayout {
    private static func openWindows() -> [(app: String, window: AXNode)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .flatMap { app -> [(app: String, window: AXNode)] in
                guard let id = app.bundleIdentifier else { return [] }
                return AXNode.application(app.processIdentifier, timeout: 0.5).windows
                    .filter { $0.subrole == "AXStandardWindow" && $0.flag(kAXMinimizedAttribute) != true && $0.flag("AXFullScreen") != true }
                    .map { (app: id, window: $0) }
            }
    }

    static func current() -> [SavedWindow] {
        openWindows().compactMap { w in w.window.frame.map { SavedWindow(app: w.app, title: w.window.title ?? "", frame: $0) } }
    }

    /// For each saved window, which open one it belongs to: same app and title first, then same app in order.
    nonisolated static func match(_ saved: [SavedWindow], to open: [(app: String, title: String)]) -> [Int?] {
        var used = Set<Int>()
        var result = [Int?](repeating: nil, count: saved.count)
        for sameTitle in [true, false] {
            for (i, s) in saved.enumerated() where result[i] == nil {
                if let j = open.indices.first(where: { !used.contains($0) && open[$0].app == s.app && (!sameTitle || open[$0].title == s.title) }) {
                    result[i] = j
                    used.insert(j)
                }
            }
        }
        return result
    }

    /// Moves windows that are already open. Opens nothing. Returns where the moved ones were.
    static func restore(_ saved: [SavedWindow]) -> [(window: AXNode, frame: CGRect)] {
        let open = openWindows()
        var before: [(window: AXNode, frame: CGRect)] = []
        for (s, j) in zip(saved, match(saved, to: open.map { (app: $0.app, title: $0.window.title ?? "") })) {
            // A place that is on no screen now (a display was unplugged) is left alone.
            guard let j, NSScreen.screens.contains(where: { $0.frame.intersects(ScreenSpace.fromAX(s.frame)) }),
                  let was = open[j].window.frame else { continue }
            before.append((window: open[j].window, frame: was))
            open[j].window.setSize(s.frame.size)
            open[j].window.setOrigin(s.frame.origin)
            open[j].window.setSize(s.frame.size)
        }
        return before
    }
}

// MARK: - Timer card

/// A small card listing running timers and reminders. It exists only while there is something to show.
@MainActor
final class TimerCard {
    static let shared = TimerCard()
    private var panel: NSPanel?

    func refresh(wanted: Bool) {
        let items = TimerCenter.shared.items.sorted { $0.due < $1.due }
        guard wanted, !items.isEmpty else {
            panel?.orderOut(nil)
            panel?.contentView = nil      // stops the once-a-second redraw
            panel = nil
            return
        }
        let p = panel ?? NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: TimerCardView(items: items))
        p.contentView = host
        p.setContentSize(host.fittingSize)
        if let area = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: area.maxX - p.frame.width - 16, y: area.maxY - p.frame.height - 16))
        }
        p.orderFrontRegardless()
        panel = p
    }

    static func left(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct TimerCardView: View {
    let items: [TimerCenter.Item]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.isReminder ? "bell" : "timer")
                        Text(item.label).lineLimit(1)
                        Spacer()
                        Text(TimerCard.left(item.due.timeIntervalSince(context.date))).monospacedDigit()
                    }
                }
            }
            .font(.system(size: 13))
            .padding(12)
            .frame(width: 240)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

// MARK: - Sound gesture

/// Thumb, index and little finger up: hold still to play or pause, move up or down for the volume.
/// No other gesture uses this hand shape.
struct MediaGesture {
    enum Action: Equatable { case playPause, louder, quieter }

    static let pose = "ILoveYou"
    var hold = 0.8
    var step = 0.08      // share of the picture's height for one volume step
    private var since: TimeInterval?
    private var seen: TimeInterval = 0
    private var anchor = 0.0
    private var used = false
    private var adjusting = false

    mutating func read(pose: String, y: Double, at time: TimeInterval) -> Action? {
        guard pose == MediaGesture.pose else {
            if time - seen > 0.25 { since = nil }     // one unclear look does not end it
            return nil
        }
        seen = time
        guard let start = since else { since = time; anchor = y; used = false; adjusting = false; return nil }
        if !used, abs(y - anchor) >= step {
            adjusting = true
            let up = y < anchor
            anchor = y
            return up ? .louder : .quieter
        }
        if !used && !adjusting && time - start >= hold {
            used = true
            return .playPause
        }
        return nil
    }
}

// MARK: - What the assistant does with these

extension Assistant {
    func undoLast() {
        guard let record = undoRecord, Date().timeIntervalSince(record.at) < 120 else {
            finish(message: "There's nothing I can safely undo.", ok: false, speak: true)
            return
        }
        undoRecord = nil
        lastCommand = nil       // "again" must not repeat the wrong one
        Task { [weak self] in
            guard let self else { return }
            if self.settings.confirmLevel.asks(about: .changes), !(await self.confirm("Undo the last action?", detail: nil)) { return }
            guard self.phase != .paused else { return }
            do { self.finish(message: try record.revert(), ok: true, speak: true) }
            catch { self.finish(message: LarkhandError.wrap(error).errorDescription ?? "I couldn't undo that.", ok: false, speak: true) }
        }
    }

    func saveNote(_ text: String) {
        guard let folder = extras.noteFolder else {
            finish(message: "Choose a folder for voice notes first, in Settings › Extras.", ok: false, speak: true)
            return
        }
        guard !text.isEmpty else {
            finish(message: "Say “voice note”, then your words, in one breath.", ok: false, speak: true)
            return
        }
        do {
            let file = try VoiceNote.save(settings.dictationPunctuation ? Keyboard.applyDictationPunctuation(text) : text, in: folder)
            finish(message: "Saved \(file.lastPathComponent).", ok: true, speak: true)
        } catch {
            finish(message: "I couldn't save the note in that folder.", ok: false, speak: true)
        }
    }

    /// Snapping and the saved layout both move windows, so both follow the usual confirmation level.
    func arrange(_ intent: ExtraIntent) {
        Task { [weak self] in
            guard let self else { return }
            guard Permissions.accessibilityWorks() else {
                self.finish(message: "I need Accessibility permission to move windows.", ok: false, speak: false)
                return
            }
            if case .saveLayout = intent {
                let now = WindowLayout.current()
                guard !now.isEmpty else { self.finish(message: "There are no windows to remember.", ok: false, speak: true); return }
                self.extras.layout = now
                self.finish(message: "Saved where \(now.count) window\(now.count == 1 ? " is" : "s are").", ok: true, speak: true)
                return
            }
            if self.settings.confirmLevel.asks(about: .changes), !(await self.confirm("Move windows?", detail: nil)) { return }
            guard self.phase != .paused else { return }
            if case .snap(let side) = intent {
                let front = NSWorkspace.shared.frontmostApplication
                guard let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? self.targetApp : front else { return }
                let placement: WindowControl.Placement = ["left": .leftHalf, "right": .rightHalf, "top": .topHalf][side] ?? .bottomHalf
                let before = UndoRecord.Before.capture(app: app)
                do {
                    let message = try WindowControl.place(placement, app: app)
                    if self.extras.undoWord { self.undoRecord = before.record(for: .window) }
                    self.finish(message: message, ok: true, speak: true)
                } catch {
                    self.finish(message: LarkhandError.wrap(error).errorDescription ?? "That didn't work.", ok: false, speak: true)
                }
                return
            }
            guard !self.extras.layout.isEmpty else { self.finish(message: "No layout is saved yet. Say “save my layout”.", ok: false, speak: true); return }
            let before = WindowLayout.restore(self.extras.layout)
            if self.extras.undoWord && !before.isEmpty { self.undoRecord = UndoRecord(change: .frames(before)) }
            self.finish(message: before.isEmpty ? "None of those windows are open." : "Put your windows back in place.", ok: !before.isEmpty, speak: true)
        }
    }
}
