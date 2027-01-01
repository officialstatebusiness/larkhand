import Foundation
import Carbon.HIToolbox

/// How often Larkhand stops to ask before doing something.
/// There is deliberately no "never ask" level: deleting, sending, buying and
/// system-changing actions always ask, whatever is picked here.
enum ConfirmLevel: String, CaseIterable, Identifiable {
    case standard
    case careful
    case everything

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Risky actions only"
        case .careful: return "Anything that changes something"
        case .everything: return "Every action"
        }
    }

    var detail: String {
        switch self {
        case .standard:
            return "Asks before deleting, sending, buying, quitting by force, or changing system state (sleep, restart, appearance)."
        case .careful:
            return "Also asks before typing, clicking, pressing keys, closing windows and quitting apps."
        case .everything:
            return "Asks before every single action, even opening an app."
        }
    }

    /// Whether an action of this risk needs a yes at this level.
    func asks(about risk: Risk) -> Bool {
        switch self {
        case .standard: return risk >= .risky
        case .careful: return risk >= .changes
        case .everything: return true
        }
    }
}

/// The keyboard shortcut held down to talk. A short list of presets keeps it simple
/// and avoids clashing with the shortcuts macOS itself reserves.
enum TalkShortcut: String, CaseIterable, Identifiable {
    case optionSpace
    case controlOptionSpace
    case commandShiftSpace
    case controlOptionK

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .controlOptionSpace: return "⌃⌥ Space"
        case .commandShiftSpace: return "⇧⌘ Space"
        case .controlOptionK: return "⌃⌥ K"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .controlOptionK: return UInt32(kVK_ANSI_K)
        default: return UInt32(kVK_Space)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(controlKey | optionKey)
        case .commandShiftSpace: return UInt32(cmdKey | shiftKey)
        case .controlOptionK: return UInt32(controlKey | optionKey)
        }
    }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo, google, bing, ecosia, startpage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duckDuckGo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        }
    }

    func url(for query: String) -> URL? {
        let base: String
        switch self {
        case .duckDuckGo: base = "https://duckduckgo.com/"
        case .google: base = "https://www.google.com/search"
        case .bing: base = "https://www.bing.com/search"
        case .ecosia: base = "https://www.ecosia.org/search"
        case .startpage: base = "https://www.startpage.com/do/search"
        }
        var parts = URLComponents(string: base)
        parts?.queryItems = [URLQueryItem(name: "q", value: query)]
        return parts?.url
    }
}

/// Every user preference, saved in UserDefaults the moment it changes.
final class Settings: ObservableObject {
    static let shared = Settings()

    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        talkShortcut = TalkShortcut(rawValue: store.string(forKey: Key.talkShortcut) ?? "") ?? .optionSpace
        wakeWordEnabled = store.object(forKey: Key.wakeWordEnabled) as? Bool ?? true
        requireHey = store.object(forKey: Key.requireHey) as? Bool ?? false
        wakeSensitivity = store.object(forKey: Key.wakeSensitivity) as? Double ?? 0.55
        endOfSpeechPause = store.object(forKey: Key.endOfSpeechPause) as? Double ?? 1.1
        speakReplies = store.object(forKey: Key.speakReplies) as? Bool ?? true
        onDeviceOnly = store.object(forKey: Key.onDeviceOnly) as? Bool ?? true
        confirmLevel = ConfirmLevel(rawValue: store.string(forKey: Key.confirmLevel) ?? "") ?? .standard
        spokenConfirm = store.object(forKey: Key.spokenConfirm) as? Bool ?? true
        allowInternetFetch = store.object(forKey: Key.allowInternetFetch) as? Bool ?? false
        searchEngine = SearchEngine(rawValue: store.string(forKey: Key.searchEngine) ?? "") ?? .duckDuckGo
        dictationPunctuation = store.object(forKey: Key.dictationPunctuation) as? Bool ?? true
        keepHistory = store.object(forKey: Key.keepHistory) as? Bool ?? true
        playSounds = store.object(forKey: Key.playSounds) as? Bool ?? true
        homePlace = store.string(forKey: Key.homePlace) ?? ""
        useAppleIntelligence = store.object(forKey: Key.useAppleIntelligence) as? Bool ?? true
        followUp = store.object(forKey: "followUp") as? Bool ?? true
        aiAnswersQuestions = store.object(forKey: Key.aiAnswersQuestions) as? Bool ?? true
    }

    @Published var talkShortcut: TalkShortcut { didSet { store.set(talkShortcut.rawValue, forKey: Key.talkShortcut) } }
    @Published var wakeWordEnabled: Bool { didSet { store.set(wakeWordEnabled, forKey: Key.wakeWordEnabled) } }
    /// Only react to "Hey Larkhand", not to "Larkhand" on its own (fewer false starts).
    @Published var requireHey: Bool { didSet { store.set(requireHey, forKey: Key.requireHey) } }
    /// 0 = only a clear "Larkhand" wakes it, 1 = close-sounding words also wake it.
    @Published var wakeSensitivity: Double { didSet { store.set(wakeSensitivity, forKey: Key.wakeSensitivity) } }
    /// Seconds of quiet that mean "I've finished speaking".
    @Published var endOfSpeechPause: Double { didSet { store.set(endOfSpeechPause, forKey: Key.endOfSpeechPause) } }
    @Published var speakReplies: Bool { didSet { store.set(speakReplies, forKey: Key.speakReplies) } }
    /// Keep speech recognition on this Mac (no audio leaves the computer).
    @Published var onDeviceOnly: Bool { didSet { store.set(onDeviceOnly, forKey: Key.onDeviceOnly) } }
    @Published var confirmLevel: ConfirmLevel { didSet { store.set(confirmLevel.rawValue, forKey: Key.confirmLevel) } }
    /// Listen for a spoken "yes" / "no" while a confirmation is showing.
    @Published var spokenConfirm: Bool { didSet { store.set(spokenConfirm, forKey: Key.spokenConfirm) } }
    /// Fetching data from the internet (weather, page summaries) without asking each time.
    @Published var allowInternetFetch: Bool { didSet { store.set(allowInternetFetch, forKey: Key.allowInternetFetch) } }
    @Published var searchEngine: SearchEngine { didSet { store.set(searchEngine.rawValue, forKey: Key.searchEngine) } }
    /// Turn "comma", "period", "new line" into punctuation when typing.
    @Published var dictationPunctuation: Bool { didSet { store.set(dictationPunctuation, forKey: Key.dictationPunctuation) } }
    @Published var keepHistory: Bool { didSet { store.set(keepHistory, forKey: Key.keepHistory) } }
    @Published var playSounds: Bool { didSet { store.set(playSounds, forKey: Key.playSounds) } }
    /// Default place for "what's the weather" with no place named.
    @Published var homePlace: String { didSet { store.set(homePlace, forKey: Key.homePlace) } }
    /// Let Apple's on-device model help understand requests Larkhand's own rules miss.
    @Published var useAppleIntelligence: Bool { didSet { store.set(useAppleIntelligence, forKey: Key.useAppleIntelligence) } }
    /// Answer general questions with Apple Intelligence when no command fits.
    @Published var aiAnswersQuestions: Bool { didSet { store.set(aiAnswersQuestions, forKey: Key.aiAnswersQuestions) } }

    /// After a command works, listen a few seconds more without needing the name.
    @Published var followUp: Bool { didSet { store.set(followUp, forKey: "followUp") } }

    /// Fuzzy-match threshold derived from the sensitivity slider.
    var wakeThreshold: Double { 0.95 - wakeSensitivity * 0.25 }

    private enum Key {
        static let talkShortcut = "talkShortcut"
        static let wakeWordEnabled = "wakeWordEnabled"
        static let requireHey = "requireHey"
        static let wakeSensitivity = "wakeSensitivity"
        static let endOfSpeechPause = "endOfSpeechPause"
        static let speakReplies = "speakReplies"
        static let onDeviceOnly = "onDeviceOnly"
        static let confirmLevel = "confirmLevel"
        static let spokenConfirm = "spokenConfirm"
        static let allowInternetFetch = "allowInternetFetch"
        static let searchEngine = "searchEngine"
        static let dictationPunctuation = "dictationPunctuation"
        static let keepHistory = "keepHistory"
        static let playSounds = "playSounds"
        static let homePlace = "homePlace"
        static let useAppleIntelligence = "useAppleIntelligence"
        static let aiAnswersQuestions = "aiAnswersQuestions"
    }
}
