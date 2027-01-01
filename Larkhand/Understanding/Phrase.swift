import Foundation

/// Larkhand's phrase notation for describing what people say:
///
///     (open | launch | start) [the] {app} [app]
///
/// • `(a | b c)`   one of the choices (a choice may be several words)
/// • `[a | b]`     optional, or one of the choices
/// • `{name}`      captures one or more words of free text
/// • `{name:number}` captures a spoken number ("fifty", "75 percent")
///
/// Each phrase is unrolled into plain sequences once, at start-up, so matching a heard
/// sentence is a simple left-to-right walk with backtracking over slot lengths.
struct Phrase {
    enum SlotKind { case text, number }

    enum Atom: Equatable {
        case word(String)
        case slot(String, SlotKind)
    }

    let source: String
    let sequences: [[Atom]]

    init(_ source: String) {
        self.source = source
        var reader = Reader(tokens: Phrase.lex(source))
        let tree = reader.sequence()
        sequences = Phrase.unroll(tree).map { seq in
            // Collapse any accidental empty words.
            seq.filter { if case .word(let w) = $0 { return !w.isEmpty } else { return true } }
        }.filter { !$0.isEmpty }
    }

    // MARK: Matching

    struct Match {
        var slots: [String: Range<Int>]
        /// Count of fixed words matched: more fixed words = more specific phrase.
        var fixedWords: Int
    }

    func match(_ u: Utterance) -> Match? {
        var best: Match?
        for seq in sequences {
            if let m = Phrase.walk(seq, u), m.fixedWords > (best?.fixedWords ?? -1) { best = m }
        }
        return best
    }

    private static func walk(_ atoms: [Atom], _ u: Utterance) -> Match? {
        let keys = u.keys
        // Words still required after position a (each slot needs at least one).
        var tailNeed = Array(repeating: 0, count: atoms.count + 1)
        for a in stride(from: atoms.count - 1, through: 0, by: -1) { tailNeed[a] = tailNeed[a + 1] + 1 }

        func go(_ a: Int, _ w: Int, _ slots: [String: Range<Int>], _ fixed: Int) -> Match? {
            if a == atoms.count { return w == keys.count ? Match(slots: slots, fixedWords: fixed) : nil }
            if keys.count - w < tailNeed[a] { return nil }
            switch atoms[a] {
            case .word(let expected):
                guard w < keys.count, Phrase.same(keys[w], expected) else { return nil }
                return go(a + 1, w + 1, slots, fixed + 1)
            case .slot(let name, let kind):
                let lastEnd = keys.count - tailNeed[a + 1]
                guard lastEnd >= w + 1 else { return nil }
                for end in (w + 1)...lastEnd {
                    if kind == .number, NumberWords.parse(Array(keys[w..<end])) == nil { continue }
                    var next = slots
                    next[name] = w..<end
                    if let m = go(a + 1, end, next, fixed) { return m }
                }
                return nil
            }
        }
        return go(0, 0, [:], 0)
    }

    /// Spoken-word equivalence: small spelling differences the recognizer makes.
    static func same(_ heard: String, _ expected: String) -> Bool {
        if heard == expected { return true }
        let pairs: [String: Set<String>] = [
            "ok": ["okay"], "okay": ["ok"],
            "volume": ["volumes"],
            "window": ["windows"],
            "tab": ["tabs"],
            "folder": ["folders"],
            "turn": ["turned"],
            "web": ["website"],
            "site": ["sight", "cite"],
            "two": ["2", "to", "too"],
        ]
        return pairs[expected]?.contains(heard) ?? false
    }

    // MARK: Parsing the notation

    private enum Token: Equatable { case open, close, optOpen, optClose, bar, slot(String, SlotKind), word(String) }

    private indirect enum Node {
        case word(String)
        case slot(String, SlotKind)
        case choice([[Node]])
    }

    private static func lex(_ s: String) -> [Token] {
        var out: [Token] = []
        var i = s.startIndex
        var buffer = ""
        func flush() {
            if !buffer.isEmpty { out.append(.word(buffer.lowercased())); buffer = "" }
        }
        while i < s.endIndex {
            let c = s[i]
            switch c {
            case "(": flush(); out.append(.open)
            case ")": flush(); out.append(.close)
            case "[": flush(); out.append(.optOpen)
            case "]": flush(); out.append(.optClose)
            case "|": flush(); out.append(.bar)
            case "{":
                flush()
                let close = s[i...].firstIndex(of: "}") ?? s.endIndex
                let inner = s[s.index(after: i)..<close]
                let parts = inner.split(separator: ":").map(String.init)
                out.append(.slot(parts.first ?? "text", parts.count > 1 && parts[1] == "number" ? .number : .text))
                i = close
            case " ", "\t", "\n": flush()
            default: buffer.append(c)
            }
            if i < s.endIndex { i = s.index(after: i) }
        }
        flush()
        return out
    }

    private struct Reader {
        let tokens: [Token]
        var at = 0

        mutating func sequence() -> [Node] {
            var nodes: [Node] = []
            while at < tokens.count {
                let t = tokens[at]
                switch t {
                case .close, .optClose, .bar: return nodes
                case .open:
                    at += 1
                    let alts = alternatives(until: .close)
                    nodes.append(.choice(alts))
                case .optOpen:
                    at += 1
                    var alts = alternatives(until: .optClose)
                    alts.append([])
                    nodes.append(.choice(alts))
                case .slot(let name, let kind):
                    at += 1
                    nodes.append(.slot(name, kind))
                case .word(let w):
                    at += 1
                    nodes.append(.word(w))
                }
            }
            return nodes
        }

        mutating func alternatives(until end: Token) -> [[Node]] {
            var alts: [[Node]] = [sequence()]
            while at < tokens.count {
                if tokens[at] == .bar { at += 1; alts.append(sequence()); continue }
                if tokens[at] == end { at += 1 }
                break
            }
            return alts
        }
    }

    private static func unroll(_ nodes: [Node]) -> [[Atom]] {
        var results: [[Atom]] = [[]]
        for node in nodes {
            switch node {
            case .word(let w): results = results.map { $0 + [.word(w)] }
            case .slot(let n, let k): results = results.map { $0 + [.slot(n, k)] }
            case .choice(let alts):
                let options = alts.flatMap { unroll($0) }
                results = results.flatMap { prefix in options.map { prefix + $0 } }
            }
        }
        return results
    }
}
