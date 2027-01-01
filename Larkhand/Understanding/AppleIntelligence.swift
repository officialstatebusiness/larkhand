import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional help from Apple Intelligence: Apple's on-device language model, through the public
/// FoundationModels framework (macOS 26+). Nothing is sent off the Mac.
///
/// It is used in three narrow ways:
/// 1. **Rephrasing**: when Larkhand's own rules don't understand a request, the model rewrites it into
///    Larkhand's own command sentences. Those sentences then go through the normal interpreter and the
///    normal confirmations, so the model can never do anything the built-in commands can't.
/// 2. **Answering** general questions ("how far is the moon"), clearly labelled as Apple Intelligence.
/// 3. **Working with selected text**: summarise, explain, translate (shown and read aloud, never typed).
@MainActor
final class AppleIntelligence {
    static let shared = AppleIntelligence()

    enum Status: Equatable {
        case ready, off, notSupported, notEnabled, downloading, unavailable

        var label: String {
            switch self {
            case .ready: return "Ready (on this Mac)"
            case .off: return "Turned off in Larkhand's settings"
            case .notSupported: return "Needs macOS 26 and a Mac with Apple silicon"
            case .notEnabled: return "Turn on Apple Intelligence in System Settings › Apple Intelligence & Siri"
            case .downloading: return "Apple Intelligence is still downloading"
            case .unavailable: return "Not available right now"
            }
        }
    }

    var enabled: Bool { Settings.shared.useAppleIntelligence }

    var status: Status {
        guard enabled else { return .off }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .ready
            case .unavailable(.deviceNotEligible): return .notSupported
            case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
            case .unavailable(.modelNotReady): return .downloading
            default: return .unavailable
            }
        }
        #endif
        return .notSupported
    }

    var isReady: Bool { status == .ready }

    // MARK: 1. Rephrasing into Larkhand commands

    /// Returns Larkhand command sentences for a request, or [] if the model thinks none apply.
    func rephrase(_ request: String, examples: [String], appNames: [String] = []) async -> [String] {
        guard isReady else { return [] }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let instructions = """
            You turn a person's spoken request into commands for a Mac voice assistant called Larkhand.
            Larkhand understands ONLY sentences shaped like these examples (one per line):
            \(examples.joined(separator: "\n"))

            Apps installed on this Mac (speech recognition often mishears made-up names, so map close-sounding words \
            to these, e.g. "photo zoo" → PhotoZoo): \(appNames.prefix(120).joined(separator: ", "))

            Rules:
            - Write each needed step as one sentence shaped like an example, changing only the details \
            (app names, numbers, places, the words to type or search for).
            - Keep names and text to type exactly as the person said them.
            - Use the fewest steps that do what was asked. Never add steps that weren't asked for.
            - If the request is a question to answer rather than something to do on the Mac, or nothing fits, return no commands.
            """
            do {
                let session = LanguageModelSession(instructions: instructions)
                let reply = try await session.respond(to: "Request: \(request)", generating: LarkhandPlan.self,
                                                      options: GenerationOptions(temperature: 0))
                return reply.content.commands.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(5).map { $0 }
            } catch {
                return []
            }
        }
        #endif
        return []
    }

    // MARK: 2 & 3. Answers and text help

    func answer(_ question: String) async throws -> String {
        try await ask(instructions: """
            You are Larkhand, a friendly voice assistant on a Mac. Answer directly in at most three short sentences \
            that sound natural when read aloud, giving the actual facts or numbers you know (for example distances, \
            dates in history, science, definitions, how-to steps). No markdown, no lists. \
            Only for things that change from day to day (news, prices, scores, weather, today's date) say that you \
            don't have live information. If you are genuinely unsure, say so.
            """, prompt: question)
    }

    func summarize(_ text: String) async throws -> String {
        try await ask(instructions: "Summarise the text in two or three plain sentences suitable for reading aloud. No markdown.",
                      prompt: String(text.prefix(8000)))
    }

    func explain(_ text: String) async throws -> String {
        try await ask(instructions: "Explain what this text means, simply, in at most four sentences suitable for reading aloud. No markdown.",
                      prompt: String(text.prefix(8000)))
    }

    func translate(_ text: String, into language: String) async throws -> String {
        try await ask(instructions: "Translate the text into \(language). Reply with only the translation.",
                      prompt: String(text.prefix(6000)))
    }

    private func ask(instructions: String, prompt: String) async throws -> String {
        let s = status
        guard s == .ready else { throw LarkhandError.cannotDo("Apple Intelligence: \(s.label).") }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let reply = try await session.respond(to: prompt)
                let text = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw LarkhandError.cannotDo("Apple Intelligence had no answer.") }
                return text
            } catch let e as LarkhandError {
                throw e
            } catch {
                throw LarkhandError.cannotDo("Apple Intelligence couldn't help with that (\(Self.describe(error))).")
            }
        }
        #endif
        throw LarkhandError.cannotDo("Apple Intelligence needs macOS 26 or later.")
    }

    private static func describe(_ error: Error) -> String {
        let text = String(describing: error)
        if text.contains("guardrail") || text.contains("refusal") { return "it declined that request" }
        if text.contains("ContextWindow") { return "the text is too long" }
        if text.contains("Language") || text.contains("Locale") { return "that language isn't supported" }
        if text.contains("rateLimited") { return "it's busy, try again in a moment" }
        return "error"
    }

    /// Starts the model loading in the background so the first real request is quick.
    func warmUp() {
        guard isReady else { return }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            Task.detached(priority: .background) {
                let session = LanguageModelSession(instructions: "Reply with OK.")
                _ = try? await session.respond(to: "OK")
            }
        }
        #endif
    }

    /// Questions worth sending to the model when no command matches.
    static func looksLikeQuestion(_ text: String) -> Bool {
        let first = Wording.simplify(text).split(separator: " ").prefix(2).map(String.init)
        guard let w = first.first else { return false }
        let starters: Set<String> = ["what", "what's", "whats", "who", "who's", "when", "where", "where's", "why", "how", "how's",
                                     "is", "are", "can", "could", "does", "do", "did", "should", "which", "explain", "tell",
                                     "define", "describe", "give", "write", "suggest", "name", "list"]
        return starters.contains(w)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable(description: "Larkhand commands that carry out the request")
struct LarkhandPlan {
    @Guide(description: "Command sentences, each shaped like one of the examples, in the order to run them. Empty if nothing fits.")
    var commands: [String]
}
#endif
