import AppKit
import Combine

/// The centre of Larkhand: listens, understands, confirms, acts, reports, remembers.
@MainActor
final class Assistant: ObservableObject, LarkhandControls, Confirmer {
    enum Phase: Equatable {
        case idle, listening, thinking, acting, confirming, paused
        var label: String {
            switch self {
            case .idle: return "Ready"
            case .listening: return "Listening…"
            case .thinking: return "Thinking…"
            case .acting: return "Working…"
            case .confirming: return "Waiting for your OK"
            case .paused: return "Paused"
            }
        }
    }

    struct Confirmation: Equatable {
        let question: String
        let detail: String?
    }

    // What the UI shows.
    /// "Paused" on screen always means the microphone is closed.
    @Published private(set) var phase: Phase = .idle {
        didSet { ear.muted = phase == .paused }
    }
    @Published private(set) var words = ""
    @Published private(set) var reply = ""
    @Published private(set) var replyOK = true
    @Published private(set) var level: Float = 0
    @Published private(set) var confirmation: Confirmation?
    @Published private(set) var talkShortcutOK = true
    @Published private(set) var progressNote = ""

    let settings: Settings
    let permissions: Permissions
    let history: History
    let registry: CommandRegistry
    let apps: AppCatalog
    private let interpreter: Interpreter
    private let runner: Runner
    private let ear = Ear()
    private var lockWatch: LockWatch?
    private let speaker = Speaker()
    private let hotkeys = Hotkeys()
    private var work: Task<Void, Never>?
    private var confirmWaiter: CheckedContinuation<Bool, Never>?
    private var confirmTimeout: DispatchWorkItem?
    private(set) var targetApp: NSRunningApplication?
    private var bag: Set<AnyCancellable> = []
    /// The last thing that worked, for "do that again".
    var lastCommand: String?
    /// Listening on for a follow-up, so the name needn't be said again.
    private var followingUp = false
    private(set) var lastReply: String?
    // Extras (all off unless switched on).
    let extras: Extras
    /// True while the microphone is open, for the optional menu bar mark.
    @Published private(set) var micOpen = false
    @Published private(set) var dictating = false
    private var dictationApp: NSRunningApplication?
    private var dictationQuietSince = Date()
    /// What "that's not what I said" would take back.
    var undoRecord: UndoRecord?
    /// Set while presentation mode is on.
    var presentingSince: Date?
    var presenting: Bool { presentingSince != nil }

    /// Window actions are wired up by the app delegate.
    var openCommandsWindow: () -> Void = {}
    var openHistoryWindow: () -> Void = {}
    var openSettingsWindow: (SettingsView.Tab) -> Void = { _ in }

    init(settings: Settings = .shared, extras: Extras = .shared) {
        self.settings = settings
        self.extras = extras
        permissions = Permissions()
        history = History()
        registry = BuiltIns.registry()
        apps = AppCatalog()
        interpreter = Interpreter(registry: registry)
        runner = Runner(interpreter: interpreter)
    }

    // MARK: Start-up

    func start() {
        applySettings()
        wireEar()
        watchForLock()
        wireHotkeys()
        speaker.onSpeakingChanged = { [weak self] speaking in
            guard let self else { return }
            if speaking { self.ear.deaf = true }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.ear.deaf = false } }
        }
        permissions.onListeningReady = { [weak self] in self?.applySettings() }
        TimerCenter.shared.onFire = { [weak self] line in self?.announce(line) }
        interpreter.shortcuts = MyCommands.shared
        MyCommands.shared.understands = { [weak self] text in
            guard let self, case .steps = self.interpreter.understandBuiltIn(text) else { return false }
            return true
        }
        AppleIntelligence.shared.warmUp()
        let hands = HandControl.shared
        hands.runCommand = { [weak self] words in
            guard let self else { return }
            // A gesture ends a follow-up window rather than waiting behind it.
            if self.followingUp { self.followingUp = false; self.ear.stopEverything(); self.phase = .idle }
            guard self.phase == .idle else { return }
            self.targetApp = NSWorkspace.shared.frontmostApplication
            self.heard(words)
        }
        hands.startTalking = { [weak self] in self?.talkPressed(hold: false) }
        hands.talking = { [weak self] in self.map { $0.phase == .listening || $0.speaker.isSpeaking } ?? false }
        hands.answerIfAsked = { [weak self] yes in
            guard let self, self.confirmation != nil else { return false }
            self.answer(yes)
            return true
        }
        // Any settings change takes effect immediately.
        settings.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &bag)
        extras.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.extrasChanged() }
            .store(in: &bag)
        Extras.clearLogs = { [weak self] in self?.clearLogs() }
        Curtain.shared.onChange = { [weak self] up in
            guard let self else { return }
            self.hotkeys.holdEscape(up)
            HandControl.shared.curtainChanged(up)
            if up && self.dictating { self.stopDictation("Dictation off.") }
        }
        Nudge.shared.apply(on: extras.nudge, minutes: extras.nudgeMinutes)
        TimerCenter.shared.onChange = { [weak self] in
            guard let self else { return }
            TimerCard.shared.refresh(wanted: self.extras.timerCard)
        }
    }

    private func applySettings() {
        interpreter.wake = WakeWord(name: "larkhand", threshold: settings.wakeThreshold, requireHey: settings.requireHey)
        ear.wake = interpreter.wake
        ear.endPause = settings.endOfSpeechPause
        ear.onDeviceOnly = settings.onDeviceOnly
        ear.hints = ["Larkhand", "Hey Larkhand"] + apps.spokenNames.prefix(70) + registry.vocabulary.prefix(28)
        ear.stopWord = extras.activePauseWord
        if let word = ear.stopWord { ear.hints.insert(word, at: 0) }
        rebuildVocabulary()
        talkShortcutOK = hotkeys.register(.talk, keyCode: settings.talkShortcut.keyCode, modifiers: settings.talkShortcut.carbonModifiers)
        if phase != .paused {
            ear.setWakeListening(settings.wakeWordEnabled && permissions.canListen)
        }
    }

    /// Teaches the recognizer your app names, shortcuts and Larkhand's phrases (in the background).
    func rebuildVocabulary() {
        let names = apps.spokenNames
        let phrases = registry.commands.flatMap(\.examples)
        let shortcuts = MyCommands.shared.shortcuts.map(\.trigger)
        let locale = Locale.current
        Task { await Vocabulary.shared.prepare(appNames: names, phrases: phrases, shortcuts: shortcuts, locale: locale) }
    }

    private func wireHotkeys() {
        _ = hotkeys.registerKillSwitch()
        hotkeys.onPress = { [weak self] role in
            guard let self else { return }
            switch role {
            case .talk: self.talkPressed()
            case .killSwitch: self.phase == .paused ? self.resume() : self.killSwitch()
            case .escape: if Curtain.shared.isUp { Curtain.shared.hide() } else { self.stopCurrent() }
            }
        }
        hotkeys.onRelease = { [weak self] role in
            if role == .talk { self?.ear.releaseHold() }
        }
    }

    /// The microphone closes while the screen is locked and comes back after.
    private func watchForLock() {
        lockWatch = LockWatch(DistributedNotificationCenter.default(), onUnlock: { [weak self] in
            Task { @MainActor in self?.screen(locked: false) }
        }, onLock: { [weak self] in
            Task { @MainActor in self?.screen(locked: true) }
        })
        // In case the unlock notice is missed: the screens waking or the session returning is checked too.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.checkStillLocked() }
            }
        }
    }

    private func screen(locked: Bool) {
        // Closed first, so nothing tidied up below can open it again.
        ear.screenLocked = locked
        if locked {
            if dictating { stopDictation("") }
            followingUp = false
        }
    }

    private func checkStillLocked() {
        if ear.screenLocked && !LockWatch.screenIsLockedNow { screen(locked: false) }
    }

    private func wireEar() {
        ear.onState = { [weak self] state in
            guard let self else { return }
            switch state {
            case .command, .finishing:
                if self.phase != .confirming { self.phase = .listening }
            case .wake, .off:
                if self.phase == .listening { self.phase = .idle }
            }
        }
        ear.onWake = { [weak self] in
            guard let self else { return }
            self.targetApp = NSWorkspace.shared.frontmostApplication
            self.words = ""
            Speaker.play(.start)
        }
        ear.onWords = { [weak self] text in self?.words = text }
        ear.onMic = { [weak self] open in self?.micOpen = open }
        ear.onStopWord = { [weak self] in self?.killSwitch() }
        ear.onLevel = { [weak self] level in self?.level = level }
        ear.onCommand = { [weak self] guesses in
            guard let self else { return }
            if self.dictating { self.dictationHeard(guesses.first ?? ""); return }
            if let first = guesses.first, self.phase != .confirming,
               ExtraIntent.read(first, extras: self.extras) != nil {
                self.followingUp = false
                self.heard(first)
                return
            }
            let text = GuessPicker.pick(guesses, interpreter: self.interpreter, apps: self.apps)
            if self.followingUp {
                self.followingUp = false
                // Silence or room talk after a command is ignored: only clear commands count.
                var clear = Assistant.isRepeat(text)
                if case .steps = self.interpreter.understand(text) { clear = true }
                if !clear {
                    self.phase = .idle
                    self.ear.resumeWakeIfWanted()
                    return
                }
            }
            self.heard(text)
        }
        ear.onTrouble = { [weak self] problem in
            guard let self else { return }
            if self.dictating { self.stopDictation("") }
            if self.settings.keepHistory {
                self.history.add(HistoryEntry(date: Date(), heard: "(listening problem)", actions: [],
                                              result: problem.errorDescription ?? "Listening failed.", ok: false))
            }
            self.finish(message: problem.errorDescription ?? "Listening failed.", ok: false, speak: false)
        }
    }

    // MARK: Talking

    /// Push-to-talk pressed (or the menu's Talk button).
    func talkPressed(hold: Bool = true) {
        checkStillLocked()
        if phase == .paused { resume() }
        // Pressing to talk during a follow-up starts a fresh, ordinary command.
        if followingUp { followingUp = false; ear.stopEverything(); phase = .idle }
        if phase == .confirming { ear.startCommand(hold: hold); return }
        if phase == .thinking || phase == .acting || phase == .listening { return }
        guard permissions.canListen else {
            permissions.requestListening { [weak self] ok in
                if ok { self?.talkPressed(hold: false) }
                else { self?.finish(message: "I need Microphone and Speech Recognition permission. Open the menu › Permissions.", ok: false, speak: false) }
            }
            return
        }
        speaker.stop()
        targetApp = NSWorkspace.shared.frontmostApplication
        words = ""
        reply = ""
        Speaker.play(.start)
        ear.startCommand(hold: hold)
    }

    /// Text typed into the menu's box goes through exactly the same path as speech.
    func submitTyped(_ text: String) {
        targetApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 } ?? targetApp
        heard(text)
    }

    private func heard(_ text: String) {
        if phase == .confirming {
            answerConfirmation(fromSpeech: text)
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if settings.keepHistory {
                history.add(HistoryEntry(date: Date(), heard: "(heard nothing)", actions: [],
                                         result: "The microphone was on but no words were recognised. Check the input device in System Settings › Sound, or speak a little closer.", ok: false))
            }
            reply = "I didn't hear anything."
            replyOK = false
            phase = .idle
            ear.resumeWakeIfWanted()
            return
        }
        if let intent = ExtraIntent.read(trimmed, extras: extras, dictating: dictating) {
            perform(intent, heard: trimmed)
            return
        }
        var command = trimmed
        if Assistant.isRepeat(trimmed) {
            guard let last = lastCommand else {
                finish(message: "There's nothing to do again yet.", ok: false, speak: false)
                return
            }
            command = last
        }
        words = trimmed
        phase = .thinking
        let ctx = ActionContext(settings: settings, confirmer: self, apps: apps, targetApp: targetApp)
        ctx.controls = self
        ctx.progress = { [weak self] note in self?.progressNote = note }
        runner.local = extras.localPick ? LocalPicker(canAnswer: extras.localAsk) : nil
        hotkeys.armEscape(true)
        work = Task { [weak self] in
            guard let self else { return }
            self.phase = .acting
            let before = self.extras.undoWord ? UndoRecord.Before.capture(app: ctx.frontApp) : nil
            let report = await self.runner.run(command, ctx: ctx)
            if let before {
                self.undoRecord = report.ok && report.error == nil ? UndoKind.of(report.actions).flatMap(before.record) : nil
            }
            self.hotkeys.armEscape(false)
            self.progressNote = ""
            if self.settings.keepHistory {
                self.history.add(HistoryEntry(date: Date(), heard: trimmed, actions: report.actions, result: report.message, ok: report.ok))
            }
            if case .needsPermission(let p, _)? = report.error {
                // Accessibility problems go to the Permissions page (with Repair), never to prompt after prompt.
                if p == .accessibility { self.showSettings(tab: .permissions) } else { self.permissions.requestOnce(p) }
            }
            let shown = report.reworded.map { "(Took that as “\($0)”.) " + report.message } ?? report.message
            if report.ok { self.lastCommand = command }
            if self.extras.sumCard, let sum = SumCard.text(actions: report.actions, message: report.message, ok: report.ok) {
                AnswerCard.shared.show(title: trimmed, lines: [sum])
            }
            let rewordedAloud = report.reworded != nil && !self.extras.isQuiet() ? report.message : nil
            self.finish(message: shown, ok: report.ok, speak: true, readAloud: report.readAloud ?? rewordedAloud,
                        followUp: report.ok && !report.answerOnly && self.settings.followUp && self.settings.wakeWordEnabled)
        }
    }

    func finish(message: String, ok: Bool, speak: Bool, readAloud: String? = nil, followUp: Bool = false) {
        reply = message
        replyOK = ok
        if !message.isEmpty { lastReply = readAloud ?? message }
        if phase != .paused { phase = .idle }
        Speaker.play(ok ? .done : .problem)
        let spoken = readAloud ?? message
        if speak && ((settings.speakReplies && !extras.isQuiet()) || readAloud != nil) && !spoken.isEmpty {
            speaker.say(spoken) { [weak self] in self?.listenOn(followUp) }
        } else {
            listenOn(followUp)
        }
    }

    private func listenOn(_ followUp: Bool) {
        guard followUp, phase == .idle, permissions.canListen else {
            ear.resumeWakeIfWanted()
            return
        }
        // After the reply's echo has died away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.phase == .idle else { return }
            self.followingUp = true
            self.targetApp = NSWorkspace.shared.frontmostApplication
            self.ear.startCommand(hold: false)
        }
    }

    static func isRepeat(_ text: String) -> Bool {
        let said = Utterance(text).keys.filter { !["larkhand", "lark", "hand", "hey", "please"].contains($0) }.joined(separator: " ")
        return ["again", "do that again", "do it again", "once more", "one more time", "same again"].contains(said)
    }

    /// A timer or reminder went off: show and say it, without interrupting work in progress.
    private func announce(_ line: String) {
        if phase == .idle || phase == .paused {
            reply = line
            replyOK = true
            lastReply = line
            // Re-publishing the phase makes the indicator show the line.
            phase = phase
        }
        // Spoken words would be picked up and typed.
        if !dictating { speaker.say(line) }
    }

    /// A short line on screen with no sound and no voice.
    func quietFinish(_ message: String) {
        reply = message
        replyOK = true
        if phase != .paused { phase = .idle }
        ear.resumeWakeIfWanted()
    }

    // MARK: Kill switch

    /// Stops the action in progress (Esc while working).
    func stopCurrent() {
        if dictating { stopDictation("Dictation off.") }
        work?.cancel()
        speaker.stop()
        answer(false)
    }

    /// Stops everything at once and stops listening until resumed.
    func killSwitch() {
        work?.cancel()
        work = nil
        answer(false)
        HandControl.shared.stop()
        stopPresenting(say: false)
        PointerFlash.shared.hide()
        followingUp = false
        dictating = false
        // With the pause word on, nothing may reopen the microphone until Resume.
        if extras.pauseWordOn { ear.blocked = true }
        speaker.stop()
        ear.stopEverything()
        hotkeys.armEscape(false)
        phase = .paused
        reply = "Paused. Nothing will run until you resume."
        replyOK = true
    }

    func resume() {
        guard phase == .paused else { return }
        ear.blocked = false
        phase = .idle
        reply = ""
        applySettings()
    }

    // MARK: LarkhandControls

    func pauseListening() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.dictating = false
            self.ear.stopEverything()
            self.phase = .paused
        }
    }

    func stopSpeaking() { speaker.stop() }
    func showCommands() { openCommandsWindow() }
    func showHistory() { openHistoryWindow() }
    func showSettings() { openSettingsWindow(.voice) }
    func showSettings(tab: SettingsView.Tab) { openSettingsWindow(tab) }

    // MARK: Confirmer

    func confirm(_ question: String, detail: String?) async -> Bool {
        if Task.isCancelled { return false }
        answer(false) // never two questions at once
        let previous = phase
        confirmation = Confirmation(question: question, detail: detail)
        phase = .confirming
        Speaker.play(.start)
        let result = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            confirmWaiter = c
            // No answer within 20 seconds means no.
            let timeout = DispatchWorkItem { [weak self] in self?.answer(false) }
            confirmTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
            if settings.spokenConfirm && permissions.canListen {
                let prompt = settings.speakReplies && !extras.isQuiet() ? question + " Say yes or no." : nil
                if let prompt {
                    speaker.say(prompt) { [weak self] in
                        guard let self, self.confirmation != nil else { return }
                        self.ear.startCommand(hold: false)
                    }
                } else {
                    ear.startCommand(hold: false)
                }
            }
        }
        confirmation = nil
        if phase == .confirming { phase = previous == .confirming ? .acting : previous }
        return result
    }

    /// The Yes / No buttons on the confirmation panel.
    func answer(_ yes: Bool) {
        confirmTimeout?.cancel()
        confirmTimeout = nil
        guard let c = confirmWaiter else { return }
        confirmWaiter = nil
        if ear.state == .command || ear.state == .finishing { ear.stopEverything() }
        c.resume(returning: yes)
    }

    private func answerConfirmation(fromSpeech text: String) {
        let keys = Set(Utterance(text).keys)
        let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "confirm", "ok", "okay", "affirmative", "correct", "go", "proceed", "do"]
        let no: Set<String> = ["no", "nope", "cancel", "stop", "don't", "dont", "nah", "negative", "wait"]
        if !keys.isDisjoint(with: no) { answer(false) }
        else if !keys.isDisjoint(with: yes) { answer(true) }
        else if confirmWaiter != nil && !text.isEmpty {
            // Didn't catch a yes or no: listen once more; the buttons still work.
            ear.startCommand(hold: false)
        }
    }
}

// MARK: - Extras (only reached when a switch is on)

extension Assistant {
    private func extrasChanged() {
        if dictating && !extras.dictation { stopDictation("Dictation off.") }
        HandControl.shared.refreshExtras()
        TimerCard.shared.refresh(wanted: extras.timerCard)
        if !extras.curtain { Curtain.shared.hide() }
        if presenting && !extras.presentWords { stopPresenting(say: false) }
        Nudge.shared.apply(on: extras.nudge, minutes: extras.nudgeMinutes)
        applySettings()
    }

    private func countWords() {
        phase = .acting
        hotkeys.armEscape(true)
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? targetApp : front
        work = Task { [weak self] in
            var message = "", ok = true
            do { message = WordCount.report(try await Reader.selectedText(in: app)) }
            catch { message = LarkhandError.wrap(error).errorDescription ?? "I couldn't read the selection."; ok = false }
            guard let self, self.phase != .paused else { return }
            self.hotkeys.armEscape(false)
            self.finish(message: message, ok: ok, speak: true)
        }
    }

    private func perform(_ intent: ExtraIntent, heard text: String) {
        let before = words
        words = text
        // Never take back something older than the last thing asked for.
        if intent != .undo { undoRecord = nil }
        switch intent {
        case .pause:
            killSwitch()
        case .startDictation:
            Task { [weak self] in await self?.startDictation() }
        case .stopDictation:
            stopDictation("Dictation off.")
        case .askLocal(let question):
            askLocal(question, heard: text)
        case .undo:
            undoLast()
        case .note(let body):
            saveNote(body)
        case .snap, .saveLayout, .restoreLayout:
            arrange(intent)
        case .listAdd, .listTick, .listRead, .removeTicked:
            listAct(intent)
        case .whereWasI:
            reopenLastPlace()
        case .countWords:
            countWords()
        case .sayAgain:
            if let last = lastReply { finish(message: last, ok: true, speak: true, readAloud: last) }
            else { finish(message: "I haven't said anything yet.", ok: false, speak: true) }
        case .whatHeard:
            finish(message: before.isEmpty ? "Nothing before this." : "I heard: \(before)", ok: !before.isEmpty, speak: true)
        case .startShow:
            startPresenting()
        case .stopShow:
            stopPresenting()
        case .slide(let forward):
            turnSlide(forward: forward)
        case .findPointer:
            PointerFlash.shared.show()
            finish(message: "Here it is.", ok: true, speak: false)
        case .saveSelection:
            saveSelectedText()
        case .whatsOn:
            showSwitchedOn()
        case .howDoI(let wanted):
            showHow(wanted)
        case .curtain(let up):
            if up { Curtain.shared.show() } else { Curtain.shared.hide() }
            finish(message: up ? "Screens covered. " + Curtain.note : "Uncovered.", ok: true, speak: true)
        case .clearLogs:
            Task { [weak self] in
                guard let self else { return }
                // Clearing always asks, whatever the confirmation level.
                if await self.confirm("Clear Larkhand's history and tracking log?", detail: "Both files are moved to the Trash.") {
                    self.clearLogs()
                    self.finish(message: "Logs cleared.", ok: true, speak: true)
                } else if self.phase != .paused {
                    self.finish(message: "Okay, I won't.", ok: true, speak: false)
                }
            }
        }
    }

    func clearLogs() {
        LocalLogs.trash([LocalLogs.handLog, history.file])
        history.clear()
    }

    private func askLocal(_ question: String, heard text: String) {
        phase = .thinking
        progressNote = "Asking the local model…"
        hotkeys.armEscape(true)
        work = Task { [weak self] in
            var answer = "", ok = true
            do { answer = try await LocalModel.ask(question) }
            catch { answer = LarkhandError.wrap(error).errorDescription ?? "That didn't work."; ok = false }
            guard let self, self.phase != .paused else { return }
            self.hotkeys.armEscape(false)
            self.progressNote = ""
            if Task.isCancelled { self.finish(message: "Stopped.", ok: false, speak: false); return }
            if self.settings.keepHistory {
                self.history.add(HistoryEntry(date: Date(), heard: text, actions: ["local.ask"], result: answer, ok: ok))
            }
            // The answer is only text: it is never understood as a command, and no follow-up listening starts.
            self.finish(message: answer, ok: ok, speak: true)
        }
    }

    private func startDictation() async {
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? targetApp : front
        guard permissions.canListen, Permissions.accessibilityWorks(), let app, !app.isTerminated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            finish(message: "Dictation needs the microphone, Accessibility, and another app in front.", ok: false, speak: false)
            return
        }
        if settings.confirmLevel.asks(about: .changes),
           !(await confirm("Type what you say into \(app.localizedName ?? "this app")?", detail: nil)) {
            if phase != .paused { finish(message: "Okay, I won't.", ok: true, speak: false) }
            return
        }
        guard phase != .paused else { return }
        app.activate()
        dictating = true
        dictationApp = app
        dictationQuietSince = Date()
        hotkeys.armEscape(true)
        phase = .idle
        reply = "Dictation on. Say “stop dictation” or press Esc."
        replyOK = true
        Speaker.play(.start)
        dictateNext()
    }

    private func dictateNext() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.dictating, self.phase != .paused, self.ear.state != .command else { return }
            self.words = ""
            self.ear.startCommand(hold: false)
        }
    }

    private func stopDictation(_ message: String) {
        guard dictating else { return }
        dictating = false
        dictationApp = nil
        hotkeys.armEscape(false)
        work?.cancel()
        ear.stopEverything()
        if phase != .paused { finish(message: message, ok: true, speak: false) }
    }

    private func dictationHeard(_ text: String) {
        if ExtraIntent.read(text, extras: extras, dictating: true) == .pause { killSwitch(); return }
        if ExtraIntent.read(text, extras: extras, dictating: true) == .stopDictation { stopDictation("Dictation off."); return }
        if ExtraIntent.read(text, extras: extras, dictating: true) == .undo {
            if let app = dictationApp { _ = try? UndoRecord(change: .typing(app)).revert() }
            dictationQuietSince = Date()
            dictateNext()
            return
        }
        let typed = DictationText.prepare(text, punctuate: settings.dictationPunctuation)
        if typed.isEmpty {
            if Date().timeIntervalSince(dictationQuietSince) > 60 { stopDictation("Dictation off after a minute of quiet.") }
            else { dictateNext() }
            return
        }
        dictationQuietSince = Date()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == dictationApp?.processIdentifier else {
            stopDictation("Dictation off: you switched apps.")
            return
        }
        phase = .acting
        work = Task { [weak self] in
            do {
                try await Keyboard.type(typed)
                guard let self, self.dictating else { return }
                self.phase = .idle
                self.dictateNext()
            } catch {
                self?.stopDictation(LarkhandError.wrap(error).errorDescription ?? "Dictation stopped.")
            }
        }
    }
}
