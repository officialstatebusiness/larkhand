import AppKit

/// Finder work: find and open folders, make new ones, and move the selection to the Trash.
@MainActor
enum Files {
    /// Folders people name out loud.
    static func wellKnown(_ spoken: String) -> URL? {
        let fm = FileManager.default
        let s = Wording.simplify(spoken).replacingOccurrences(of: "my ", with: "").replacingOccurrences(of: " folder", with: "")
        let table: [String: FileManager.SearchPathDirectory] = [
            "desktop": .desktopDirectory, "documents": .documentDirectory, "document": .documentDirectory,
            "downloads": .downloadsDirectory, "download": .downloadsDirectory, "pictures": .picturesDirectory,
            "photos": .picturesDirectory, "music": .musicDirectory, "movies": .moviesDirectory, "videos": .moviesDirectory,
            "applications": .applicationDirectory, "apps": .applicationDirectory,
        ]
        if let dir = table[s] {
            if dir == .applicationDirectory { return URL(fileURLWithPath: "/Applications") }
            return fm.urls(for: dir, in: .userDomainMask).first
        }
        switch s {
        case "home", "home folder", "user": return fm.homeDirectoryForCurrentUser
        case "icloud", "icloud drive":
            let url = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            return fm.fileExists(atPath: url.path) ? url : nil
        case "trash", "bin": return fm.urls(for: .trashDirectory, in: .userDomainMask).first
        default: return nil
        }
    }

    /// A well-known folder, or a Spotlight search for a folder with that name in the home folder.
    static func locateFolder(_ spoken: String) async -> URL? {
        if let url = wellKnown(spoken) { return url }
        // Typed paths ("/Users/me/Projects", "~/Notes") are taken as they are.
        let trimmed = spoken.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let path = (trimmed as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return URL(fileURLWithPath: path) }
        }
        return await SpotlightFolders.find(named: spoken)
    }

    /// A document (not a folder) by name, found with Spotlight in the home folder.
    static func locateFile(_ spoken: String) async -> URL? {
        await SpotlightFolders.find(named: spoken, folders: false)
    }

    /// The most recently added item in Downloads.
    static func newestDownload() -> URL? {
        guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.addedToDirectoryDateKey, .creationDateKey],
                                                                       options: [.skipsHiddenFiles]) else { return nil }
        func added(_ u: URL) -> Date {
            let v = try? u.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
            return v?.addedToDirectoryDate ?? v?.creationDate ?? .distantPast
        }
        return items.max { added($0) < added($1) }
    }

    static func open(_ url: URL) throws {
        guard NSWorkspace.shared.open(url) else { throw LarkhandError.cannotDo("Finder couldn't open \(url.lastPathComponent).") }
    }

    /// The folder showing in the front Finder window, if Finder is in front.
    static func frontFinderFolder() -> URL? {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return nil }
        let result = try? Script.run("""
            tell application "Finder"
                if (count of Finder windows) is 0 then return ""
                return POSIX path of (target of front Finder window as alias)
            end tell
            """, app: "Finder")
        guard let path = result?.stringValue, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Makes a folder, never overwriting: "Projects", then "Projects 2", and so on.
    static func makeFolder(named rawName: String, in parent: URL) throws -> URL {
        let name = cleanName(rawName)
        guard !name.isEmpty else { throw LarkhandError.cannotDo("That folder needs a name.") }
        let fm = FileManager.default
        var target = parent.appendingPathComponent(name, isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = parent.appendingPathComponent("\(name) \(n)", isDirectory: true)
            n += 1
        }
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
        } catch let e as NSError where e.code == NSFileWriteNoPermissionError {
            throw LarkhandError.cannotDo("I'm not allowed to make folders in \(parent.lastPathComponent).")
        } catch {
            throw LarkhandError.cannotDo("Couldn't make the folder: \(error.localizedDescription)")
        }
        return target
    }

    /// Strips characters Finder won't accept and capitalises like a title.
    static func cleanName(_ s: String) -> String {
        let banned = CharacterSet(charactersIn: ":/\\\u{0}")
        let cleaned = s.unicodeScalars.filter { !banned.contains($0) }.map(String.init).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard let first = cleaned.first else { return "" }
        return first.uppercased() + cleaned.dropFirst()
    }

    /// Items selected in Finder (asks Finder through AppleScript; needs Automation permission).
    static func finderSelection() throws -> [URL] {
        let result = try Script.run("""
            tell application "Finder"
                set picked to selection as alias list
                set out to {}
                repeat with i in picked
                    set end of out to POSIX path of i
                end repeat
                return out
            end tell
            """, app: "Finder")
        var urls: [URL] = []
        if result.numberOfItems > 0 {
            for i in 1...result.numberOfItems {
                if let p = result.atIndex(i)?.stringValue { urls.append(URL(fileURLWithPath: p)) }
            }
        } else if let single = result.stringValue, !single.isEmpty {
            urls.append(URL(fileURLWithPath: single))
        }
        return urls
    }

    /// Moves items to the Trash (recoverable, never a permanent delete).
    static func trash(_ urls: [URL]) async throws -> Int {
        do {
            let moved = try await NSWorkspace.shared.recycle(urls)
            return moved.count
        } catch {
            throw LarkhandError.cannotDo("Finder couldn't move that to the Trash: \(error.localizedDescription)")
        }
    }
}

/// Finds folders by name with a Spotlight metadata query (public NSMetadataQuery).
@MainActor
final class SpotlightFolders: NSObject {
    private let query = NSMetadataQuery()
    private var continuation: CheckedContinuation<URL?, Never>?
    private let wanted: String
    private let folders: Bool

    private init(name: String, folders: Bool) { wanted = name; self.folders = folders }

    static func find(named name: String, folders: Bool = true) async -> URL? {
        let finder = SpotlightFolders(name: name, folders: folders)
        return await finder.run()
    }

    private func run() async -> URL? {
        await withCheckedContinuation { c in
            continuation = c
            let escaped = wanted.replacingOccurrences(of: "\"", with: "")
            query.predicate = folders
                ? NSPredicate(format: "%K == 'public.folder' AND %K LIKE[cd] %@",
                              NSMetadataItemContentTypeKey, NSMetadataItemFSNameKey, "*\(escaped)*")
                : NSPredicate(format: "%K != 'public.folder' AND %K LIKE[cd] %@",
                              NSMetadataItemContentTypeKey, NSMetadataItemFSNameKey, "*\(escaped)*")
            query.searchScopes = [NSMetadataQueryUserHomeScope]
            NotificationCenter.default.addObserver(self, selector: #selector(done), name: .NSMetadataQueryDidFinishGathering, object: query)
            query.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.finish(nil) }
        }
    }

    @objc private func done() {
        query.stop()
        var best: (URL, Double)?
        for i in 0..<query.resultCount {
            guard let item = query.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if path.contains("/Library/") || path.contains("/.") { continue }
            let url = URL(fileURLWithPath: path)
            // Exact names first, then shallow folders over deeply nested ones.
            let depth = Double(url.pathComponents.count)
            let name = folders ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            let score = Wording.fit(spoken: wanted, name: name) * 10 - depth * 0.1
            if score > (best?.1 ?? -1000) { best = (url, score) }
        }
        finish(best?.0)
    }

    private func finish(_ url: URL?) {
        guard let c = continuation else { return }
        continuation = nil
        query.stop()
        NotificationCenter.default.removeObserver(self)
        c.resume(returning: url)
    }
}
