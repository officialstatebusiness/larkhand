import AppKit
import Speech

/// Runs typed commands from the command line through the real engine, for testing without a microphone:
///
///     Larkhand --plan "open safari then type hello"     (shows what would run, does nothing)
///     Larkhand --run "set volume to 30" --run "what's the volume" [--yes]
///
/// Confirmations are answered "no" unless --yes is given.
@MainActor
enum TestRunner {
    private final class AutoAnswer: Confirmer {
        let yes: Bool
        init(yes: Bool) { self.yes = yes }
        func confirm(_ question: String, detail: String?) async -> Bool {
            print("  ? \(question) → \(yes ? "yes" : "no")")
            return yes
        }
    }

    /// Times the understanding step and the on-screen search, the two things that run on every request.
    static func bench(_ interpreter: Interpreter, _ apps: AppCatalog) {
        let sentences = interpreter.registry.commands.flatMap(\.examples) + [
            "hey larkhand could you please open safari and go to apple dot com then type hello there",
            "this sentence matches nothing at all in the whole command list",
        ]
        let start = Date()
        let rounds = 5
        for _ in 0..<rounds { for s in sentences { _ = interpreter.understand(s) } }
        let perSentence = Date().timeIntervalSince(start) / Double(rounds * sentences.count) * 1000
        print(String(format: "BENCH understand: %.2f ms per sentence (%d sentences)", perSentence, sentences.count))
        var worst = ("", 0.0)
        for s in sentences {
            let t = Date()
            _ = interpreter.understand(s)
            let ms = Date().timeIntervalSince(t) * 1000
            if ms > worst.1 { worst = (s, ms) }
        }
        print(String(format: "BENCH slowest: %.1f ms for “%@”", worst.1, worst.0))
        var t = Date()
        apps.refresh()
        print(String(format: "BENCH app scan: %.0f ms (%d names)", Date().timeIntervalSince(t) * 1000, apps.entries.count))
        t = Date()
        for name in ["safari", "text edit", "system settings", "zzz none"] { _ = apps.find(name) }
        print(String(format: "BENCH app lookup: %.1f ms each", Date().timeIntervalSince(t) * 250))
        let named = CommandLine.arguments.firstIndex(of: "--bench-app").flatMap { i in
            i + 1 < CommandLine.arguments.count ? apps.findRunning(CommandLine.arguments[i + 1]) : nil
        }
        if let front = named ?? NSWorkspace.shared.frontmostApplication {
            t = Date()
            let result = UIFinder.find("zzz no such button", pid: front.processIdentifier)
            let note: String
            switch result {
            case .failure(let f): note = " (\(f))"
            case .success(let h): note = h == nil ? "" : " (found?)"
            }
            print(String(format: "BENCH screen search (worst case, %@): %.0f ms%@", front.localizedName ?? "?", Date().timeIntervalSince(t) * 1000, note))
            if named != nil {
                AXNode.application(front.processIdentifier).set("AXManualAccessibility", kCFBooleanTrue)
                t = Date()
                let page = PageText.collect(pid: front.processIdentifier)
                print(String(format: "BENCH page text: %.0f ms, %d characters", Date().timeIntervalSince(t) * 1000, page.count))
            }
        }
    }

    /// Transcribes audio files with Larkhand's recognizer, without and with its custom vocabulary,
    /// and writes the results to `--out` (needed because this mode is launched through `open`).
    ///     open -n Larkhand.app --args --hear a.aiff --hear b.aiff --out results.txt
    static func hear(_ files: [String], out: String?) async {
        var lines: [String] = []
        let names = AppCatalog().spokenNames
        let phrases = BuiltIns.registry().commands.flatMap(\.examples)
        await Vocabulary.shared.prepare(appNames: names, phrases: phrases, shortcuts: MyCommands.shared.shortcuts.map(\.trigger), locale: Locale.current)
        lines.append("vocabulary: \(Vocabulary.shared.configuration != nil ? "ready" : "failed: \(Vocabulary.shared.lastError ?? "?")")")
        lines.append("speech permission: \(SFSpeechRecognizer.authorizationStatus() == .authorized ? "yes" : "no")")
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else {
            lines.append("no recognizer")
            write(lines, out); return
        }
        lines.append("on-device: \(recognizer.supportsOnDeviceRecognition)")
        let interpreter = Interpreter(registry: BuiltIns.registry())
        let apps = AppCatalog()
        for f in files {
            for custom in [false, true] {
                let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: f))
                request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
                request.addsPunctuation = false
                request.contextualStrings = ["Larkhand"] + names.prefix(70)
                if custom { request.customizedLanguageModel = Vocabulary.shared.configuration }
                let guesses: [String] = await withCheckedContinuation { c in
                    var done = false
                    recognizer.recognitionTask(with: request) { result, error in
                        guard !done else { return }
                        if let r = result, r.isFinal { done = true; c.resume(returning: r.transcriptions.prefix(5).map(\.formattedString)) }
                        else if let e = error { done = true; c.resume(returning: ["ERROR \(e.localizedDescription)"]) }
                    }
                }
                let text = GuessPicker.pick(guesses, interpreter: interpreter, apps: apps)
                var plan = "?"
                if case .steps(let s) = interpreter.understand(text) {
                    plan = s.map { st in st.command.id + "(" + st.slots.spans.keys.sorted().map { st.slots.text($0) ?? "" }.joined(separator: ",") + ")" }.joined(separator: " → ")
                }
                lines.append("\((f as NSString).lastPathComponent) [\(custom ? "with vocabulary" : "plain")] guesses \(guesses.map { "“\($0)”" }.joined(separator: " / ")) → picked “\(text)” → \(plan)")
            }
        }
        write(lines, out)
    }

    private static func write(_ lines: [String], _ out: String?) {
        let text = lines.joined(separator: "\n") + "\n"
        if let out { try? text.write(toFile: out, atomically: true, encoding: .utf8) } else { print(text) }
    }

    /// Feeds recorded speech through Larkhand's real listening pipeline (wake word on) and reports what happened.
    ///     open -n Larkhand.app --args --listen a.aiff --out results.txt
    static func listen(_ files: [String], out: String?) async {
        var lines: [String] = []
        let interpreter = Interpreter(registry: BuiltIns.registry())
        let apps = AppCatalog()
        let s = Settings.shared
        for f in files {
            let ear = Ear()
            ear.wake = WakeWord(name: "larkhand", threshold: s.wakeThreshold, requireHey: s.requireHey)
            ear.endPause = s.endOfSpeechPause
            ear.onDeviceOnly = s.onDeviceOnly
            ear.hints = ["Larkhand", "Hey Larkhand"] + apps.spokenNames.prefix(70)
            var events: [String] = []
            var finished = false
            ear.onWake = { events.append("woke") }
            ear.onTrouble = { events.append("problem: \($0.errorDescription ?? "?")") }
            ear.onCommand = { guesses in
                let picked = GuessPicker.pick(guesses, interpreter: interpreter, apps: apps)
                var plan = "not understood"
                if case .steps(let st) = interpreter.understand(picked) { plan = st.map(\.command.id).joined(separator: " → ") }
                events.append("command “\(picked)” → \(plan)")
                finished = true
            }
            do { try await ear.simulate(file: URL(fileURLWithPath: f), wakeMode: true) } catch { events.append("file error \(error)") }
            for _ in 0..<30 where !finished { try? await Task.sleep(nanoseconds: 100_000_000) }
            ear.stopEverything()
            lines.append("\((f as NSString).lastPathComponent): " + (events.isEmpty ? "nothing happened (wake word not heard)" : events.joined(separator: "; ")))
        }
        write(lines, out)
    }

    static func start() {
        let args = CommandLine.arguments
        var runs: [String] = [], plans: [String] = []
        var i = 1
        while i < args.count {
            if args[i] == "--run", i + 1 < args.count { runs.append(args[i + 1]); i += 2; continue }
            if args[i] == "--plan", i + 1 < args.count { plans.append(args[i + 1]); i += 2; continue }
            i += 1
        }
        let listens = args.indices.filter { args[$0] == "--listen" && $0 + 1 < args.count }.map { args[$0 + 1] }
        if !listens.isEmpty {
            let out = args.firstIndex(of: "--out").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            Task { @MainActor in await listen(listens, out: out); exit(0) }
            return
        }
        let hears = args.indices.filter { args[$0] == "--hear" && $0 + 1 < args.count }.map { args[$0 + 1] }
        if !hears.isEmpty {
            let out = args.firstIndex(of: "--out").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            Task { @MainActor in await hear(hears, out: out); exit(0) }
            return
        }
        let yes = args.contains("--yes")
        let registry = BuiltIns.registry()
        let interpreter = Interpreter(registry: registry)
        interpreter.shortcuts = MyCommands.shared
        MyCommands.shared.understands = { if case .steps = interpreter.understandBuiltIn($0) { return true } else { return false } }
        let runner = Runner(interpreter: interpreter)
        let apps = AppCatalog()

        if args.contains("--bench") { bench(interpreter, apps) }
        for (i, a) in args.enumerated() where a == "--find" && i + 1 < args.count {
            let name = args[i + 1]
            let top = apps.entries.map { ($0.name, AppCatalog.score(spoken: name, name: $0.name), Wording.soundKey($0.name)) }
                .sorted { $0.1 > $1.1 }.prefix(3)
            print("FIND “\(name)” [\(Wording.soundKey(name))] → " + top.map { String(format: "%@ %.2f [%@]", $0.0, $0.1, $0.2) }.joined(separator: ", "))
        }

        for p in plans {
            switch interpreter.understand(p) {
            case .nothing: print("PLAN “\(p)” → nothing")
            case .notUnderstood(let h, let s): print("PLAN “\(p)” → not understood: “\(h)”\(s.map { " (try “\($0)”)" } ?? "")")
            case .steps(let steps):
                let parts = steps.map { st -> String in
                    let slots = st.slots.spans.keys.sorted().map { "\($0)=\(st.slots.text($0) ?? "")" }.joined(separator: ", ")
                    return slots.isEmpty ? st.command.id : "\(st.command.id)(\(slots))"
                }
                print("PLAN “\(p)” → " + parts.joined(separator: " → "))
            }
        }

        Task { @MainActor in
            var failures = 0
            for r in runs {
                let ctx = ActionContext(settings: Settings.shared, confirmer: AutoAnswer(yes: yes), apps: apps,
                                        targetApp: NSWorkspace.shared.frontmostApplication)
                let report = await runner.run(r, ctx: ctx)
                let via = report.reworded.map { " [Apple Intelligence → “\($0)”]" } ?? ""
                print("RUN “\(r)”\(via) → \(report.ok ? "OK" : "FAILED"): \(report.message)")
                if let extra = report.readAloud { print("   " + extra.prefix(300).replacingOccurrences(of: "\n", with: " ")) }
                if !report.ok { failures += 1 }
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
    }
}
