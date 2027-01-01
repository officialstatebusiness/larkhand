import Foundation
import Speech

/// Teaches the on-device speech recognizer the words Larkhand cares about: your installed apps'
/// names (even made-up ones like "PhotoZoo"), "Larkhand", your shortcuts and Larkhand's command phrases.
/// Uses the public custom language model API (Speech framework, macOS 14+). Built and stored on this Mac.
@MainActor
final class Vocabulary {
    static let shared = Vocabulary()

    /// Ready-to-use model, or nil while it's being built (or if building failed).
    private(set) var configuration: SFSpeechLanguageModel.Configuration?
    private(set) var lastError: String?
    private var building = false
    private var builtFor = ""

    private var folder: URL {
        let f = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Larkhand/Vocabulary", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    /// Builds (or rebuilds when the inputs changed) the custom model. Takes a few seconds; runs in the background.
    func prepare(appNames: [String], phrases: [String], shortcuts: [String], locale: Locale) async {
        let fingerprint = (appNames + phrases + shortcuts + [locale.identifier]).joined(separator: "|")
        guard !building, fingerprint != builtFor else { return }
        building = true
        defer { building = false }

        let data = SFCustomLanguageModelData(locale: locale, identifier: "io.github.officialstatebusiness.larkhand", version: "\(abs(fingerprint.hashValue) % 1_000_000)")
        // Weighted example sentences: the recognizer learns both the words and how they're used.
        let verbs = [("open", 40), ("switch to", 15), ("quit", 10), ("close", 5), ("go to", 5), ("launch", 5)]
        for name in appNames {
            for (verb, count) in verbs { data.insert(phraseCount: .init(phrase: "\(verb) \(name)", count: count)) }
            data.insert(phraseCount: .init(phrase: "hey Larkhand open \(name)", count: 20))
            data.insert(phraseCount: .init(phrase: "\(name) app", count: 10))
            data.insert(phraseCount: .init(phrase: name, count: 10))
        }
        for p in phrases { data.insert(phraseCount: .init(phrase: p, count: 8)) }
        for s in shortcuts { data.insert(phraseCount: .init(phrase: s, count: 30)) }
        data.insert(phraseCount: .init(phrase: "hey Larkhand", count: 100))
        data.insert(phraseCount: .init(phrase: "Larkhand", count: 50))

        let asset = folder.appendingPathComponent("training.bin")
        let config = SFSpeechLanguageModel.Configuration(languageModel: folder.appendingPathComponent("model.bin"),
                                                         vocabulary: folder.appendingPathComponent("vocabulary.bin"))
        do {
            try await data.export(to: asset)
            try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: asset, configuration: config)
            configuration = config
            builtFor = fingerprint
            lastError = nil
        } catch {
            configuration = nil
            lastError = error.localizedDescription
        }
    }
}
