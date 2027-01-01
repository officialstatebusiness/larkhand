import AppKit

/// A small ring beside the pointer that fills up while a "hold still to click" is counting. Clicks pass through it.
@MainActor
final class HoldRing {
    private final class Arc: NSView {
        var progress: Double = 0 { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath()
            path.appendArc(withCenter: NSPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 4,
                           startAngle: 90, endAngle: 90 - 360 * progress, clockwise: true)
            path.lineWidth = 7
            NSColor.black.withAlphaComponent(0.6).setStroke()
            path.stroke()
            path.lineWidth = 4
            NSColor.systemGreen.setStroke()
            path.stroke()
        }
    }

    private var panel: NSPanel?
    private let arc = Arc(frame: NSRect(x: 0, y: 0, width: 46, height: 46))

    /// `point` is in screen-event coordinates (top left is zero).
    func show(at point: CGPoint, progress: Double) {
        if panel == nil {
            let p = NSPanel(contentRect: arc.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .screenSaver
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = arc
            panel = p
        }
        arc.progress = progress
        let height = NSScreen.screens.first?.frame.height ?? 0
        panel?.setFrameOrigin(NSPoint(x: point.x - 23, y: height - point.y - 23))
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}
