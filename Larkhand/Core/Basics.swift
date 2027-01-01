import Foundation

/// How much an action can change. Confirmation rules key off this.
enum Risk: Int, Comparable {
    /// Looks or reads only, or a trivial adjustment (open an app, set the volume).
    case harmless = 0
    /// Changes what's on screen or in a document (type, click, close a window).
    case changes = 1
    /// Deletes, sends, buys, or changes system state. Always confirmed.
    case risky = 2

    static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .harmless: return "Safe"
        case .changes: return "Changes things"
        case .risky: return "Asks first"
        }
    }
}

enum Permission: String, CaseIterable, Identifiable {
    case microphone, speech, accessibility, automation, screen
    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .speech: return "Speech Recognition"
        case .accessibility: return "Accessibility"
        case .automation: return "Automation (Finder, System Events)"
        case .screen: return "Screen Recording (optional)"
        }
    }
}

/// Every failure Larkhand reports, worded for a person rather than a log.
enum LarkhandError: LocalizedError, Equatable {
    case needsPermission(Permission, String)
    case notFound(String)
    case cannotDo(String)
    case network(String)
    case declined
    case cancelled

    var errorDescription: String? {
        switch self {
        case .needsPermission(_, let why): return why
        case .notFound(let what): return what
        case .cannotDo(let why): return why
        case .network(let why): return why
        case .declined: return "Okay, I won't."
        case .cancelled: return "Stopped."
        }
    }

    /// Maps anything thrown (including Swift's own CancellationError) to a LarkhandError.
    static func wrap(_ error: Error) -> LarkhandError {
        if let k = error as? LarkhandError { return k }
        if error is CancellationError { return .cancelled }
        if let u = error as? URLError { return .network(WebDescriptions.describe(u)) }
        return .cannotDo(error.localizedDescription)
    }
}

/// What a finished action reports back.
struct Outcome {
    var message: String
    /// Long text (selected text, a page summary) to read aloud in full.
    var readAloud: String?

    init(_ message: String, readAloud: String? = nil) {
        self.message = message
        self.readAloud = readAloud
    }
}

enum WebDescriptions {
    static func describe(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "You seem to be offline, so I couldn't reach the internet."
        case .timedOut:
            return "The website took too long to answer."
        case .cannotFindHost, .dnsLookupFailed:
            return "I couldn't find that website."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
            return "That website's secure connection didn't check out, so I stopped."
        default:
            return "The internet request failed (\(e.code.rawValue))."
        }
    }
}

/// Small text helpers shared by the matcher, the app finder and the UI search.
enum Wording {
    /// Lowercased, punctuation at word edges removed, single spaces.
    static func simplify(_ s: String) -> String {
        let lowered = s.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "…", with: " ")
        var out = ""
        for ch in lowered {
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "." || ch == "%" || ch == "&" || ch == "+" {
                out.append(ch)
            } else {
                out.append(" ")
            }
        }
        return out.split(separator: " ").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".'")) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Edit distance between two strings (insert, delete, substitute all cost 1).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...y.count {
                let above = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, diagonal + (x[i - 1] == y[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return row[y.count]
    }

    /// 1.0 for identical strings, falling toward 0 as they differ.
    static func closeness(_ a: String, _ b: String) -> Double {
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 1 }
        return 1 - Double(editDistance(a, b)) / Double(longest)
    }

    /// A rough "how it sounds" key, so names the recognizer spells differently still meet:
    /// made-up app names the recognizer splits or respells all become close to one key.
    static func soundKey(_ s: String) -> String {
        var t = s.lowercased().filter { $0.isLetter || $0.isNumber }
        for (a, b) in [("ph", "f"), ("gh", ""), ("ck", "k"), ("ch", "k"), ("th", "t"), ("dg", "j"), ("x", "ks"),
                       ("c", "k"), ("q", "k"), ("z", "s"), ("y", "i")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        if t.count > 3, t.hasSuffix("e") { t.removeLast() }
        var out = ""
        for ch in t {
            let c: Character = "aeiou".contains(ch) ? "a" : ch
            if out.last != c { out.append(c) }
        }
        return out
    }

    /// The consonants that carry a word, which recognizers mangle least: vowels and the soft w/h/i sounds
    /// after the start are dropped. Only the consonants are left.
    static func skeleton(_ key: String) -> String {
        var out = ""
        for (i, ch) in key.enumerated() {
            if ch == "a" { continue }
            if i > 1 && "whi".contains(ch) { continue }
            if out.last != ch { out.append(ch) }
        }
        return out
    }

    /// How alike two names sound, 0...1. They must start with the same sound ("Twitter" is never "Weather").
    static func soundsLike(_ a: String, _ b: String) -> Double {
        let x = soundKey(a), y = soundKey(b)
        guard x.count >= 3, y.count >= 3 else { return x == y ? 1 : 0 }
        guard x.first == y.first else { return 0 }
        let vowelsToo = closeness(x, y)
        let sx = skeleton(x), sy = skeleton(y)
        let bones = sx.count >= 3 && sy.count >= 3 ? (sx == sy ? 1 : closeness(sx, sy) * 0.9) : 0
        return max(vowelsToo, bones)
    }

    /// How well a spoken name fits an on-screen or installed name, 0...1.
    /// Larkhand's own blend: exact words beat prefixes beat shared words beat spelling closeness.
    static func fit(spoken: String, name: String) -> Double {
        let s = simplify(spoken), n = simplify(name)
        guard !s.isEmpty, !n.isEmpty else { return 0 }
        if s == n { return 1 }
        let compactS = s.replacingOccurrences(of: " ", with: ""), compactN = n.replacingOccurrences(of: " ", with: "")
        if compactS == compactN { return 0.97 }
        let sWords = s.split(separator: " ").map(String.init)
        let nWords = n.split(separator: " ").map(String.init)
        var best = 0.0
        if n.hasPrefix(s + " ") || (s.count >= 3 && n.hasPrefix(s)) {
            best = max(best, 0.86 - 0.02 * Double(max(0, nWords.count - sWords.count)))
        }
        if s.hasPrefix(n + " ") { best = max(best, 0.7) }
        let shared = Set(sWords).intersection(nWords)
        if shared.count == sWords.count {
            best = max(best, 0.82 - 0.03 * Double(nWords.count - shared.count))
        } else if !shared.isEmpty {
            let union = Set(sWords).union(nWords).count
            best = max(best, 0.7 * Double(shared.count) / Double(union))
        }
        best = max(best, 0.78 * closeness(compactS, compactN))
        return best
    }
}
