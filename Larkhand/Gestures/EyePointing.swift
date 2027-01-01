import AppKit

// Looking to point. Learning goes: a dot appears in eight places, you look at each, and the tracking page works
// out what your eyes do for each place. What is kept is a short list of numbers, never a picture.

/// The order of the dots and what happens when one is done or takes too long.
struct EyeLesson {
    /// Screen shares, top left first: eight places around the screen.
    static let places: [CGPoint] = [0.1, 0.9, 0.5].flatMap { y in [0.5, 0.06, 0.94].map { x in CGPoint(x: x, y: y) } }
        .filter { $0 != CGPoint(x: 0.5, y: 0.5) }

    var patience: TimeInterval = 10
    private(set) var left: [CGPoint]
    private var since: TimeInterval

    init(at now: TimeInterval) { left = Self.places; since = now }

    var dot: CGPoint? { left.first }

    mutating func done(at now: TimeInterval) {
        if !left.isEmpty { left.removeFirst() }
        since = now
    }

    func stuck(at now: TimeInterval) -> Bool { !left.isEmpty && now - since > patience }
}

/// The dot to look at, on the main screen.
@MainActor
final class EyeDot {
    private var panel: NSPanel?

    func show(at share: CGPoint) {
        guard let screen = NSScreen.screens.first?.frame else { return }
        let size: CGFloat = 44
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.systemRed.cgColor
            view.layer?.cornerRadius = size / 2
            view.layer?.borderColor = NSColor.white.cgColor
            view.layer?.borderWidth = 14
            p.contentView = view
            return p
        }()
        p.setFrameOrigin(NSPoint(x: screen.minX + share.x * screen.width - size / 2,
                                 y: screen.maxY - share.y * screen.height - size / 2))
        p.orderFrontRegardless()
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
