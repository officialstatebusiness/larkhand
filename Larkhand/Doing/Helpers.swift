import AppKit

// MARK: - Spoken amounts

enum Amount {
    /// "5", "5.5", "five", "five point five", "two and a half", "a half", "a dozen".
    static func parse(_ keys: [String]) -> Double? {
        let words = keys.filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        if words.count == 1, let d = Double(words[0].replacingOccurrences(of: ",", with: "")) { return d }
        if words == ["a", "half"] || words == ["half"] { return 0.5 }
        if words == ["a", "dozen"] || words == ["dozen"] { return 12 }
        if let and = words.firstIndex(of: "and"), Array(words[(and + 1)...]) == ["a", "half"],
           let whole = parse(Array(words[..<and])) { return whole + 0.5 }
        if let point = words.firstIndex(of: "point") {
            guard let whole = parse(Array(words[..<point])) ?? (point == 0 ? 0 : nil) else { return nil }
            var digits = ""
            for w in words[(point + 1)...] {
                if let n = NumberWords.parse([w]), n < 10 { digits += String(n) } else if Int(w) != nil { digits += w } else { return nil }
            }
            return Double("\(Int(whole)).\(digits)")
        }
        return NumberWords.parse(words).map(Double.init)
    }

    /// Splits "5.5 miles" / "five point five miles" into (5.5, "miles"): the longest number prefix wins.
    static func split(_ keys: [String]) -> (Double, [String])? {
        guard !keys.isEmpty else { return nil }
        for cut in stride(from: keys.count - 1, through: 1, by: -1) {
            if let n = parse(Array(keys[..<cut])) { return (n, Array(keys[cut...])) }
        }
        // "5mi", "10kg"
        if let first = keys.first, let r = first.range(of: #"^[0-9.]+"#, options: .regularExpression), let n = Double(first[r]) {
            let unit = String(first[r.upperBound...])
            return (n, (unit.isEmpty ? [] : [unit]) + keys.dropFirst())
        }
        return nil
    }

    static func format(_ x: Double) -> String {
        if x.isNaN || x.isInfinite { return "not a number" }
        if abs(x - x.rounded()) < 1e-9 && abs(x) < 1e15 {
            return Int(x.rounded()).formatted()
        }
        if abs(x) >= 1 { return x.formatted(.number.precision(.fractionLength(0...2))) }
        return x.formatted(.number.precision(.significantDigits(1...3)))
    }
}

// MARK: - Calculator

/// A small spoken-arithmetic evaluator: "12 times 7", "15 percent of 80", "square root of 2",
/// "(3 plus 4) times 2" is not spoken, so precedence is the usual: powers, then × ÷, then + −.
enum Calculator {
    enum Token: Equatable { case number(Double), op(Character), sqrt, negate }

    static func tokens(_ keys: [String]) -> [Token]? {
        var out: [Token] = []
        var numberWords: [String] = []
        func flush() -> Bool {
            guard !numberWords.isEmpty else { return true }
            guard let n = Amount.parse(numberWords) else { return false }
            out.append(.number(n)); numberWords = []
            return true
        }
        var i = 0
        let k = keys
        while i < k.count {
            let w = k[i]
            let next = i + 1 < k.count ? k[i + 1] : ""
            var op: Token?
            var skip = 1
            switch w {
            case "plus", "+", "add", "added": op = .op("+"); if next == "to" { skip = 2 }
            case "minus", "-", "less", "subtract": op = .op("-")
            case "times", "x", "×", "*", "multiplied": op = .op("*"); if next == "by" { skip = 2 }
            case "divided", "over", "/", "÷": op = .op("/"); if next == "by" { skip = 2 }
            case "percent", "%":
                if next == "of" { op = .op("%"); skip = 2 }
                else { guard flush() else { return nil }; out.append(.number(0.01)); out.append(.op("*")); i += 1; continue }
            case "squared": op = .op("^"); guard flush() else { return nil }; out.append(op!); out.append(.number(2)); i += 1; continue
            case "cubed": guard flush() else { return nil }; out.append(.op("^")); out.append(.number(3)); i += 1; continue
            case "power", "to": // "to the power of"
                if w == "to", next != "the" { numberWords.append(w); i += 1; continue }
                op = .op("^")
                var j = i + 1
                while j < k.count, ["the", "power", "of"].contains(k[j]) { j += 1 }
                skip = j - i
            case "square": if next == "root" { op = .sqrt; skip = (i + 2 < k.count && k[i + 2] == "of") ? 3 : 2 }
            case "root": op = .sqrt; if next == "of" { skip = 2 }
            case "negative": op = .negate
            case "what", "what's", "is", "equals", "equal", "the", "calculate", "compute", "how", "much", "?": i += 1; continue
            default: break
            }
            if let op {
                guard flush() else { return nil }
                out.append(op)
                i += skip
            } else {
                numberWords.append(w)
                i += 1
            }
        }
        guard flush() else { return nil }
        return out.contains(where: { if case .number = $0 { return true } else { return false } }) ? out : nil
    }

    static func evaluate(_ keys: [String]) -> Double? {
        guard let t = tokens(keys) else { return nil }
        var pos = 0
        func peek() -> Token? { pos < t.count ? t[pos] : nil }
        func primary() -> Double? {
            guard let tok = peek() else { return nil }
            pos += 1
            switch tok {
            case .number(let n): return n
            case .sqrt: return primary().map { $0.squareRoot() }
            case .negate, .op("-"): return primary().map { -$0 }
            default: return nil
            }
        }
        func power() -> Double? {
            guard var base = primary() else { return nil }
            while peek() == .op("^") { pos += 1; guard let e = primary() else { return nil }; base = Foundation.pow(base, e) }
            return base
        }
        func product() -> Double? {
            guard var v = power() else { return nil }
            while let tok = peek(), case .op(let c) = tok, "*/%".contains(c) {
                pos += 1
                guard let r = power() else { return nil }
                switch c {
                case "*": v *= r
                case "/": v = r == 0 ? .nan : v / r
                default: v = v / 100 * r
                }
            }
            return v
        }
        func sum() -> Double? {
            guard var v = product() else { return nil }
            while let tok = peek(), case .op(let c) = tok, "+-".contains(c) {
                pos += 1
                guard let r = product() else { return nil }
                v = c == "+" ? v + r : v - r
            }
            return v
        }
        guard let result = sum(), pos == t.count else { return nil }
        return result
    }
}

// MARK: - Unit conversion

enum Units {
    private static let table: [String: Dimension] = {
        var t: [String: Dimension] = [:]
        func add(_ names: [String], _ unit: Dimension) { for n in names { t[n] = unit } }
        add(["meter", "meters", "metre", "metres", "m"], UnitLength.meters)
        add(["kilometer", "kilometers", "kilometre", "kilometres", "km", "kms", "k"], UnitLength.kilometers)
        add(["centimeter", "centimeters", "centimetre", "centimetres", "cm"], UnitLength.centimeters)
        add(["millimeter", "millimeters", "millimetre", "millimetres", "mm"], UnitLength.millimeters)
        add(["mile", "miles", "mi"], UnitLength.miles)
        add(["yard", "yards", "yd"], UnitLength.yards)
        add(["foot", "feet", "ft"], UnitLength.feet)
        add(["inch", "inches", "in"], UnitLength.inches)
        add(["gram", "grams", "g"], UnitMass.grams)
        add(["kilogram", "kilograms", "kilo", "kilos", "kg", "kgs"], UnitMass.kilograms)
        add(["pound", "pounds", "lb", "lbs"], UnitMass.pounds)
        add(["ounce", "ounces", "oz"], UnitMass.ounces)
        add(["stone", "stones"], UnitMass.stones)
        add(["celsius", "centigrade", "c"], UnitTemperature.celsius)
        add(["fahrenheit", "f"], UnitTemperature.fahrenheit)
        add(["kelvin"], UnitTemperature.kelvin)
        add(["liter", "liters", "litre", "litres", "l"], UnitVolume.liters)
        add(["milliliter", "milliliters", "millilitre", "millilitres", "ml"], UnitVolume.milliliters)
        add(["gallon", "gallons", "gal"], UnitVolume.gallons)
        add(["quart", "quarts"], UnitVolume.quarts)
        add(["pint", "pints"], UnitVolume.pints)
        add(["cup", "cups"], UnitVolume.cups)
        add(["fluid ounce", "fluid ounces", "fl oz"], UnitVolume.fluidOunces)
        add(["tablespoon", "tablespoons", "tbsp"], UnitVolume.tablespoons)
        add(["teaspoon", "teaspoons", "tsp"], UnitVolume.teaspoons)
        add(["mph", "miles per hour", "mile per hour"], UnitSpeed.milesPerHour)
        add(["kph", "km per hour", "kmh", "km/h", "kilometers per hour", "kilometres per hour", "kilometer per hour"], UnitSpeed.kilometersPerHour)
        add(["meters per second", "metres per second", "m/s"], UnitSpeed.metersPerSecond)
        add(["knot", "knots"], UnitSpeed.knots)
        add(["second", "seconds", "sec", "secs"], UnitDuration.seconds)
        add(["minute", "minutes", "min", "mins"], UnitDuration.minutes)
        add(["hour", "hours", "hr", "hrs"], UnitDuration.hours)
        add(["square meter", "square meters", "square metre", "square metres"], UnitArea.squareMeters)
        add(["square foot", "square feet"], UnitArea.squareFeet)
        add(["acre", "acres"], UnitArea.acres)
        add(["hectare", "hectares"], UnitArea.hectares)
        return t
    }()

    static func unit(_ words: [String]) -> Dimension? {
        var w = words.filter { !["degree", "degrees", "a", "an", "the"].contains($0) }
        if w.first == "per" { w.removeFirst() }
        return table[w.joined(separator: " ")]
    }

    static func convert(_ amount: Double, from: Dimension, to: Dimension) -> Double? {
        guard type(of: from) == type(of: to) else { return nil }
        return Measurement(value: amount, unit: from).converted(to: to).value
    }

    static func name(_ words: [String]) -> String { words.filter { !["degree", "degrees"].contains($0) }.joined(separator: " ") }
}

// MARK: - Durations and timers

enum Duration {
    /// "5 minutes", "an hour and a half", "1 hour 30 minutes", "90 seconds", "half an hour" → seconds.
    static func seconds(_ keys: [String]) -> TimeInterval? {
        let k = keys.filter { !["and", "for", "the"].contains($0) }
        if k == ["half", "an", "hour"] || k == ["half", "hour"] { return 1800 }
        if k == ["quarter", "of", "an", "hour"] || k == ["quarter", "hour"] || k == ["a", "quarter", "of", "an", "hour"] { return 900 }
        let units: [String: Double] = ["second": 1, "seconds": 1, "sec": 1, "secs": 1, "minute": 60, "minutes": 60, "min": 60,
                                       "mins": 60, "hour": 3600, "hours": 3600, "hr": 3600, "hrs": 3600]
        var total = 0.0
        var pending: [String] = []
        var sawUnit = false
        for w in k {
            if let u = units[w] {
                guard let n = pending.isEmpty ? 1 : Amount.parse(pending) else { return nil }
                total += n * u
                pending = []
                sawUnit = true
            } else if w == "half", sawUnit, pending.isEmpty, let last = lastUnit(k) {
                total += 0.5 * last
            } else if (w == "a" || w == "an") && pending.isEmpty {
                continue
            } else {
                pending.append(w)
            }
        }
        return sawUnit && total > 0 && pending.isEmpty ? total : nil
    }

    private static func lastUnit(_ k: [String]) -> Double? {
        for w in k.reversed() {
            if w.hasPrefix("hour") { return 3600 }
            if w.hasPrefix("min") { return 60 }
        }
        return nil
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour\(h == 1 ? "" : "s")") }
        if m > 0 { parts.append("\(m) minute\(m == 1 ? "" : "s")") }
        if sec > 0 && h == 0 { parts.append("\(sec) second\(sec == 1 ? "" : "s")") }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " and ")
    }
}

/// Timers and reminders kept inside Larkhand (no extra permission needed). They live while Larkhand runs.
@MainActor
final class TimerCenter {
    static let shared = TimerCenter()

    struct Item: Identifiable {
        let id = UUID()
        let label: String
        let due: Date
        let isReminder: Bool
    }

    private(set) var items: [Item] = []
    private var work: [UUID: DispatchWorkItem] = [:]
    /// Called when a timer finishes, with the line to show and say.
    var onFire: ((String) -> Void)?
    /// The list of running timers changed.
    var onChange: (() -> Void)?

    @discardableResult
    func add(after seconds: TimeInterval, label: String, reminder: Bool) -> Item {
        let item = Item(label: label, due: Date().addingTimeInterval(seconds), isReminder: reminder)
        items.append(item)
        let w = DispatchWorkItem { [weak self] in self?.fire(item.id) }
        work[item.id] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
        onChange?()
        return item
    }

    private func fire(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: i)
        work[id] = nil
        onChange?()
        NSSound(named: NSSound.Name("Glass"))?.play()
        onFire?(item.isReminder ? "Reminder: \(item.label)." : "\(item.label) is done.")
    }

    func cancelAll() -> Int {
        let n = items.count
        work.values.forEach { $0.cancel() }
        work.removeAll()
        items.removeAll()
        onChange?()
        return n
    }

    func summary() -> String {
        guard !items.isEmpty else { return "No timers or reminders are running." }
        return items.sorted { $0.due < $1.due }.map { item in
            "\(item.isReminder ? "Reminder “\(item.label)”" : item.label.prefix(1).uppercased() + item.label.dropFirst()) has \(Duration.spoken(item.due.timeIntervalSinceNow)) left"
        }.joined(separator: ". ") + "."
    }
}
