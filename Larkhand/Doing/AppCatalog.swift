import AppKit

/// Knows every app installed on this Mac by its spoken name, and finds the best fit for what was said.
@MainActor
final class AppCatalog {
    struct Entry: Hashable {
        let name: String
        let url: URL
        let bundleID: String?
    }

    private(set) var entries: [Entry] = []
    private var lastScan = Date.distantPast

    /// Spoken nicknames → bundle identifiers (or a URL scheme whose default handler is used).
    private let nicknames: [String: String] = [
        "settings": "com.apple.systempreferences",
        "system settings": "com.apple.systempreferences",
        "system preferences": "com.apple.systempreferences",
        "preferences": "com.apple.systempreferences",
        "finder": "com.apple.finder",
        "files": "com.apple.finder",
        "terminal": "com.apple.Terminal",
        "calculator": "com.apple.calculator",
        "notes": "com.apple.Notes",
        "text edit": "com.apple.TextEdit",
        "textedit": "com.apple.TextEdit",
        "activity monitor": "com.apple.ActivityMonitor",
        "app store": "com.apple.AppStore",
        "browser": "scheme:https",
        "web browser": "scheme:https",
        "internet": "scheme:https",
        "email": "scheme:mailto",
        "mail": "scheme:mailto",
    ]

    init() { refresh() }

    /// One shared catalog for phrase checks that run while matching (so they don't rescan the disk).
    static let sharedForMatching = AppCatalog()

    /// Rescans application folders. Cheap enough to do at launch and every few minutes.
    func refresh() {
        let fm = FileManager.default
        var roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
        ]
        roots.append(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))
        var found: [Entry] = []
        var seen = Set<String>()
        func take(_ link: URL) {
            // Some system apps (Safari) are symbolic links into a protected system area.
            let url = link.resolvingSymlinksInPath()
            guard seen.insert(url.path).inserted, let bundle = Bundle(url: url) else { return }
            let info = bundle.localizedInfoDictionary ?? [:]
            let plain = bundle.infoDictionary ?? [:]
            let display = (info["CFBundleDisplayName"] as? String) ?? (plain["CFBundleDisplayName"] as? String)
                ?? (plain["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
            let file = url.deletingPathExtension().lastPathComponent
            found.append(Entry(name: display, url: url, bundleID: bundle.bundleIdentifier))
            if Wording.simplify(file) != Wording.simplify(display) {
                found.append(Entry(name: file, url: url, bundleID: bundle.bundleIdentifier))
            }
        }
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension == "app" { take(item) }
                else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                        let inner = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    inner.filter { $0.pathExtension == "app" }.forEach(take)
                }
            }
        }
        take(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let url = app.bundleURL { take(url) }
        }
        entries = found
        lastScan = Date()
    }

    func refreshIfStale() {
        if Date().timeIntervalSince(lastScan) > 300 { refresh() }
    }

    /// Names to teach the speech recognizer, made-up names first (ordinary words are recognized anyway).
    var spokenNames: [String] {
        let names = Array(Set(entries.map(\.name))).sorted()
        let checker = NSSpellChecker.shared
        func unusual(_ n: String) -> Bool {
            n.split(separator: " ").contains { checker.checkSpelling(of: String($0), startingAt: 0).location != NSNotFound }
        }
        return names.filter(unusual) + names.filter { !unusual($0) }
    }

    /// Best installed app for a spoken name, or nil if nothing is close enough.
    func find(_ spoken: String) -> Entry? {
        refreshIfStale()
        let s = Wording.simplify(spoken).replacingOccurrences(of: " app", with: "").replacingOccurrences(of: "the ", with: "")
        if let nick = nicknames[s] {
            if nick.hasPrefix("scheme:"), let probe = URL(string: String(nick.dropFirst(7)) + "://example.com"),
               let url = NSWorkspace.shared.urlForApplication(toOpen: probe) {
                return Entry(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url: url, bundleID: Bundle(url: url)?.bundleIdentifier)
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: nick) {
                return Entry(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url: url, bundleID: nick)
            }
        }
        var best: (Entry, Double)?
        for e in entries {
            let score = AppCatalog.score(spoken: s, name: e.name)
            if score > (best?.1 ?? 0) { best = (e, score) }
        }
        guard let (entry, score) = best, score >= 0.72 else { return nil }
        return entry
    }

    /// Spelling fit or sound-alike fit, whichever is better. Sound-alike needs to be quite close,
    /// so "mail" never turns into "Music".
    static func score(spoken: String, name: String) -> Double {
        let spelled = Wording.fit(spoken: spoken, name: name)
        let sounds = Wording.soundsLike(spoken, name)
        // Short names need a closer sound match: "safari" must not become "Zotero".
        let needed = Wording.soundKey(name).count <= 6 ? 0.9 : 0.84
        return max(spelled, sounds >= needed ? sounds * 0.95 : 0)
    }

    /// Best running app (with a Dock icon) for a spoken name.
    func findRunning(_ spoken: String) -> NSRunningApplication? {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let entry = find(spoken), let bid = entry.bundleID, let app = running.first(where: { $0.bundleIdentifier == bid }) {
            return app
        }
        var best: (NSRunningApplication, Double)?
        for app in running {
            let score = AppCatalog.score(spoken: spoken, name: app.localizedName ?? "")
            if score > (best?.1 ?? 0) { best = (app, score) }
        }
        guard let (app, score) = best, score >= 0.72 else { return nil }
        return app
    }
}
