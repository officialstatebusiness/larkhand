import Foundation

/// One spoken word: `key` is the simplified form used for matching,
/// `range` points back at the exact original text (casing and punctuation kept for typing).
struct Word: Equatable {
    let key: String
    let range: Range<String.Index>
}

/// A heard sentence split into words, keeping the original text.
struct Utterance {
    let text: String
    let words: [Word]

    init(_ text: String) {
        self.text = text
        var found: [Word] = []
        var start: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isWhitespace {
                if let s = start { Utterance.add(text, s..<i, to: &found); start = nil }
            } else if start == nil {
                start = i
            }
            i = text.index(after: i)
        }
        if let s = start { Utterance.add(text, s..<text.endIndex, to: &found) }
        words = found
    }

    private init(text: String, words: [Word]) {
        self.text = text
        self.words = words
    }

    private static func add(_ text: String, _ range: Range<String.Index>, to list: inout [Word]) {
        let key = Wording.simplify(String(text[range])).replacingOccurrences(of: " ", with: "")
        guard !key.isEmpty else { return }
        list.append(Word(key: key, range: range))
    }

    var keys: [String] { words.map(\.key) }

    /// Original text covered by words[from..<to].
    func original(_ span: Range<Int>) -> String {
        guard !span.isEmpty, span.lowerBound >= 0, span.upperBound <= words.count else { return "" }
        let raw = String(text[words[span.lowerBound].range.lowerBound..<words[span.upperBound - 1].range.upperBound])
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:!?"))
    }

    func slice(_ span: Range<Int>) -> Utterance {
        Utterance(text: text, words: Array(words[span]))
    }
}

/// Spoken numbers: "50", "50%", "fifty", "seventy five percent", "a hundred", "half".
enum NumberWords {
    private static let small: [String: Int] = [
        "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
        "a": 1, "an": 1, "won": 1, "to": 2, "too": 2, "for": 4, "ate": 8,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60,
        "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let whole: [String: Int] = [
        "half": 50, "halfway": 50, "max": 100, "maximum": 100, "full": 100, "all": 100,
        "quarter": 25, "minimum": 0, "nothing": 0, "none": 0,
    ]
    private static let noise: Set<String> = ["and", "percent", "per", "cent", "%", "the", "way", "of", "it", "level"]

    static func parse(_ keys: [String]) -> Int? {
        var words: [String] = []
        for k in keys {
            var w = k
            if w.hasSuffix("%") { w.removeLast() }
            for part in w.split(separator: "-") where !part.isEmpty { words.append(String(part)) }
        }
        let meaningful = words.filter { !noise.contains($0) }
        guard !meaningful.isEmpty else { return nil }
        if meaningful.count == 1 {
            if let n = Int(meaningful[0]) { return n }
            if let n = whole[meaningful[0]] { return n }
        }
        // Words like "to"/"for"/"a" only count as numbers next to real number words.
        let lenient: Set<String> = ["a", "an", "won", "to", "too", "for", "ate"]
        if meaningful.allSatisfy({ lenient.contains($0) }) { return nil }

        var total = 0, current = 0, sawAny = false
        for w in meaningful {
            if let n = Int(w) { current += n; sawAny = true }
            else if let n = small[w] { current += n; sawAny = true }
            else if let n = tens[w] { current += n; sawAny = true }
            else if w == "hundred" { current = max(current, 1) * 100; sawAny = true }
            else if w == "thousand" { total += max(current, 1) * 1000; current = 0; sawAny = true }
            else { return nil }
        }
        return sawAny ? total + current : nil
    }

    /// "first" → 1, "second" → 2 ... "last" → -1.
    static func ordinal(_ key: String) -> Int? {
        let table: [String: Int] = [
            "first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4,
            "fifth": 5, "5th": 5, "sixth": 6, "6th": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
            "last": -1,
        ]
        return table[key]
    }
}
