import Foundation

/// The words a phrase captured, readable as original text, simplified text or a number.
struct Slots {
    let utterance: Utterance
    let spans: [String: Range<Int>]

    func text(_ name: String) -> String? {
        guard let r = spans[name] else { return nil }
        let s = utterance.original(r)
        return s.isEmpty ? nil : s
    }

    func simple(_ name: String) -> String? {
        guard let r = spans[name] else { return nil }
        return utterance.keys[r].joined(separator: " ")
    }

    func number(_ name: String) -> Int? {
        guard let r = spans[name] else { return nil }
        return NumberWords.parse(Array(utterance.keys[r]))
    }

    func has(_ name: String) -> Bool { spans[name] != nil }

    /// Original text from the start of one slot to the end of another, including the words between.
    func text(from first: String, through last: String) -> String? {
        guard let a = spans[first], let b = spans[last] else { return nil }
        return utterance.original(min(a.lowerBound, b.lowerBound)..<max(a.upperBound, b.upperBound))
    }

    /// The whole heard sentence for this step.
    var heard: String { utterance.original(0..<utterance.words.count) }
}

enum CommandGroup: String, CaseIterable, Identifiable {
    case apps = "Apps"
    case windows = "Windows"
    case system = "Sound, screen & system"
    case files = "Files & folders"
    case typing = "Typing & keys"
    case clicking = "Clicking & menus"
    case web = "Internet"
    case reading = "Reading & info"
    case helpers = "Timers, maths & handy things"
    case intelligence = "Apple Intelligence"
    case larkhand = "Larkhand"
    var id: String { rawValue }
}

/// One thing Larkhand can do, with the ways of saying it.
/// To add a command: make one of these and register it (see BuiltIns).
struct Command: Identifiable {
    typealias Handler = @MainActor (Slots, ActionContext) async throws -> Outcome

    let id: String
    let group: CommandGroup
    let summary: String
    let examples: [String]
    let phrases: [Phrase]
    /// Highest risk this command can reach (shown in the command list; handlers confirm the exact case).
    let risk: Risk
    /// Breaks ties between equally specific phrases; higher wins.
    let priority: Int
    /// Optional extra check on the captured words ("12 times 7" must really be arithmetic).
    /// A phrase that matches but fails this check doesn't count, so other commands get a chance.
    let accepts: ((Slots) -> Bool)?
    let perform: Handler

    init(_ id: String, _ group: CommandGroup, _ summary: String, risk: Risk = .harmless, priority: Int = 0,
         examples: [String], say phrases: [String], accepts: ((Slots) -> Bool)? = nil, perform: @escaping Handler) {
        self.id = id
        self.group = group
        self.summary = summary
        self.examples = examples
        self.phrases = phrases.map(Phrase.init)
        self.risk = risk
        self.priority = priority
        self.accepts = accepts
        self.perform = perform
    }
}

/// All known commands. Order of registration doesn't matter; specificity does.
final class CommandRegistry {
    private(set) var commands: [Command] = []

    func add(_ command: Command) {
        precondition(!commands.contains { $0.id == command.id }, "Duplicate command id \(command.id)")
        commands.append(command)
    }

    func add(_ list: [Command]) { list.forEach(add) }

    func command(id: String) -> Command? { commands.first { $0.id == id } }

    /// The best command for a stretch of speech, or nil.
    func best(for u: Utterance) -> (Command, Slots)? {
        var winner: (Command, Phrase.Match)?
        for c in commands {
            for p in c.phrases {
                guard let m = p.match(u) else { continue }
                if let check = c.accepts, !check(Slots(utterance: u, spans: m.slots)) { continue }
                if let w = winner {
                    let better = m.fixedWords > w.1.fixedWords
                        || (m.fixedWords == w.1.fixedWords && c.priority > w.0.priority)
                    if !better { continue }
                }
                winner = (c, m)
            }
        }
        guard let (c, m) = winner else { return nil }
        return (c, Slots(utterance: u, spans: m.slots))
    }

    /// Words that help the speech recognizer (command verbs and fixed words).
    var vocabulary: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for c in commands {
            for p in c.phrases {
                for seq in p.sequences {
                    for atom in seq { if case .word(let w) = atom, w.count > 3, seen.insert(w).inserted { out.append(w) } }
                }
            }
        }
        return out
    }
}

/// One action to carry out, already matched.
struct Step {
    let command: Command
    let slots: Slots
}

enum Understanding {
    case steps([Step])
    case notUnderstood(heard: String, suggestion: String?)
    case nothing
}

/// Turns a heard sentence into steps: strips the wake word and politeness, splits
/// "do this then that", and matches each part against the registry.
@MainActor
final class Interpreter {
    let registry: CommandRegistry
    var wake = WakeWord()

    init(registry: CommandRegistry) { self.registry = registry }

    private static let leadingFiller: [[String]] = [
        ["hey"], ["ok"], ["okay"], ["um"], ["uh"], ["so"], ["please"], ["can", "you"], ["could", "you"],
        ["would", "you"], ["will", "you"], ["i", "want", "you", "to"], ["i'd", "like", "you", "to"],
        ["i", "need", "you", "to"], ["go", "ahead", "and"], ["just"], ["now"], ["kindly"],
    ]
    private static let trailingFiller: [[String]] = [
        ["please"], ["for", "me"], ["thanks"], ["thank", "you"], ["now"], ["right", "now"], ["okay"], ["ok"],
    ]
    /// Commands whose free text runs to the end of the sentence ("type ... then ..." is all typed).
    private static let dictationVerbs: Set<String> = ["type", "write", "dictate", "enter", "search", "google", "look"]

    /// Your own voice shortcuts (see MyCommands). Nil in tests unless set.
    var shortcuts: MyCommands?

    func understand(_ text: String) -> Understanding {
        understand(text, expandShortcuts: true)
    }

    /// Built-in commands only (used to check that a shortcut's action is something Larkhand can do).
    func understandBuiltIn(_ text: String) -> Understanding {
        understand(text, expandShortcuts: false)
    }

    private func understand(_ text: String, expandShortcuts: Bool) -> Understanding {
        var u = Utterance(text)
        u = wake.strip(from: u)
        u = Interpreter.trim(u)
        guard !u.words.isEmpty else { return .nothing }

        // A shortcut is the whole sentence; it expands into ordinary commands (one level only, so no loops).
        if expandShortcuts, let action = shortcuts?.action(for: u.original(0..<u.words.count)) {
            return understand(action, expandShortcuts: false)
        }
        // "when I say good morning do open Mail then open Calendar" is one command, "then" and all.
        if u.keys.count > 2, u.keys[0] == "when", u.keys[1] == "i",
           let (c, s) = registry.best(for: u), c.id == "my.teach" {
            return .steps([Step(command: c, slots: s)])
        }

        var steps: [Step] = []
        for part in splitThen(u) {
            let piece = Interpreter.trim(part)
            guard !piece.words.isEmpty else { continue }
            if let s = matchWithAnd(piece) {
                steps.append(contentsOf: s)
            } else {
                return .notUnderstood(heard: piece.original(0..<piece.words.count), suggestion: suggestion(for: piece))
            }
        }
        return steps.isEmpty ? .nothing : .steps(steps)
    }

    /// Splits on "then" / "and then" / "after that", except inside dictated text.
    private func splitThen(_ u: Utterance) -> [Utterance] {
        var parts: [Utterance] = []
        var start = 0
        var i = 0
        let keys = u.keys
        while i < keys.count {
            if i == start, Interpreter.dictationVerbs.contains(keys[i]) {
                // "type hello then press enter": stop the typed text only at "then press/click/open..."
                if let cut = dictationEnd(keys, from: i + 1) {
                    parts.append(u.slice(start..<cut.textEnd))
                    start = cut.nextStart
                    i = start
                    continue
                }
                break
            }
            var cutLength = 0
            if keys[i] == "then" { cutLength = 1 }
            if keys[i] == "and", i + 1 < keys.count, keys[i + 1] == "then" { cutLength = 2 }
            if keys[i] == "after", i + 1 < keys.count, keys[i + 1] == "that" { cutLength = 2 }
            if cutLength > 0 && i > start {
                parts.append(u.slice(start..<i))
                start = i + cutLength
                i = start
                continue
            }
            i += 1
        }
        if start < keys.count { parts.append(u.slice(start..<keys.count)) }
        return parts
    }

    /// Inside dictated text, a "then" only ends the text when what follows is itself a command.
    private func dictationEnd(_ keys: [String], from: Int) -> (textEnd: Int, nextStart: Int)? {
        var i = from
        while i < keys.count {
            if keys[i] == "then" || (keys[i] == "and" && i + 1 < keys.count && keys[i + 1] == "then") {
                let skip = keys[i] == "then" ? 1 : 2
                let rest = Array(keys[(i + skip)...])
                if !rest.isEmpty, registry.best(for: Utterance(rest.joined(separator: " "))) != nil, i > from {
                    return (i, i + skip)
                }
            }
            i += 1
        }
        return nil
    }

    /// Matches a piece; if it doesn't match whole, tries splitting at one "and".
    private func matchWithAnd(_ u: Utterance) -> [Step]? {
        let whole = registry.best(for: u)
        let keys = u.keys
        if let (c, s) = whole {
            // "open safari and go to apple dot com": the app slot swallowed a second command.
            // Free text that is meant to contain "and" (typing, searching) is kept whole.
            let keepsAnd: Set<String> = ["type.text", "web.search", "find.text", "folder.create", "win.switchTitle", "my.teach", "ai.ask", "say"]
            let slotHasAnd = s.spans.values.contains { r in keys[r].contains("and") }
            if !slotHasAnd || keepsAnd.contains(c.id) { return [Step(command: c, slots: s)] }
            if let split = splitAtAnd(u) { return split }
            return [Step(command: c, slots: s)]
        }
        return splitAtAnd(u)
    }

    private func splitAtAnd(_ u: Utterance) -> [Step]? {
        let keys = u.keys
        for i in keys.indices where keys[i] == "and" && i > 0 && i < keys.count - 1 {
            let left = Interpreter.trim(u.slice(0..<i)), right = Interpreter.trim(u.slice((i + 1)..<keys.count))
            if let a = registry.best(for: left), let b = matchWithAnd(right) {
                return [Step(command: a.0, slots: a.1)] + b
            }
        }
        return nil
    }

    static func trim(_ u: Utterance) -> Utterance {
        var lo = 0, hi = u.words.count
        let keys = u.keys
        var changed = true
        while changed && lo < hi {
            changed = false
            for f in leadingFiller where f.count <= hi - lo && Array(keys[lo..<(lo + f.count)]) == f {
                // Keep "now" if it's the whole thing; keep "please" etc. only as filler.
                lo += f.count; changed = true; break
            }
        }
        // Dictated text is typed exactly as said, so "type see you now" keeps its "now".
        let dictating = lo < hi && ["type", "write", "dictate"].contains(keys[lo])
        changed = !dictating
        while changed && lo < hi {
            changed = false
            for f in trailingFiller where f.count <= hi - lo && Array(keys[(hi - f.count)..<hi]) == f {
                hi -= f.count; changed = true; break
            }
        }
        return u.slice(lo..<hi)
    }

    private func suggestion(for u: Utterance) -> String? {
        let heard = u.keys.joined(separator: " ")
        var best: (String, Double)?
        for c in registry.commands {
            for e in c.examples {
                let score = Wording.closeness(heard, Wording.simplify(e))
                if score > (best?.1 ?? 0.5) { best = (e, score) }
            }
        }
        return best?.0
    }
}

/// Recognises the wake word ("Larkhand", "Hey Larkhand"), also when the recognizer hears two words
/// ("lark hand") or spells it a little differently ("larkand").
struct WakeWord {
    var name = "larkhand"
    var threshold = 0.75
    var requireHey = false

    /// Rough sound-alike key: c/ch/k → k, y → i, ph → f, doubled letters squeezed, final e dropped.
    static func soundKey(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("ph", "f"), ("ch", "k"), ("ck", "k"), ("c", "k"), ("q", "k"), ("y", "i"), ("z", "s")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        var out = ""
        for ch in t where ch.isLetter && out.last != ch { out.append(ch) }
        if out.count > 3, out.hasSuffix("e") { out.removeLast() }
        return out
    }

    func isName(_ key: String) -> Bool {
        Wording.closeness(WakeWord.soundKey(key), WakeWord.soundKey(name)) >= threshold
    }

    /// How many words the name takes up at `i`: 0 if it isn't there, 2 for "lark hand".
    func length(in keys: [String], at i: Int) -> Int {
        guard i < keys.count else { return 0 }
        // Two words first, so "lark hand" never leaves a stray "hand" in front of the command.
        if i + 1 < keys.count, keys[i].count >= 3, keys[i + 1].count >= 3, keys[i].count <= 6, isName(keys[i] + keys[i + 1]) { return 2 }
        return isName(keys[i]) ? 1 : 0
    }

    private static let hellos: Set<String> = ["hey", "hi", "ok", "okay", "hello", "yo"]

    /// Index of the first word after the wake word, if the wake word is present.
    func locate(in keys: [String]) -> Int? {
        for i in keys.indices {
            let n = length(in: keys, at: i)
            if n == 0 || (requireHey && !(i > 0 && WakeWord.hellos.contains(keys[i - 1]))) { continue }
            return i + n
        }
        return nil
    }

    /// Removes a leading "hey larkhand" (or "larkhand,") from typed or heard commands.
    func strip(from u: Utterance) -> Utterance {
        let keys = u.keys
        let start = keys.first.map(WakeWord.hellos.contains) == true ? 1 : 0
        let n = length(in: keys, at: start)
        return u.slice((n > 0 ? start + n : 0)..<keys.count)
    }
}
