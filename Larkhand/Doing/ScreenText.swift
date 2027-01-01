import AppKit
import ScreenCaptureKit
import Vision

/// Reads text straight off the screen with Apple's on-device text recognition (Vision),
/// from a screenshot taken with ScreenCaptureKit. Needs the Screen Recording permission.
/// Nothing is saved or sent anywhere: the image lives in memory for a moment and is dropped.
enum ScreenText {
    struct Line {
        let text: String
        /// Global screen rectangle, top-left origin (the same space mouse clicks use).
        let frame: CGRect
        /// Rectangles of individual words, for clicking one word inside a longer line.
        let words: [(String, CGRect)]
    }

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    static func requireAccess() throws {
        guard allowed else {
            CGRequestScreenCaptureAccess()
            throw LarkhandError.needsPermission(.screen,
                "To read the screen I need Screen Recording permission: System Settings › Privacy & Security › Screen & System Audio Recording › Larkhand. Nothing is recorded or saved.")
        }
    }

    /// All text on the display under the mouse pointer (or the main display), top to bottom.
    /// `region` limits reading to part of the screen (global top-left coordinates).
    static func read(region: CGRect? = nil) async throws -> [Line] {
        try requireAccess()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw LarkhandError.cannotDo("macOS didn't allow a screen capture (\(error.localizedDescription)).")
        }
        let mouse = currentPointer()
        guard let display = content.displays.first(where: { $0.frame.contains(mouse) }) ?? content.displays.first else {
            throw LarkhandError.cannotDo("I couldn't find a display to read.")
        }
        // Leave Larkhand's own indicator out of the picture.
        let mine = content.windows.filter { $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingWindows: mine)
        let config = SCStreamConfiguration()
        let scale = NSScreen.screens.first { $0.frame.width == CGFloat(display.width) }?.backingScaleFactor ?? 2
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false
        if let r = region {
            let local = r.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY).intersection(CGRect(origin: .zero, size: display.frame.size))
            guard !local.isEmpty else { return [] }
            config.sourceRect = local
            config.width = Int(local.width * scale)
            config.height = Int(local.height * scale)
        }
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw LarkhandError.cannotDo("The screen capture failed (\(error.localizedDescription)).")
        }
        let area = region.map { $0.intersection(display.frame) } ?? display.frame
        return try await recognize(image, mappedTo: area)
    }

    private static func recognize(_ image: CGImage, mappedTo area: CGRect) async throws -> [Line] {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<[Line], Error>) in
            let request = VNRecognizeTextRequest { req, error in
                if let error { c.resume(throwing: error); return }
                let found = (req.results as? [VNRecognizedTextObservation]) ?? []
                var lines: [Line] = []
                for obs in found {
                    guard let best = obs.topCandidates(1).first, best.confidence >= 0.3 else { continue }
                    let text = best.string
                    func place(_ box: CGRect) -> CGRect {
                        // Vision boxes are 0...1 with the origin at the bottom left.
                        CGRect(x: area.minX + box.minX * area.width,
                               y: area.minY + (1 - box.maxY) * area.height,
                               width: box.width * area.width, height: box.height * area.height)
                    }
                    var words: [(String, CGRect)] = []
                    text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
                        if let word, let box = try? best.boundingBox(for: range)?.boundingBox { words.append((word, place(box))) }
                    }
                    lines.append(Line(text: text, frame: place(obs.boundingBox), words: words))
                }
                lines.sort { abs($0.frame.minY - $1.frame.minY) > 6 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
                c.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { c.resume(throwing: error) }
        }
    }

    /// Mouse position in global top-left coordinates.
    static func currentPointer() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Finds on-screen text matching what was said: a whole line, or a run of words inside a line.
    static func locate(_ spoken: String, in lines: [Line]) -> (label: String, frame: CGRect, score: Double)? {
        var best: (String, CGRect, Double)?
        let wanted = Wording.simplify(spoken).split(separator: " ").count
        for line in lines {
            let whole = Wording.fit(spoken: spoken, name: line.text)
            if whole > (best?.2 ?? 0) { best = (line.text, line.frame, whole) }
            // Word runs of the same length as what was said ("Library" inside "Store Library Community").
            let w = line.words
            guard w.count > 1, wanted > 0 else { continue }
            for start in 0..<w.count {
                let end = min(w.count, start + wanted)
                let phrase = w[start..<end].map(\.0).joined(separator: " ")
                let s = Wording.fit(spoken: spoken, name: phrase)
                if s > (best?.2 ?? 0) {
                    let box = w[start..<end].map(\.1).reduce(w[start].1) { $0.union($1) }
                    best = (phrase, box, s)
                }
            }
        }
        guard let b = best, b.2 >= 0.8 else { return nil }
        return (b.0, b.1, b.2)
    }

    /// Readable text from recognised lines, keeping rough paragraphs.
    static func join(_ lines: [Line]) -> String {
        var out = ""
        var lastBottom: CGFloat?
        for l in lines {
            if let b = lastBottom, l.frame.minY - b > l.frame.height * 0.9 { out += "\n" } else if !out.isEmpty { out += " " }
            out += l.text
            lastBottom = l.frame.maxY
        }
        return out
    }
}

/// Reads what's under the mouse pointer through Accessibility.
enum PointerReader {
    static func describe() -> String? {
        let p = ScreenText.currentPointer()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &element) == .success,
              let e = element else { return nil }
        var node: AXNode? = AXNode(e)
        // Climb a little if the exact element has no words (an icon inside a button, say).
        for _ in 0..<3 {
            guard let n = node else { break }
            let label = n.spokenLabel
            let value = n.textValue
            if !label.isEmpty || !(value ?? "").isEmpty {
                let role = Wording.simplify(n.role.replacingOccurrences(of: "AX", with: ""))
                let words = [label, value].compactMap { $0 }.filter { !$0.isEmpty }
                var seen = Set<String>()
                let text = words.filter { seen.insert($0).inserted }.joined(separator: ": ")
                return role.isEmpty || role == "statictext" ? text : "\(role): \(text)"
            }
            node = n.node(kAXParentAttribute)
        }
        return nil
    }
}
