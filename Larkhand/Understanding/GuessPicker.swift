import Foundation

/// Speech recognition offers several guesses for what you said. The first is usually right,
/// but made-up names ("PhotoZoo") often only appear correctly further down the list.
/// This picks the guess that makes the most sense to Larkhand: one it understands, whose app names
/// are really installed.
@MainActor
enum GuessPicker {
    static func pick(_ guesses: [String], interpreter: Interpreter, apps: AppCatalog) -> String {
        guard let first = guesses.first else { return "" }
        guard guesses.count > 1 else { return first }
        var best = (text: first, score: score(first, interpreter, apps) + 0.5)   // a small edge for the top guess
        for g in guesses.dropFirst() {
            let s = score(g, interpreter, apps)
            if s > best.score { best = (g, s) }
        }
        return best.text
    }

    static func score(_ text: String, _ interpreter: Interpreter, _ apps: AppCatalog) -> Double {
        guard case .steps(let steps) = interpreter.understand(text) else { return 0 }
        var s = 2.0
        for step in steps {
            // A named app that exists on this Mac is strong evidence the guess is right.
            if let name = step.slots.text("app") { s += apps.find(name) != nil ? 2 : -1 }
            if let name = step.slots.text("folder") { s += Files.wellKnown(name) != nil ? 1 : 0 }
        }
        return s
    }
}
