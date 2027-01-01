import Foundation

/// Carries out understood steps one after another, stopping at the first failure,
/// and reports what happened in a single sentence. When Larkhand's own rules don't understand,
/// it can ask Apple Intelligence to rephrase (see AppleIntelligence.swift).
@MainActor
final class Runner {
    struct Report {
        var heard: String
        var actions: [String]
        var message: String
        var readAloud: String?
        var ok: Bool
        var error: LarkhandError?
        /// How the request was reinterpreted by Apple Intelligence, if it was.
        var reworded: String?
        /// A spoken answer rather than something done: Larkhand does not keep listening after it.
        var answerOnly = false
    }

    let interpreter: Interpreter
    var intelligence: AppleIntelligence? = .shared
    /// The model on this Mac choosing among Larkhand's commands. Nil unless its Extras switch is on.
    var local: LocalPicker?

    init(interpreter: Interpreter) { self.interpreter = interpreter }

    func run(_ text: String, ctx: ActionContext) async -> Report {
        switch interpreter.understand(text) {
        case .nothing:
            return Report(heard: text, actions: [], message: "I didn't catch anything.", ok: false)
        case .steps(let steps):
            let report = await execute(steps, heard: text, ctx: ctx)
            // "show me what's new in my downloads" matches the broad "show {app}" phrase but names no app.
            // When a catch-all phrase finds nothing, Apple Intelligence gets a chance to reread the request.
            if steps.count == 1, Runner.broad.contains(steps[0].command.id), case .notFound? = report.error,
               let helped = await askForHelp(text, ctx: ctx, avoiding: steps[0].command.id) {
                return helped
            }
            return report
        case .notUnderstood(let heard, let suggestion):
            var note = ""
            if let local {
                switch await askLocalModel(local, text, ctx: ctx) {
                case .done(let report): return report
                case .unavailable(let why): note = why + " "
                case .nothing: break
                }
                if Task.isCancelled { return Report(heard: text, actions: [], message: "Stopped.", ok: false, error: .cancelled) }
            }
            if var helped = await askForHelp(text, ctx: ctx) {
                helped.message = note + helped.message
                return helped
            }
            var msg = note + "I don't know how to “\(heard)” yet."
            if let s = suggestion { msg += " Try “\(s)”." }
            return Report(heard: text, actions: [], message: msg, ok: false)
        }
    }

    private enum LocalHelp {
        case done(Report)
        case unavailable(String)
        case nothing
    }

    private func askLocalModel(_ local: LocalPicker, _ text: String, ctx: ActionContext) async -> LocalHelp {
        ctx.progress("Asking the local model…")
        let picked: LocalPicker.Result
        do { picked = try await local.pick(text, interpreter: interpreter, apps: ctx.apps.spokenNames) }
        catch { return .done(Report(heard: text, actions: [], message: "Stopped.", ok: false, error: .cancelled)) }
        switch picked {
        case .none: return .nothing
        case .off(let why): return .unavailable(why)
        case .answer:
            // The answer is only words: it is never understood as a command.
            do {
                let answer = try await LocalModel.ask(text, base: local.base)
                return .done(Report(heard: text, actions: ["local.ask"], message: answer, ok: true, answerOnly: true))
            } catch {
                let e = LarkhandError.wrap(error)
                let message = Task.isCancelled ? "Stopped." : e.errorDescription ?? "The local model didn't answer."
                return .done(Report(heard: text, actions: [], message: message, ok: false, error: e, answerOnly: true))
            }
        case .step(let step, let say):
            if !LocalPicker.looksOnly.contains(step.command.id) {
                let yes = await ctx.confirmer.confirm("Did you mean “\(say)”?",
                                                      detail: "The model on this Mac picked this: \(step.command.summary).")
                if Task.isCancelled { return .done(Report(heard: text, actions: [], message: "Stopped.", ok: false, error: .cancelled)) }
                if !yes { return .done(Report(heard: text, actions: [], message: "Okay, I won't.", ok: true, error: .declined, reworded: say)) }
            }
            var report = await execute([step], heard: text, ctx: ctx)
            report.reworded = say
            return .done(report)
        }
    }

    /// Commands whose phrases are mostly free text, so they can catch sentences that meant something else.
    static let broad: Set<String> = ["app.open", "app.switch", "app.quit", "app.hide", "click", "folder.open", "file.open", "win.switchTitle"]

    /// Apple Intelligence fallback: rephrase into known commands, or answer a question.
    private func askForHelp(_ text: String, ctx: ActionContext, avoiding: String? = nil) async -> Report? {
        guard let ai = intelligence, ai.isReady else { return nil }
        ctx.progress("Thinking it over…")
        let examples = interpreter.registry.commands.filter { $0.group != .larkhand }.flatMap { $0.examples.prefix(2) }
        let commands = await ai.rephrase(text, examples: examples, appNames: ctx.apps.spokenNames)
        if Task.isCancelled { return Report(heard: text, actions: [], message: "Stopped.", ok: false, error: .cancelled) }

        // Every suggested sentence must be understood by Larkhand's own rules, or the whole plan is dropped.
        var steps: [Step] = []
        for c in commands {
            guard case .steps(let s) = interpreter.understand(c) else { steps = []; break }
            steps += s
        }
        // Rewording into the same catch-all that already failed would just fail again.
        if steps.count == 1, steps[0].command.id == avoiding { steps = [] }
        if !steps.isEmpty {
            let wording = commands.joined(separator: ", then ")
            // A reinterpreted request is shown and confirmed first, at every level, if it changes anything
            // or has more than one step (the model sometimes adds steps nobody asked for).
            if steps.count > 1 || steps.contains(where: { $0.command.risk >= .changes }) {
                let yes = await ctx.confirmer.confirm("Did you mean “\(wording)”?",
                                                      detail: "Apple Intelligence reworded your request into Larkhand's commands.")
                if !yes {
                    return Report(heard: text, actions: [], message: "Okay, I won't.", ok: true, error: .declined, reworded: wording)
                }
            } else {
                ctx.progress("Taking that as “\(wording)”")
            }
            var report = await execute(steps, heard: text, ctx: ctx)
            report.reworded = wording
            return report
        }

        if ctx.settings.aiAnswersQuestions && AppleIntelligence.looksLikeQuestion(text) {
            ctx.progress("Asking Apple Intelligence…")
            do {
                let answer = try await ai.answer(text)
                return Report(heard: text, actions: ["ai.answer"], message: answer, ok: true)
            } catch {
                let e = LarkhandError.wrap(error)
                return Report(heard: text, actions: ["ai.answer"], message: e.errorDescription ?? "", ok: false, error: e)
            }
        }
        return nil
    }

    private func execute(_ steps: [Step], heard text: String, ctx: ActionContext) async -> Report {
        var done: [String] = []
        var messages: [String] = []
        var aloud: [String] = []
        for (i, step) in steps.enumerated() {
            if Task.isCancelled {
                return Report(heard: text, actions: done, message: "Stopped.", ok: false, error: .cancelled)
            }
            done.append(step.command.id)
            do {
                let outcome = try await step.command.perform(step.slots, ctx)
                if !outcome.message.isEmpty { messages.append(outcome.message) }
                if let r = outcome.readAloud { aloud.append(r) }
                // Give the app a moment to settle before the next step acts on it.
                if i < steps.count - 1 { try await ctx.pause(0.35) }
            } catch {
                let e = LarkhandError.wrap(error)
                let prefix = messages.isEmpty ? "" : messages.joined(separator: " ") + " Then: "
                return Report(heard: text, actions: done, message: prefix + (e.errorDescription ?? "That didn't work."),
                              readAloud: nil, ok: e == .declined, error: e)
            }
        }
        return Report(heard: text, actions: done,
                      message: messages.isEmpty ? "Done." : messages.joined(separator: " "),
                      readAloud: aloud.isEmpty ? nil : aloud.joined(separator: "\n\n"), ok: true)
    }
}
