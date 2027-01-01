import Foundation

/// Optional extras. Every switch here is OFF unless you turn it on; with all of them off Larkhand behaves
/// exactly as it did before they were added.
final class Extras: ObservableObject {
    static let shared = Extras()

    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        pauseWordOn = store.bool(forKey: "extra.pauseWordOn")
        pauseWord = store.string(forKey: "extra.pauseWord") ?? "blackout"
        micBadge = store.bool(forKey: "extra.micBadge")
        dictation = store.bool(forKey: "extra.dictation")
        tiltScroll = store.bool(forKey: "extra.tiltScroll")
        localAsk = store.bool(forKey: "extra.localAsk")
        localPick = store.bool(forKey: "extra.localPick")
        perAppGestures = store.bool(forKey: "extra.perAppGestures")
        raiseToStart = store.bool(forKey: "extra.raiseToStart")
        pinchDrag = store.bool(forKey: "extra.pinchDrag")
        finePointer = store.bool(forKey: "extra.finePointer")
        edgeScroll = store.bool(forKey: "extra.edgeScroll")
        easyPinch = store.bool(forKey: "extra.easyPinch")
        presentWords = store.bool(forKey: "extra.presentWords")
        findPointer = store.bool(forKey: "extra.findPointer")
        saveSelection = store.bool(forKey: "extra.saveSelection")
        whatsOn = store.bool(forKey: "extra.whatsOn")
        howDoI = store.bool(forKey: "extra.howDoI")
        clickMagnet = store.bool(forKey: "extra.clickMagnet")
        mouthClick = store.bool(forKey: "extra.mouthClick")
        handShapes = store.bool(forKey: "extra.handShapes")
        headPicksScreen = store.bool(forKey: "extra.headPicksScreen")
        eyePointing = store.bool(forKey: "extra.eyePointing")
        lookAwayRests = store.bool(forKey: "extra.lookAwayRests")
        deskSwipe = store.bool(forKey: "extra.deskSwipe")
        swipePractice = store.bool(forKey: "extra.swipePractice")
        learnedFlicks = store.bool(forKey: "extra.learnedFlicks")
        handZoom = store.bool(forKey: "extra.handZoom")
        appGestures = store.dictionary(forKey: "extra.appGestures") as? [String: [String: String]] ?? [:]
        quietNight = store.bool(forKey: "extra.quietNight")
        quietFrom = store.object(forKey: "extra.quietFrom") as? Int ?? 22
        quietUntil = store.object(forKey: "extra.quietUntil") as? Int ?? 7
        howTo = store.bool(forKey: "extra.howTo")
        clearLogsVoice = store.bool(forKey: "extra.clearLogsVoice")
        sayAgain = store.bool(forKey: "extra.sayAgain")
        whatHeard = store.bool(forKey: "extra.whatHeard")
        timerCard = store.bool(forKey: "extra.timerCard")
        undoWord = store.bool(forKey: "extra.undoWord")
        voiceNotes = store.bool(forKey: "extra.voiceNotes")
        noteFolderPath = store.string(forKey: "extra.noteFolder") ?? ""
        layouts = store.bool(forKey: "extra.layouts")
        mediaGesture = store.bool(forKey: "extra.mediaGesture")
        lists = store.bool(forKey: "extra.lists")
        whereWasI = store.bool(forKey: "extra.whereWasI")
        wordCount = store.bool(forKey: "extra.wordCount")
        sumCard = store.bool(forKey: "extra.sumCard")
        curtain = store.bool(forKey: "extra.curtain")
        nudge = store.bool(forKey: "extra.nudge")
        nudgeMinutes = store.object(forKey: "extra.nudgeMinutes") as? Int ?? 30
        if let data = store.data(forKey: "extra.layout"), let saved = try? JSONDecoder().decode([SavedWindow].self, from: data) {
            layout = saved
        }
    }

    @Published var timerCard: Bool { didSet { store.set(timerCard, forKey: "extra.timerCard") } }
    @Published var undoWord: Bool { didSet { store.set(undoWord, forKey: "extra.undoWord") } }
    @Published var voiceNotes: Bool { didSet { store.set(voiceNotes, forKey: "extra.voiceNotes") } }
    @Published var noteFolderPath: String { didSet { store.set(noteFolderPath, forKey: "extra.noteFolder") } }
    @Published var layouts: Bool { didSet { store.set(layouts, forKey: "extra.layouts") } }
    @Published var mediaGesture: Bool { didSet { store.set(mediaGesture, forKey: "extra.mediaGesture") } }
    @Published var raiseToStart: Bool { didSet { store.set(raiseToStart, forKey: "extra.raiseToStart") } }
    @Published var pinchDrag: Bool { didSet { store.set(pinchDrag, forKey: "extra.pinchDrag") } }
    @Published var finePointer: Bool { didSet { store.set(finePointer, forKey: "extra.finePointer") } }
    @Published var edgeScroll: Bool { didSet { store.set(edgeScroll, forKey: "extra.edgeScroll") } }
    @Published var easyPinch: Bool { didSet { store.set(easyPinch, forKey: "extra.easyPinch") } }
    @Published var presentWords: Bool { didSet { store.set(presentWords, forKey: "extra.presentWords") } }
    @Published var findPointer: Bool { didSet { store.set(findPointer, forKey: "extra.findPointer") } }
    @Published var saveSelection: Bool { didSet { store.set(saveSelection, forKey: "extra.saveSelection") } }
    @Published var whatsOn: Bool { didSet { store.set(whatsOn, forKey: "extra.whatsOn") } }
    @Published var howDoI: Bool { didSet { store.set(howDoI, forKey: "extra.howDoI") } }
    @Published var clickMagnet: Bool { didSet { store.set(clickMagnet, forKey: "extra.clickMagnet") } }
    @Published var mouthClick: Bool { didSet { store.set(mouthClick, forKey: "extra.mouthClick") } }
    @Published var handShapes: Bool { didSet { store.set(handShapes, forKey: "extra.handShapes") } }
    @Published var headPicksScreen: Bool { didSet { store.set(headPicksScreen, forKey: "extra.headPicksScreen") } }
    @Published var eyePointing: Bool { didSet { store.set(eyePointing, forKey: "extra.eyePointing") } }
    @Published var swipePractice: Bool { didSet { store.set(swipePractice, forKey: "extra.swipePractice") } }
    @Published var deskSwipe: Bool { didSet { store.set(deskSwipe, forKey: "extra.deskSwipe") } }
    @Published var lookAwayRests: Bool { didSet { store.set(lookAwayRests, forKey: "extra.lookAwayRests") } }
    @Published var learnedFlicks: Bool { didSet { store.set(learnedFlicks, forKey: "extra.learnedFlicks") } }
    @Published var handZoom: Bool { didSet { store.set(handZoom, forKey: "extra.handZoom") } }
    var handSwitches: HandSwitches {
        HandSwitches(clutch: raiseToStart, drag: pinchDrag, precise: finePointer, edges: edgeScroll, easy: easyPinch, mouth: mouthClick, shapes: handShapes, zoom: handZoom, away: eyePointing && lookAwayRests, swipe: deskSwipe)
    }
    @Published var lists: Bool { didSet { store.set(lists, forKey: "extra.lists") } }
    @Published var whereWasI: Bool {
        didSet {
            store.set(whereWasI, forKey: "extra.whereWasI")
            if !whereWasI { store.removeObject(forKey: "extra.lastPlace"); store.removeObject(forKey: "extra.lastPlaceAt") }
        }
    }
    @Published var wordCount: Bool { didSet { store.set(wordCount, forKey: "extra.wordCount") } }
    @Published var sumCard: Bool { didSet { store.set(sumCard, forKey: "extra.sumCard") } }
    @Published var curtain: Bool { didSet { store.set(curtain, forKey: "extra.curtain") } }
    @Published var nudge: Bool { didSet { store.set(nudge, forKey: "extra.nudge") } }
    @Published var nudgeMinutes: Int { didSet { store.set(nudgeMinutes, forKey: "extra.nudgeMinutes") } }

    /// The last document or page Larkhand opened itself; kept only while "where was I" is on.
    var lastPlace: LastPlace.Found? {
        guard let text = store.string(forKey: "extra.lastPlace"), let url = URL(string: text),
              let at = store.object(forKey: "extra.lastPlaceAt") as? Date else { return nil }
        return LastPlace.Found(url: url, date: at)
    }

    func remember(_ url: URL, at date: Date = Date()) {
        guard whereWasI, LastPlace.isDocument(url) else { return }
        store.set(url.absoluteString, forKey: "extra.lastPlace")
        store.set(date, forKey: "extra.lastPlaceAt")
    }

    var layout: [SavedWindow] = [] { didSet { store.set(try? JSONEncoder().encode(layout), forKey: "extra.layout") } }

    /// The chosen folder, if it is still there.
    var noteFolder: URL? {
        var folder: ObjCBool = false
        guard !noteFolderPath.isEmpty, FileManager.default.fileExists(atPath: noteFolderPath, isDirectory: &folder), folder.boolValue else { return nil }
        return URL(fileURLWithPath: noteFolderPath, isDirectory: true)
    }

    @Published var pauseWordOn: Bool { didSet { store.set(pauseWordOn, forKey: "extra.pauseWordOn") } }
    @Published var pauseWord: String { didSet { store.set(pauseWord, forKey: "extra.pauseWord") } }
    @Published var micBadge: Bool { didSet { store.set(micBadge, forKey: "extra.micBadge") } }
    @Published var dictation: Bool { didSet { store.set(dictation, forKey: "extra.dictation") } }
    @Published var tiltScroll: Bool { didSet { store.set(tiltScroll, forKey: "extra.tiltScroll") } }
    @Published var localAsk: Bool { didSet { store.set(localAsk, forKey: "extra.localAsk") } }
    @Published var localPick: Bool { didSet { store.set(localPick, forKey: "extra.localPick") } }
    @Published var perAppGestures: Bool { didSet { store.set(perAppGestures, forKey: "extra.perAppGestures") } }
    /// App identifier → gesture → words. A gesture left empty uses the normal words.
    @Published var appGestures: [String: [String: String]] { didSet { store.set(appGestures, forKey: "extra.appGestures") } }
    @Published var quietNight: Bool { didSet { store.set(quietNight, forKey: "extra.quietNight") } }
    @Published var quietFrom: Int { didSet { store.set(quietFrom, forKey: "extra.quietFrom") } }
    @Published var quietUntil: Int { didSet { store.set(quietUntil, forKey: "extra.quietUntil") } }
    /// Show the short how-to the next time Larkhand opens (once).
    @Published var howTo: Bool {
        didSet {
            store.set(howTo, forKey: "extra.howTo")
            if howTo && !oldValue { howToShown = false }
        }
    }
    @Published var clearLogsVoice: Bool { didSet { store.set(clearLogsVoice, forKey: "extra.clearLogsVoice") } }

    @Published var sayAgain: Bool { didSet { store.set(sayAgain, forKey: "extra.sayAgain") } }
    @Published var whatHeard: Bool { didSet { store.set(whatHeard, forKey: "extra.whatHeard") } }

    var howToShown: Bool {
        get { store.bool(forKey: "extra.howToShown") }
        set { store.set(newValue, forKey: "extra.howToShown") }
    }

    /// The single word that pauses everything, ready for matching; nil when off or unusable.
    var activePauseWord: String? {
        guard pauseWordOn else { return nil }
        let keys = Utterance(pauseWord).keys
        guard keys.count == 1, keys[0].count >= 4, !WakeWord().isName(keys[0]) else { return nil }
        return keys[0]
    }

    func isQuiet(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        quietNight && Extras.inQuietHours(calendar.component(.hour, from: date), from: quietFrom, until: quietUntil)
    }

    /// Hours are 0–23. The range may run over midnight; equal ends mean never.
    static func inQuietHours(_ hour: Int, from: Int, until: Int) -> Bool {
        if from == until { return false }
        return from < until ? (hour >= from && hour < until) : (hour >= from || hour < until)
    }

    /// What a gesture says, given the app in front.
    func gestureWords(_ gesture: String, app: String?, normal: String) -> String {
        guard perAppGestures, let app, let own = appGestures[app]?[gesture]?.trimmingCharacters(in: .whitespaces),
              !own.isEmpty else { return normal }
        return own.lowercased() == "nothing" ? "" : own
    }
}

/// Voice phrases that belong to the extras. They are not in the command list, so that with a switch off the
/// same sentence is understood exactly as before.
enum ExtraIntent: Equatable {
    case pause
    case startDictation
    case stopDictation
    case askLocal(String)
    case clearLogs
    case undo
    case note(String)
    case snap(String)
    case saveLayout
    case restoreLayout
    case listAdd(String, ListKind)
    case listTick(String, ListKind?)
    case listRead(ListKind)
    case removeTicked
    case whereWasI
    case countWords
    case curtain(Bool)
    case sayAgain
    case whatHeard
    case startShow
    case stopShow
    case slide(Bool)
    case findPointer
    case saveSelection
    case whatsOn
    case howDoI(String)

    @MainActor
    static func read(_ text: String, extras: Extras, dictating: Bool = false) -> ExtraIntent? {
        let said = Interpreter.trim(WakeWord(threshold: 0.8).strip(from: Utterance(text)))
        let keys = said.keys
        guard !keys.isEmpty else { return nil }
        if let word = extras.activePauseWord, Utterance(text).keys.contains(word) { return .pause }
        let line = keys.joined(separator: " ")
        if dictating || extras.dictation {
            if ["stop dictation", "stop dictating", "end dictation", "dictation off"].contains(line) { return dictating ? .stopDictation : nil }
            if !dictating, ["start dictation", "start dictating", "dictation mode", "dictation on"].contains(line) { return .startDictation }
        }
        if extras.undoWord, ["that's not what i said", "thats not what i said", "that is not what i said", "not what i said"].contains(line) { return .undo }
        // While dictating, everything else is just words to type.
        if dictating { return nil }
        if extras.presentWords {
            if HandyWords.startShow.contains(line) { return .startShow }
            if HandyWords.stopShow.contains(line) { return .stopShow }
            if HandyWords.nextSlide.contains(line) { return .slide(true) }
            if HandyWords.lastSlide.contains(line) { return .slide(false) }
        }
        if extras.findPointer, HandyWords.findPointer.contains(line) { return .findPointer }
        if extras.saveSelection, HandyWords.saveSelection.contains(line) { return .saveSelection }
        if extras.whatsOn, HandyWords.whatsOn.contains(line) { return .whatsOn }
        if extras.howDoI {
            for lead in HandyWords.howLeads where keys.count > lead.count && Array(keys.prefix(lead.count)) == lead {
                let wanted = said.original(lead.count..<keys.count)
                // Only when there is something to suggest; otherwise the question goes on as before.
                if !HowDoI.find(wanted).isEmpty { return .howDoI(wanted) }
            }
        }
        if extras.sayAgain, ["say that again", "say it again", "what did you say", "repeat that"].contains(line) { return .sayAgain }
        if extras.whatHeard, ["what did you hear", "what did i say", "what did you think i said"].contains(line) { return .whatHeard }
        if extras.clearLogsVoice, ["clear logs", "clear the logs", "clear my logs"].contains(line) { return .clearLogs }
        if extras.curtain {
            if ["privacy curtain", "curtain on", "close the curtain", "cover the screen", "cover the screens", "cover my screen", "cover my screens"].contains(line) { return .curtain(true) }
            if ["uncover", "uncover the screen", "uncover the screens", "uncover my screen", "uncover my screens", "curtain off", "open the curtain", "remove the curtain"].contains(line) { return .curtain(false) }
        }
        if extras.whereWasI, ["where was i", "take me back to where i was", "reopen my last document", "reopen my last page"].contains(line) { return .whereWasI }
        if extras.wordCount, ["word count", "count words", "count the words", "how many words", "how many words is this", "how many words is that",
                              "how many words are selected", "how many words in this", "how many words in the selection",
                              "reading time", "how long to read this", "how long will this take to read"].contains(line) { return .countWords }
        if extras.lists, let list = ListWords.read(said) { return list }
        if extras.layouts {
            if keys.count == 2, keys[0] == "snap", ["left", "right", "top", "bottom"].contains(keys[1]) { return .snap(keys[1]) }
            if ["save layout", "save my layout", "save window layout", "save my window layout"].contains(line) { return .saveLayout }
            if ["restore layout", "restore my layout", "restore window layout", "restore my window layout"].contains(line) { return .restoreLayout }
        }
        if extras.voiceNotes {
            // Untrimmed, so a note keeps its last words ("call them now").
            var raw = WakeWord(threshold: 0.8).strip(from: Utterance(text))
            if raw.keys.first == "please" { raw = raw.slice(1..<raw.words.count) }
            for lead in [["take", "a", "voice", "note"], ["voice", "note"], ["note", "to", "self"]]
            where raw.keys.count >= lead.count && Array(raw.keys.prefix(lead.count)) == lead {
                return .note(raw.original(lead.count..<raw.words.count))
            }
        }
        if extras.localAsk {
            for lead in [["ask", "the", "local", "model"], ["ask", "local", "model"], ["ask", "the", "local", "ai"], ["ask", "my", "model"], ["ask", "local"]]
            where keys.count > lead.count && Array(keys.prefix(lead.count)) == lead {
                return .askLocal(said.original(lead.count..<keys.count))
            }
        }
        return nil
    }
}

/// Turns one spoken stretch into the text dictation types.
@MainActor
enum DictationText {
    /// Line breaks become spaces: dictation never presses Return, which could send a message or run a command.
    static func prepare(_ heard: String, punctuate: Bool) -> String {
        var t = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if punctuate { t = Keyboard.applyDictationPunctuation(t) }
        t = t.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
        return t.isEmpty ? "" : t + " "
    }
}

/// The optional switches handed to the hand reader (Web/hand-extras.js).
struct HandSwitches: Equatable {
    var clutch = false, drag = false, precise = false, edges = false, easy = false, mouth = false, shapes = false, zoom = false, away = false, swipe = false
    /// How much nearer or farther is one zoom step; 0 leaves the page's own.
    var zoomStep = 0.0
    var script: String { "{clutch: \(clutch), drag: \(drag), precise: \(precise), edges: \(edges), easy: \(easy), mouth: \(mouth), shapes: \(shapes), zoom: \(zoom), away: \(away), zoomStep: \(zoomStep), swipe: \(swipe)}" }

    /// Wheel pixels for a pointer resting at an edge: the page moves towards that edge.
    static func edgeScroll(_ act: String) -> (dy: Int32, dx: Int32)? {
        switch act {
        case "edgeup": return (80, 0)
        case "edgedown": return (-80, 0)
        case "edgeleft": return (0, 80)
        case "edgeright": return (0, -80)
        default: return nil
        }
    }
}

/// Scrolls when the head is tipped towards a shoulder.
struct TiltScroller {
    var deadZone = 0.21          // about 12 degrees
    var hold = 0.35              // seconds tipped before it starts
    private var neutral: Double?
    private var since: TimeInterval?

    mutating func reset() { neutral = nil; since = nil }

    /// `roll` is the slope of the line between the eyes in the camera picture: negative when the head is tipped
    /// towards your right shoulder. Returns wheel pixels: negative moves down the page, positive up.
    mutating func read(roll: Double, at time: TimeInterval) -> Int32 {
        if neutral == nil { neutral = roll }
        let tilt = roll - neutral!
        guard abs(tilt) > deadZone else { since = nil; return 0 }
        if since == nil { since = time }
        guard time - since! >= hold else { return 0 }
        let strength = min((abs(tilt) - deadZone) / 0.25, 1)
        let pixels = Int32(8 + strength * 32)
        return tilt < 0 ? -pixels : pixels
    }
}

/// Larkhand's own records on this Mac. Nothing here is ever sent anywhere.
enum LocalLogs {
    static var handLog: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Larkhand-hands.log")
    }

    /// Moves the files to the Trash (nothing is deleted for good). Returns how many were moved.
    @discardableResult
    static func trash(_ files: [URL]) -> Int {
        files.filter { FileManager.default.fileExists(atPath: $0.path) }
            .filter { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }
            .count
    }
}

extension Extras {
    /// Set by the assistant, so the Settings button can clear its history too.
    @MainActor static var clearLogs: () -> Void = {}
}
