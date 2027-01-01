import Foundation

/// When Larkhand's own rules don't understand a sentence, the model on this Mac may choose ONE of Larkhand's
/// existing commands for it. The model never acts by itself: its choice is checked here against the command
/// list, read again by Larkhand's own rules, and anything that does more than look is shown for a yes.
@MainActor
struct LocalPicker {
    /// The server on this Mac. Tests point it at a pretend one.
    var base = LocalModel.base
    var timeout: TimeInterval = 45
    /// Whether a question may be passed on to the model to answer in words (the "Ask local" switch).
    var canAnswer = false

    enum Result {
        case step(Step, say: String)
        /// No command does it: it is a question, or something to be written or told.
        case answer
        /// The model found no command that fits, or its choice did not pass the checks.
        case none
        /// The server is not there or did not answer.
        case off(String)
    }

    /// Commands the model may never choose: they delete or forget things for good, lose unsaved work,
    /// teach Larkhand new commands, or go online.
    static let never: Set<String> = [
        "files.trash", "clip.clear", "my.forget", "my.teach", "app.forceQuit", "sys.restart", "sys.shutdown",
        "sys.logout", "web.open", "web.search", "web.read", "web.weather", "page.summarize",
    ]

    /// Commands that only look or tell. Every other choice is shown for a yes first.
    static let looksOnly: Set<String> = [
        "info.time", "info.date", "info.battery", "vol.get", "app.list", "timer.status", "calc", "convert",
        "random.coin", "random.die", "where", "my.list", "clip.read", "read.selection", "read.notifications",
        "screen.read", "screen.window", "screen.pointer", "screen.controls", "page.read",
    ]

    /// Words that are never handed to typing, clicking or key commands on a model's say-so.
    private static let dangerous: Set<String> = [
        "delete", "erase", "empty", "remove", "trash", "bin", "format", "password", "passcode", "backspace",
    ]
    private static let secret: Set<String> = ["password", "passwords", "passcode", "pin", "cvv"]

    private static let speakWords: Set<String> = ["say", "speak", "repeat", "aloud", "announce", "pronounce"]
    private static let typeWords: Set<String> = ["type", "write", "jot", "enter", "put", "insert", "spell"]

    /// Commands whose free text goes into the Mac: every word of it must be something the person said.
    private static let ownWordsOnly: Set<String> = [
        "type.text", "find.text", "say", "folder.create", "click", "menu.choose", "key.press", "win.switchTitle",
        "screen.find",
    ]

    static func offered(_ registry: CommandRegistry) -> [Command] {
        registry.commands.filter { $0.group != .larkhand && $0.group != .intelligence && !never.contains($0.id) }
    }

    static func instructions(_ commands: [Command], apps: [String], canAnswer: Bool = false) -> String {
        let list = commands.map { c in
            "\(c.id) | \(c.summary) | " + c.examples.map { "\"\($0)\"" }.joined(separator: ", ")
        }.joined(separator: "\n")
        let question = canAnswer ? """

            If the person asks to be told or written something that no command gives (a story, a fact, advice), \
            reply {"command": "answer", "say": ""}.
            """ : ""
        return """
        You match a spoken request to ONE command of a Mac voice assistant. Speech recognition may have misheard words.
        Commands, one per line as: id | what it does | example sentences
        \(list)

        Apps on this Mac: \(apps.prefix(80).joined(separator: ", "))

        Reply with JSON: {"command": id, "say": sentence}.
        "say" must be one of that command's example sentences, word for word, changing only the details \
        (the number, the app name, the thing to find or type). Keep the person's own words for details.
        A complaint asks for a change, not a look-up: choose the direction that fixes it \
        (too loud means turn the volume down, can't hear means turn it up).
        If no command does what was asked, or it needs more than one command, reply {"command": "none", "say": ""}.
        """ + question
    }

    func request(_ heard: String, commands: [Command], apps: [String], model: String) throws -> URLRequest {
        let schema: [String: Any] = [
            "type": "object", "required": ["command", "say"], "additionalProperties": false,
            "properties": ["command": ["type": "string",
                                       "enum": (canAnswer ? ["none", "answer"] : ["none"]) + commands.map(\.id)],
                           "say": ["type": "string"]],
        ]
        var r = URLRequest(url: base.appendingPathComponent("chat/completions"), timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "stream": false, "max_tokens": 200, "temperature": 0,
            // Choosing from a list needs no thinking out loud, which would take many seconds.
            "chat_template_kwargs": ["enable_thinking": false],
            "response_format": ["type": "json_schema",
                                "json_schema": ["name": "pick", "strict": true, "schema": schema]],
            "messages": [["role": "system", "content": Self.instructions(commands, apps: apps, canAnswer: canAnswer)],
                         ["role": "user", "content": heard]],
        ] as [String: Any])
        return r
    }

    /// The command and sentence in the model's reply, if it is the JSON asked for.
    static func parse(_ reply: String) -> (command: String, say: String)? {
        guard let open = reply.firstIndex(of: "{"), let close = reply.lastIndex(of: "}"), open < close,
              let top = try? JSONSerialization.jsonObject(with: Data(reply[open...close].utf8)) as? [String: Any],
              let command = top["command"] as? String, let say = top["say"] as? String else { return nil }
        return (command, say.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Checks the model's choice. Nil unless it is one offered command, said in a way Larkhand itself understands,
    /// with nothing dangerous or made up in it.
    static func check(_ reply: (command: String, say: String), heard: String, interpreter: Interpreter) -> Step? {
        guard offered(interpreter.registry).contains(where: { $0.id == reply.command }),
              !reply.say.isEmpty, reply.say.count <= 200,
              case .steps(let steps) = interpreter.understandBuiltIn(reply.say),
              steps.count == 1, let step = steps.first, step.command.id == reply.command else { return nil }
        let said = Set(Utterance(heard).keys)
        let captured = step.slots.spans.values.flatMap { step.slots.utterance.keys[$0] }
        if captured.contains(where: { dangerous.contains($0) }) { return nil }
        if ownWordsOnly.contains(step.command.id) && !captured.allSatisfy({ said.contains($0) }) { return nil }
        // "Tell me a story" must not come back as Larkhand reading those words out. Speaking is only for when asked to.
        if step.command.id == "say" && said.isDisjoint(with: speakWords) { return nil }
        // Likewise typing: a request that doesn't ask for words to be written must not be typed into the Mac.
        if step.command.id == "type.text" && said.isDisjoint(with: typeWords) { return nil }
        // Opening "an app" that is really a web address would go online.
        if step.command.group == .apps, let name = step.slots.text("app"), Do.looksLikeAddress(name) { return nil }
        return step
    }

    /// Anything about secrets is not even shown to the model.
    static func mayAsk(_ heard: String) -> Bool {
        let keys = Utterance(heard).keys
        return !keys.isEmpty && keys.count <= 60 && !keys.contains(where: secret.contains)
    }

    func pick(_ heard: String, interpreter: Interpreter, apps: [String]) async throws -> Result {
        guard Self.mayAsk(heard), LocalModel.isThisMac(base) else { return .none }
        let commands = Self.offered(interpreter.registry)
        let data: Data, code: Int
        do {
            let model = try await LocalModel.modelName(base: base)
            (data, code) = try await LocalModel.send(request(heard, commands: commands, apps: apps, model: model))
        } catch is CancellationError {
            throw LarkhandError.cancelled
        } catch let e as URLError where e.code == .timedOut {
            return .off("The local model took too long to answer.")
        } catch {
            try Task.checkCancellation()
            return .off("The local model's server isn't running.")
        }
        guard code == 200 else { return .off("The local model refused the request (code \(code)).") }
        guard let text = LocalModel.answer(from: data), let reply = Self.parse(text) else { return .none }
        if canAnswer && reply.command == "answer" { return .answer }
        guard let step = Self.check(reply, heard: heard, interpreter: interpreter) else { return .none }
        return .step(step, say: reply.say)
    }
}
