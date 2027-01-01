import AppKit
import Carbon.HIToolbox
import ApplicationServices

/// A key plus modifiers, e.g. ⌘C or ⇧⌘T.
struct KeyCombo: Equatable {
    var key: CGKeyCode
    var flags: CGEventFlags = []
    var spoken: String

    private static let modifierWords: [String: CGEventFlags] = [
        "command": .maskCommand, "cmd": .maskCommand, "commands": .maskCommand, "apple": .maskCommand,
        "control": .maskControl, "ctrl": .maskControl, "option": .maskAlternate, "alt": .maskAlternate,
        "shift": .maskShift, "function": .maskSecondaryFn, "fn": .maskSecondaryFn,
    ]

    private static let named: [String: Int] = [
        "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "spacebar": kVK_Space,
        "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete,
        "forward delete": kVK_ForwardDelete, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow,
        "right": kVK_RightArrow, "up arrow": kVK_UpArrow, "down arrow": kVK_DownArrow, "left arrow": kVK_LeftArrow,
        "right arrow": kVK_RightArrow, "home": kVK_Home, "end": kVK_End, "page up": kVK_PageUp, "page down": kVK_PageDown,
        "comma": kVK_ANSI_Comma, "period": kVK_ANSI_Period, "dot": kVK_ANSI_Period, "slash": kVK_ANSI_Slash,
        "minus": kVK_ANSI_Minus, "plus": kVK_ANSI_Equal, "equals": kVK_ANSI_Equal, "equal": kVK_ANSI_Equal,
        "semicolon": kVK_ANSI_Semicolon, "quote": kVK_ANSI_Quote, "backslash": kVK_ANSI_Backslash,
        "left bracket": kVK_ANSI_LeftBracket, "right bracket": kVK_ANSI_RightBracket, "grave": kVK_ANSI_Grave,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7,
        "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]

    private static let letters: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    ]

    /// Spoken letter names the recognizer produces ("see" for C, "why" for Y).
    private static let letterNames: [String: Character] = [
        "ay": "a", "bee": "b", "be": "b", "see": "c", "sea": "c", "dee": "d", "e": "e", "eff": "f", "gee": "g",
        "aitch": "h", "eye": "i", "jay": "j", "kay": "k", "el": "l", "em": "m", "en": "n", "oh": "o", "pee": "p",
        "queue": "q", "cue": "q", "are": "r", "ess": "s", "tea": "t", "tee": "t", "you": "u", "vee": "v",
        "double you": "w", "ex": "x", "why": "y", "zed": "z", "zee": "z",
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "nine": "9",
    ]

    /// Reads "command shift t", "control option delete", "f5", "escape".
    static func parse(_ spoken: String) -> KeyCombo? {
        var words = Wording.simplify(spoken).replacingOccurrences(of: "+", with: " ").split(separator: " ").map(String.init)
        words.removeAll { ["key", "the", "button", "plus", "and"].contains($0) }
        var flags: CGEventFlags = []
        while let first = words.first, let f = modifierWords[first] {
            flags.insert(f)
            words.removeFirst()
        }
        let rest = words.joined(separator: " ")
        guard !rest.isEmpty else { return nil }
        let code: Int?
        if let n = named[rest] { code = n }
        else if rest.count == 1, let c = rest.first, let n = letters[c] { code = n }
        else if let c = letterNames[rest], let n = letters[c] { code = n }
        else { code = nil }
        guard let k = code else { return nil }
        return KeyCombo(key: CGKeyCode(k), flags: flags, spoken: spoken)
    }

    static func make(_ key: Int, _ flags: CGEventFlags, _ spoken: String) -> KeyCombo {
        KeyCombo(key: CGKeyCode(key), flags: flags, spoken: spoken)
    }
}

/// Sends keystrokes and text to whatever app is in front.
@MainActor
enum Keyboard {
    /// True when the focused control is a password field, or macOS secure input is on.
    static func passwordFieldFocused() -> Bool {
        if IsSecureEventInputEnabled() { return true }
        let focused = AXNode.systemWide.focusedElement
        return focused?.subrole == "AXSecureTextField"
    }

    static func ensureCanPost() throws {
        if !CGPreflightPostEventAccess() {
            CGRequestPostEventAccess()
            throw LarkhandError.needsPermission(.accessibility,
                "I need Accessibility permission to type and press keys. Turn on Larkhand in System Settings › Privacy & Security › Accessibility.")
        }
    }

    static func press(_ combo: KeyCombo) throws {
        try ensureCanPost()
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: combo.key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: combo.key, keyDown: false) else {
            throw LarkhandError.cannotDo("macOS didn't accept the key press.")
        }
        // A real arrow key carries these two marks; without them macOS ignores Control-arrow (desktop switching).
        var flags = combo.flags
        if [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(Int(combo.key)) {
            flags.formUnion([.maskSecondaryFn, .maskNumericPad])
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    /// Types text as if from the keyboard. Refuses password fields. Stops between chunks if cancelled.
    static func type(_ text: String) async throws {
        try ensureCanPost()
        if passwordFieldFocused() {
            throw LarkhandError.cannotDo("A password field is active. For your safety I never type into password fields.")
        }
        let source = CGEventSource(stateID: .hidSystemState)
        // Lines are typed separately so the line breaks become real Return presses.
        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            var units = Array(line.utf16)
            while !units.isEmpty {
                try Task.checkCancellation()
                let chunk = Array(units.prefix(18))
                units.removeFirst(chunk.count)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { continue }
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                try await Task.sleep(nanoseconds: 14_000_000)
            }
            if index < lines.count - 1 {
                try press(KeyCombo.make(kVK_Return, [], "return"))
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    /// Spoken punctuation → characters: "hello comma how are you question mark".
    static func applyDictationPunctuation(_ s: String) -> String {
        let marks: [(String, String)] = [
            ("new paragraph", "\n\n"), ("new line", "\n"), ("next line", "\n"),
            ("question mark", "?"), ("exclamation mark", "!"), ("exclamation point", "!"),
            ("full stop", "."), ("period", "."), ("comma", ","), ("colon", ":"), ("semicolon", ";"),
            ("open quote", "\u{201C}"), ("close quote", "\u{201D}"), ("open bracket", "("), ("close bracket", ")"),
            ("dash", " –"), ("hyphen", "-"), ("at sign", "@"), ("ampersand", "&"),
        ]
        var out = s
        for (word, mark) in marks {
            out = out.replacingOccurrences(of: "\\s*\\b\(word)\\b", with: mark, options: [.regularExpression, .caseInsensitive])
        }
        // Capitalise after sentence ends and line breaks.
        var result = ""
        var capitalise = false
        for ch in out {
            if capitalise, ch.isLetter { result += ch.uppercased(); capitalise = false; continue }
            if ch == "." || ch == "?" || ch == "!" || ch == "\n" { capitalise = true }
            else if !ch.isWhitespace && !ch.isPunctuation { capitalise = false }
            result.append(ch)
        }
        // A space after a line break would indent the next line.
        return result.replacingOccurrences(of: "\n ", with: "\n")
    }

    /// Hardware media/brightness keys, sent the same way the keyboard's top row sends them.
    enum SystemKey: Int32 {
        case brightnessUp = 2      // NX_KEYTYPE_BRIGHTNESS_UP
        case brightnessDown = 3    // NX_KEYTYPE_BRIGHTNESS_DOWN
        case playPause = 16        // NX_KEYTYPE_PLAY
        case next = 17             // NX_KEYTYPE_NEXT
        case previous = 18         // NX_KEYTYPE_PREVIOUS
    }

    static func tap(_ key: SystemKey) throws {
        try ensureCanPost()
        for down in [true, false] {
            let state: Int = down ? 0xA : 0xB
            let data1 = (Int(key.rawValue) << 16) | (state << 8)
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil,
                                           subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
            usleep(8_000)
        }
    }
}
