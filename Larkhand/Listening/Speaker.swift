import AVFoundation
import AppKit

/// Larkhand's voice (the system speech synthesizer) and its little sounds.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var finished: [() -> Void] = []
    var onSpeakingChanged: ((Bool) -> Void)?

    override init() {
        super.init()
        synth.delegate = self
    }

    var isSpeaking: Bool { synth.isSpeaking }

    func say(_ text: String, then done: (() -> Void)? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { done?(); return }
        if let done { finished.append(done) }
        let u = AVSpeechUtterance(string: clean)
        u.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier.replacingOccurrences(of: "_", with: "-"))
            ?? AVSpeechSynthesisVoice(language: "en-US")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        onSpeakingChanged?(true)
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.wrapUp() }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.wrapUp() }
    }

    private func wrapUp() {
        guard !synth.isSpeaking else { return }
        onSpeakingChanged?(false)
        let callbacks = finished
        finished.removeAll()
        callbacks.forEach { $0() }
    }

    enum Cue { case start, done, problem }

    static func play(_ cue: Cue) {
        guard Settings.shared.playSounds, !Extras.shared.isQuiet() else { return }
        let name: String
        switch cue {
        case .start: name = "Tink"
        case .done: name = "Pop"
        case .problem: name = "Basso"
        }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
