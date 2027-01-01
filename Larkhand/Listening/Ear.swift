import AVFoundation
import CoreAudio
import os
import Speech

/// Numbers only (levels and chunk sizes), never words: for checking what listening costs.
private let listenLog = Logger(subsystem: "io.github.officialstatebusiness.larkhand", category: "listening")

/// Hands microphone audio to whichever recognition request is current. Touched from the audio thread.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var gate = VoiceGate()
    private var earlier = PreRoll<AVAudioPCMBuffer>()
    private var gating = false
    private var metering = false
    var onLevel: ((Float) -> Void)?
    /// While only waiting for the wake word: a voice may have started (true), or it has gone quiet (false).
    var onVoice: ((Bool) -> Void)?
    private var lastLevel = Date.distantPast

    /// Attaches a request, giving it first the sound that opened the gate.
    func use(_ r: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); defer { lock.unlock() }
        request = r
        if let r { earlier.take().forEach { r.append($0) } }
    }

    /// `gating`: only waiting for the wake word. `metering`: someone is watching the level.
    func set(gating: Bool, metering: Bool) {
        lock.lock(); defer { lock.unlock() }
        if gating != self.gating {
            gate.shut()
            _ = earlier.take()
        }
        self.gating = gating
        self.metering = metering
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        let n = Int(buffer.frameLength)
        guard n > 0, let data = buffer.floatChannelData?[0] else { return }
        var sum: Float = 0
        for i in stride(from: 0, to: n, by: 4) { sum += data[i] * data[i] }
        let loudness = 20 * log10(max(sqrt(sum / Float(n / 4 + 1)), 0.000_01))
        let seconds = Double(n) / buffer.format.sampleRate

        lock.lock()
        var voice: Bool?
        if gating {
            let was = gate.isOpen
            let now = gate.hear(loudness, seconds: seconds)
            if was != now {
                voice = now
                listenLog.notice("gate \(now ? "open" : "shut", privacy: .public): sound \(Int(loudness)) dB, room \(Int(self.gate.room)) dB, chunk \(n) frames")
            }
        }
        if let request {
            request.append(buffer)
        } else if gating, let copy = buffer.copy() as? AVAudioPCMBuffer {
            earlier.add(copy, seconds: seconds)
        }
        let meter = metering
        lock.unlock()

        if let voice { onVoice?(voice) }
        // The on-screen meter, only while it is showing: redrawing it all the time cost a quarter of a processor core.
        guard meter else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLevel) > 0.05 else { return }
        lastLevel = now
        onLevel?(min(1, max(0, (loudness + 55) / 45)))
    }
}

/// Listens through the microphone with Apple's Speech framework.
///
/// Two ways in:
/// • `startCommand(hold:)` — push-to-talk: capture one command, ended by releasing the key or by a pause.
/// • `wakeListening = true` — keeps listening quietly for "Larkhand" (or "Hey Larkhand"), then captures what follows.
@MainActor
final class Ear {
    enum State: Equatable { case off, wake, command, finishing }

    // Callbacks to the app.
    var onState: ((State) -> Void)?
    var onWords: ((String) -> Void)?
    /// The heard command: the recognizer's best guess first, then its other guesses.
    var onCommand: (([String]) -> Void)?
    var onWake: (() -> Void)?
    var onLevel: ((Float) -> Void)?
    var onTrouble: ((LarkhandError) -> Void)?
    /// The microphone was opened or closed.
    var onMic: ((Bool) -> Void)?
    /// The optional word that pauses everything, and what to do when it is heard.
    var stopWord: String?
    var onStopWord: (() -> Void)?
    /// Set while paused by the extras: the microphone must stay closed.
    var blocked = false

    // Tunables, kept in step with Settings by the app.
    var wake = WakeWord()
    var endPause: Double = 1.1
    var onDeviceOnly = true
    var hints: [String] = []
    /// While Larkhand is speaking, the wake word is ignored so it can't wake itself.
    var deaf = false

    private(set) var state: State = .off {
        didSet {
            guard oldValue != state else { return }
            feed.set(gating: state == .wake, metering: state == .command)
            if oldValue == .command { onLevel?(0) }
            onState?(state)
        }
    }
    private(set) var wakeListening = false
    /// True while Larkhand is paused: the microphone is closed and nothing may open it.
    var muted = false {
        didSet { if muted { stopEverything() } }
    }
    /// Nobody is at a locked Mac to be helped, and it should not be listening.
    var screenLocked = false {
        didSet {
            guard screenLocked != oldValue else { return }
            if screenLocked { stopEverything() } else { resumeWakeIfWanted() }
        }
    }
    var mayOpenMicrophone: Bool { !muted && !screenLocked }

    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    /// The request audio is going to; nil while the room is quiet.
    private var current: SFSpeechAudioBufferRecognitionRequest?
    private var generation = 0
    private var ticker: Timer?
    private var engineRunning = false { didSet { if oldValue != engineRunning { onMic?(engineRunning) } } }

    // Command capture state.
    private var holding = false
    private var released = false
    private var dropWords = 0
    private var commandText = ""
    private var otherGuesses: [String] = []
    private var lastChange = Date()
    private var startedAt = Date()
    private var finishDeadline = Date()
    private var releasedAt = Date()

    init() {
        feed.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.onLevel?(level) }
        }
        feed.onVoice = { [weak self] speaking in
            DispatchQueue.main.async { self?.voice(speaking) }
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.audioDeviceChanged() }
        }
    }

    // MARK: Public controls

    func setWakeListening(_ on: Bool) {
        wakeListening = on
        if on {
            if state == .off { beginWake() }
        } else if state == .wake {
            stopEverything()
        }
    }

    /// Starts capturing one command. `hold` = the talk key is being held down.
    func startCommand(hold: Bool) {
        guard !blocked, prepareRecognizer() else { return }
        holding = hold
        released = false
        dropWords = 0
        commandText = ""
        otherGuesses = []
        lastChange = Date()
        startedAt = Date()
        guard startEngine() else { return }
        newTask()
        state = .command
    }

    /// The talk key was let go: finish shortly after (catching the last word).
    func releaseHold() {
        guard state == .command, holding else { return }
        released = true
        releasedAt = Date()
    }

    /// Ends the current capture now (the kill switch, or "stop").
    func stopEverything() {
        ticker?.invalidate(); ticker = nil
        generation += 1
        task?.cancel(); task = nil
        current = nil
        feed.use(nil)
        stopEngine()
        state = .off
    }

    /// Resume background wake listening after a command was handled.
    func resumeWakeIfWanted() {
        if wakeListening && state == .off { beginWake() }
        else if !wakeListening && state == .off { stopEngine() }
    }

    // MARK: Testing with recorded audio

    /// Plays an audio file through exactly the same path as the microphone (wake word listening included),
    /// in real time, followed by a few seconds of silence. Used by the `--listen` test mode.
    func simulate(file: URL, wakeMode: Bool) async throws {
        guard prepareRecognizer() else { return }
        wakeListening = wakeMode
        startedAt = Date()
        lastChange = Date()
        if wakeMode { current = nil; state = .wake } else { startCommandWithoutEngine() }
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        let f = try AVAudioFile(forReading: file)
        let format = f.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate * 0.1)
        while f.framePosition < f.length {
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
            try f.read(into: buf, frameCount: min(chunk, AVAudioFrameCount(f.length - f.framePosition)))
            if buf.frameLength == 0 { break }
            feed.push(buf)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        // Silence afterwards, like a person who stopped talking.
        for _ in 0..<40 {
            guard let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
            quiet.frameLength = chunk
            feed.push(quiet)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func startCommandWithoutEngine() {
        holding = false
        released = false
        dropWords = 0
        commandText = ""
        otherGuesses = []
        newTask()
        state = .command
    }

    // MARK: Setup

    private func prepareRecognizer() -> Bool {
        if recognizer == nil {
            recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        }
        guard let r = recognizer else {
            onTrouble?(.cannotDo("Speech recognition isn't available for your language."))
            return false
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            onTrouble?(.needsPermission(.speech, "I need Speech Recognition permission. Open Larkhand's menu › Permissions."))
            return false
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            onTrouble?(.needsPermission(.microphone, "I need Microphone permission. Open Larkhand's menu › Permissions."))
            return false
        }
        guard r.isAvailable else {
            onTrouble?(.cannotDo("Speech recognition is busy or unavailable right now. Try again in a moment."))
            return false
        }
        if onDeviceOnly && !r.supportsOnDeviceRecognition {
            onTrouble?(.cannotDo("On-device recognition isn't installed for your language. Turn off “Keep speech on this Mac” in Settings, or add the language in System Settings › Keyboard › Dictation."))
            return false
        }
        return true
    }

    private func startEngine() -> Bool {
        if !mayOpenMicrophone { return false }
        if engineRunning { return true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onTrouble?(.cannotDo("No microphone is connected."))
            return false
        }
        input.removeTap(onBus: 0)
        let feed = self.feed
        // Bigger, rarer chunks: speech doesn't need quick ones, and the system audio service wakes far less.
        if let unit = input.audioUnit {
            var frames: UInt32 = 4096
            var size = UInt32(MemoryLayout<UInt32>.size)
            let set = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, size)
            AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, &size)
            listenLog.notice("microphone chunk: \(frames) frames at \(Int(format.sampleRate)) Hz, result \(set)")
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in feed.push(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            onTrouble?(.cannotDo("The microphone couldn't start: \(error.localizedDescription)"))
            return false
        }
        engineRunning = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        return true
    }

    private func stopEngine() {
        guard engineRunning else { return }
        ticker?.invalidate(); ticker = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engineRunning = false
        onLevel?(0)
    }

    private func audioDeviceChanged() {
        // The microphone changed (headphones plugged in, etc.): restart on the new device.
        let was = state
        let wasEngine = engineRunning
        engineRunning = false
        engine.inputNode.removeTap(onBus: 0)
        guard wasEngine else { return }
        if startEngine() {
            if was == .wake { current = nil; task?.cancel(); task = nil; feed.use(nil) }
            if was == .command { newTask() }
        } else {
            stopEverything()
        }
    }

    private func beginWake() {
        guard !blocked, prepareRecognizer(), startEngine() else { return }
        startedAt = Date()
        // No recognition yet: it starts when there is something to hear.
        current = nil
        state = .wake
    }

    /// The gate opened or shut while waiting for the wake word.
    private func voice(_ speaking: Bool) {
        guard state == .wake else { return }
        if speaking {
            guard current == nil else { return }
            startedAt = Date()
            newTask()
        } else {
            // Let it finish with what it has; its last answer is still read.
            current?.endAudio()
            current = nil
            feed.use(nil)
        }
    }

    /// Starts a fresh recognition request (a request can only run about a minute).
    private func newTask() {
        guard let recognizer else { return }
        generation += 1
        let mine = generation
        task?.cancel()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDeviceOnly && recognizer.supportsOnDeviceRecognition
        // Larkhand's own vocabulary (your app names etc.) works with on-device recognition only.
        if recognizer.supportsOnDeviceRecognition, let custom = Vocabulary.shared.configuration {
            request.requiresOnDeviceRecognition = true
            request.customizedLanguageModel = custom
        }
        request.addsPunctuation = false
        request.taskHint = .unspecified
        request.contextualStrings = Array(hints.prefix(100))
        current = request
        feed.use(request)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            // Up to four other guesses: made-up names often appear correctly in one of them.
            let others = (result?.transcriptions ?? []).dropFirst().prefix(4).map(\.formattedString)
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in self?.heard(text, others: Array(others), final: isFinal, failed: failed, generation: mine) }
        }
    }

    // MARK: Results

    private func heard(_ text: String?, others: [String] = [], final: Bool, failed: Bool, generation g: Int) {
        guard g == generation else { return }
        if let word = stopWord, !deaf, state != .off, let t = text, Utterance(t).keys.contains(word) {
            onStopWord?()
            return
        }
        switch state {
        case .wake:
            if let t = text, !deaf {
                let keys = Utterance(t).keys
                if let after = wake.locate(in: keys) {
                    // Wake word heard: everything after it is the command.
                    dropWords = after
                    holding = false
                    released = false
                    startedAt = Date()
                    lastChange = Date()
                    commandText = Utterance(t).original(after..<keys.count)
                    state = .command
                    onWake?()
                    onWords?(commandText)
                    // Heard only in the last answer, after the room went quiet.
                    if current == nil {
                        if commandText.isEmpty { dropWords = 0; newTask() } else { deliver() }
                    }
                    return
                }
            }
            if final || failed {
                // The recognizer stopped (silence, time limit, or a hiccup): start listening again.
                DispatchQueue.main.asyncAfter(deadline: .now() + (failed ? 0.6 : 0.05)) { [weak self] in
                    guard let self, self.state == .wake, g == self.generation, self.current != nil else { return }
                    self.newTask()
                }
            }
        case .command, .finishing:
            if let t = text {
                let u = Utterance(t)
                let cut = dropWords > 0 ? (wake.locate(in: u.keys) ?? dropWords) : 0
                let fresh = cut > 0 ? u.original(min(cut, u.words.count)..<u.words.count) : t
                if fresh != commandText {
                    commandText = fresh
                    lastChange = Date()
                    onWords?(fresh)
                }
                otherGuesses = others.map { alt in
                    let a = Utterance(alt)
                    let c = dropWords > 0 ? (wake.locate(in: a.keys) ?? dropWords) : 0
                    return c > 0 ? a.original(min(c, a.words.count)..<a.words.count) : alt
                }
            }
            if final || (failed && state == .finishing) { deliver() }
            else if failed && state == .command {
                // No speech at all, or the service gave up: hand over whatever we have.
                deliver()
            }
        case .off:
            break
        }
    }

    private func tick() {
        let now = Date()
        switch state {
        case .wake:
            if current != nil && now.timeIntervalSince(startedAt) > 50 {
                startedAt = now
                newTask()
            }
        case .command:
            if holding {
                // Push-to-talk: finish a moment after the key is released (to catch the last word).
                if released ? now.timeIntervalSince(releasedAt) >= 0.4 : now.timeIntervalSince(startedAt) > 60 { beginFinishing() }
                return
            }
            let quietFor = now.timeIntervalSince(lastChange)
            let limit = commandText.isEmpty ? 5.0 : endPause
            if quietFor >= limit || now.timeIntervalSince(startedAt) > 30 { beginFinishing() }
        case .finishing:
            if now >= finishDeadline { deliver() }
        case .off:
            break
        }
    }

    private func beginFinishing() {
        guard state == .command else { return }
        state = .finishing
        finishDeadline = Date().addingTimeInterval(0.8)
        task?.finish()
        current = nil
        feed.use(nil)
    }

    private func deliver() {
        guard state == .command || state == .finishing else { return }
        let text = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        var guesses = [text]
        for g in otherGuesses.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !g.isEmpty && !guesses.contains(g) {
            guesses.append(g)
        }
        generation += 1
        task?.cancel(); task = nil
        current = nil
        feed.use(nil)
        state = .off
        if !wakeListening { stopEngine() }
        onCommand?(text.isEmpty ? [""] : guesses)
    }
}
