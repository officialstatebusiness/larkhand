import AppKit
import ApplicationServices

/// Hand pointing is coarse. When a click would land just beside a button, the click moves onto it.
/// Looked up only at the moment of a click, so it costs nothing the rest of the time.
enum ClickMagnet {
    struct Target: Equatable {
        var frame: CGRect
        /// Pressing it may send, delete or spend something: a near miss is never pulled onto it.
        var risky = false
    }

    /// Where the click should land instead, or nil to leave it where it is (already on something, or nothing near).
    static func spot(near p: CGPoint, reach: CGFloat = 36, at: (CGPoint) -> Target?) -> CGPoint? {
        if at(p) != nil { return nil }
        var found: [Target] = []
        let turns = 8
        for radius in [reach / 3, reach * 2 / 3, reach] {
            for i in 0..<turns {
                let angle = CGFloat(i) / CGFloat(turns) * 2 * .pi
                let q = CGPoint(x: p.x + radius * cos(angle), y: p.y + radius * sin(angle))
                if let target = at(q), !target.risky, !found.contains(target) { found.append(target) }
            }
        }
        let near = found.map { (distance(p, $0.frame), $0.frame) }.filter { $0.0 <= reach }.min { $0.0 < $1.0 }
        return near.map { inside($0.1, nearest: p) }
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    /// The point inside the frame closest to `p`, a little in from the edge.
    static func inside(_ r: CGRect, nearest p: CGPoint) -> CGPoint {
        let dx = min(4, r.width / 2), dy = min(4, r.height / 2)
        return CGPoint(x: min(max(p.x, r.minX + dx), r.maxX - dx), y: min(max(p.y, r.minY + dy), r.maxY - dy))
    }

    // MARK: The real screen

    private static let roles: Set<String> = [
        "AXButton", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXLink", "AXPopUpButton",
        "AXMenuButton", "AXDisclosureTriangle", "AXTab", "AXSegment", "AXTextField", "AXSearchField",
        "AXComboBox", "AXSlider", "AXIncrementor", "AXDockItem",
    ]

    /// Asks Accessibility what can be pressed at a place. Gives up quickly: a slow app gets an ordinary click.
    @MainActor
    static func live(_ p: CGPoint) -> CGPoint? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        let deadline = Date().addingTimeInterval(0.25)
        var late = false
        let spot = spot(near: p) { q in
            guard Date() < deadline else { late = true; return nil }
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(q.x), Float(q.y), &element) == .success,
                  var node = element.map(AXNode.init) else { return nil }
            // A button's picture or words sit inside it, so look a couple of steps up as well.
            for _ in 0..<3 {
                if roles.contains(node.role), let frame = node.frame, frame.width <= 420, frame.height <= 120 {
                    let label = [node.title, node.string(kAXDescriptionAttribute)].compactMap { $0 }.joined(separator: " ")
                    return Target(frame: frame, risky: UIFinder.isRisky(label))
                }
                guard let up = node.value(kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { return nil }
                node = AXNode(up as! AXUIElement)
            }
            return nil
        }
        return late ? nil : spot
    }
}
