import AppKit
import SwiftUI
import Carbon.HIToolbox

// Five optional helpers, all off unless switched on: presenting, finding the pointer, saving selected text,
// "what's switched on" and "how do I …".

// MARK: - Words

enum HandyWords {
    static let startShow = ["start presenting", "presentation mode", "start presentation mode", "presentation mode on"]
    static let stopShow = ["stop presenting", "end presentation mode", "stop presentation mode", "presentation mode off"]
    static let nextSlide = ["next slide", "forward one slide", "go forward a slide"]
    static let lastSlide = ["previous slide", "back a slide", "go back a slide", "back one slide", "go back one slide"]
    static let findPointer = ["find my pointer", "find the pointer", "where is my pointer", "where's my pointer",
                              "find my mouse", "where is my mouse", "where's my mouse"]
    static let saveSelection = ["save this selection", "save the selection", "save selected text", "save the selected text", "clip this"]
    static let whatsOn = ["what's switched on", "whats switched on", "what is switched on", "what's turned on", "what extras are on"]
    static let howLeads = [["how", "do", "i"], ["how", "can", "i"], ["what", "do", "i", "say", "to"]]
}

// MARK: - "How do I …"

@MainActor
enum HowDoI {
    private static let registry = BuiltIns.registry()
    private static let small: Set<String> = ["the", "a", "an", "my", "i", "to", "it", "this", "that", "of", "computer", "mac", "please", "some"]

    private static func words(_ text: String) -> Set<String> {
        Set(Wording.simplify(text).split(separator: " ").map { w in
            w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : String(w)
        }).subtracting(small)
    }

    /// Up to three commands whose description or examples share at least half of the words asked about.
    static func find(_ wanted: String) -> [(say: String, does: String)] {
        let asked = words(wanted)
        guard !asked.isEmpty else { return [] }
        let scored = registry.commands.compactMap { c -> (Double, Int, Command)? in
            guard let first = c.examples.first else { return nil }
            let inSummary = words(c.summary)
            let all = inSummary.union(c.examples.flatMap { words($0) })
            let share = Double(asked.intersection(all).count) / Double(asked.count)
            guard share >= 0.5, !first.isEmpty else { return nil }
            return (share, asked.intersection(inSummary).count, c)
        }
        return scored.sorted { ($0.0, $0.1) > ($1.0, $1.1) }.prefix(3).map { (say: $0.2.examples[0], does: $0.2.summary) }
    }
}

// MARK: - "What's switched on"

extension Extras {
    /// One line for each optional switch that is on, with what to say or do.
    var switchedOn: [String] {
        let all: [(Bool, String)] = [
            (pauseWordOn, "“\(pauseWord)” pauses the microphone and camera"),
            (dictation, "Dictation: “start dictation”"),
            (localAsk, "“Ask local …”"),
            (localPick, "The local model picks a command when Larkhand doesn't know one"),
            (undoWord, "“That's not what I said”"),
            (voiceNotes, "“Voice note …”"),
            (sayAgain, "“Say that again”"),
            (whatHeard, "“What did you hear”"),
            (layouts, "“Snap left”, “save my layout”"),
            (lists, "“Add milk to my shopping list”"),
            (whereWasI, "“Where was I”"),
            (wordCount, "“Word count”"),
            (sumCard, "Sums on a card"),
            (curtain, "“Cover my screen”"),
            (nudge, "Stretch reminder"),
            (presentWords, "“Start presenting”, “next slide”"),
            (findPointer, "“Find my pointer”"),
            (saveSelection, "“Clip this”"),
            (howDoI, "“How do I …”"),
            (timerCard, "Timer card"),
            (micBadge, "Microphone in the menu bar"),
            (quietNight, "Quiet at night"),
            (clearLogsVoice, "“Clear logs”"),
            (raiseToStart, "Hands: raise to start"),
            (pinchDrag, "Hands: pinch to drag"),
            (finePointer, "Hands: fine pointing"),
            (edgeScroll, "Hands: edge scroll"),
            (easyPinch, "Hands: easy pinch"),
            (clickMagnet, "Hands: click magnet"),
            (mouthClick, "Face: open mouth to click"),
            (handShapes, "Hands: your own shapes"),
            (headPicksScreen, "Head picks the screen"),
            (eyePointing, "Eye pointing"),
            (eyePointing && lookAwayRests, "Eyes rest when you look away"),
            (learnedFlicks, "Learned flicks"),
            (handZoom, "Hand zoom"),
            (deskSwipe, "Swipe between desktops"),
            (swipePractice, "Practice swipes"),
            (mediaGesture, "Hands: sound gesture"),
            (tiltScroll, "Head tilt to scroll"),
            (perAppGestures, "Gesture words per app"),
        ]
        return all.filter(\.0).map(\.1)
    }
}

// MARK: - Find my pointer

@MainActor
final class PointerFlash {
    static let shared = PointerFlash()
    private var panel: NSPanel?
    private var closing: DispatchWorkItem?

    func show() {
        let p = panel ?? FloatingCard.make()
        p.ignoresMouseEvents = true
        let size = NSSize(width: 220, height: 220), at = NSEvent.mouseLocation
        p.contentView = NSHostingView(rootView: PointerFlashView())
        p.setContentSize(size)
        p.setFrameOrigin(NSPoint(x: at.x - size.width / 2, y: at.y - size.height / 2))
        p.orderFrontRegardless()
        panel = p
        closing?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func hide() {
        closing?.cancel()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private struct PointerFlashView: View {
    @State private var small = false

    var body: some View {
        Circle()
            .strokeBorder(Color.red, lineWidth: 8)
            .shadow(color: .white, radius: 4)
            .scaleEffect(small ? 0.2 : 1)
            .opacity(small ? 1 : 0.6)
            .frame(width: 210, height: 210)
            .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatCount(4, autoreverses: true)) { small = true } }
    }
}

// MARK: - What the assistant does with these

extension Assistant {
    /// Right arrow for the next slide, left arrow for the one before.
    func turnSlide(forward: Bool) {
        Task { [weak self] in
            guard let self else { return }
            if !self.presenting && self.settings.confirmLevel.asks(about: .changes),
               !(await self.confirm("Press the \(forward ? "right" : "left") arrow?", detail: nil)) { return }
            guard self.phase != .paused else { return }
            do {
                try Keyboard.press(KeyCombo.make(forward ? kVK_RightArrow : kVK_LeftArrow, [], forward ? "right arrow" : "left arrow"))
                // Nothing is spoken or beeped in front of an audience.
                self.quietFinish(forward ? "Next slide." : "Previous slide.")
            } catch {
                self.finish(message: LarkhandError.wrap(error).errorDescription ?? "I couldn't turn the slide.", ok: false, speak: false)
            }
        }
    }

    func startPresenting() {
        Task { [weak self] in
            guard let self else { return }
            if self.settings.confirmLevel.asks(about: .changes),
               !(await self.confirm("Start presentation mode?", detail: "Slide words and hand flicks will press the arrow keys.")) { return }
            guard self.phase != .paused else { return }
            self.presentingSince = Date()
            HandControl.shared.presenting = true
            self.quietFinish("Presentation mode on. Say “next slide”, or flick a hand left.")
        }
    }

    /// `say` false when it is being switched off behind the scenes.
    func stopPresenting(say: Bool = true) {
        let since = presentingSince
        presentingSince = nil
        HandControl.shared.presenting = false
        guard say else { return }
        guard let since else { finish(message: "Presentation mode wasn't on.", ok: false, speak: false); return }
        finish(message: Self.presented(Date().timeIntervalSince(since)), ok: true, speak: true)
    }

    static func presented(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 1 ? "Presented for under a minute." : "Presented for \(minutes) minute\(minutes == 1 ? "" : "s")."
    }

    func saveSelectedText() {
        guard let folder = extras.noteFolder else {
            finish(message: "Choose a folder for notes first, in Settings › Extras.", ok: false, speak: true)
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? targetApp : front
        Task { [weak self] in
            do {
                guard !Keyboard.passwordFieldFocused() else { throw LarkhandError.cannotDo("I don't copy from password fields.") }
                let text = try await Reader.selectedText(in: app)
                guard let self, self.phase != .paused else { return }
                let file = try VoiceNote.save(text, in: folder, prefix: "Clipping")
                self.finish(message: "Saved \(file.lastPathComponent).", ok: true, speak: true)
            } catch {
                self?.finish(message: LarkhandError.wrap(error).errorDescription ?? "I couldn't save that.", ok: false, speak: true)
            }
        }
    }

    func showSwitchedOn() {
        let on = extras.switchedOn
        AnswerCard.shared.show(title: "Switched on", lines: on, seconds: 20)
        finish(message: "\(on.count) extra\(on.count == 1 ? " is" : "s are") switched on.", ok: true, speak: true)
    }

    func showHow(_ wanted: String) {
        let found = HowDoI.find(wanted)
        guard let best = found.first else {
            finish(message: "I don't have a command for that.", ok: false, speak: true)
            return
        }
        AnswerCard.shared.show(title: "How to \(wanted)", lines: found.map { "“\($0.say)”: \($0.does)" }, seconds: 20)
        finish(message: "Say “\(best.say)”.", ok: true, speak: true)
    }
}
