import AppKit
import ApplicationServices

/// A thin, typed view of one Accessibility element (a window, button, field, menu item…).
struct AXNode {
    let element: AXUIElement

    init(_ element: AXUIElement) { self.element = element }

    static func application(_ pid: pid_t, timeout: Float = 1.0) -> AXNode {
        let e = AXUIElementCreateApplication(pid)
        // An app that hangs must not hang Larkhand: give up on any single question quickly.
        AXUIElementSetMessagingTimeout(e, timeout)
        return AXNode(e)
    }

    /// Several attributes in one round trip to the app (much faster than one call each).
    /// Returns nil if the app didn't answer at all; missing attributes are simply absent.
    func batch(_ attributes: [String]) -> [String: CFTypeRef]? {
        var out: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out)
        if err == .cannotComplete || err == .notImplemented { return nil }
        guard err == .success, let values = out as? [AnyObject], values.count == attributes.count else { return [:] }
        var result: [String: CFTypeRef] = [:]
        for (name, v) in zip(attributes, values) {
            // Per-attribute failures come back as AXValue errors; skip those.
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { continue }
            result[name] = v
        }
        return result
    }

    static var systemWide: AXNode {
        let e = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(e, 1.0)
        return AXNode(e)
    }

    // MARK: Reading

    func value(_ attribute: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success ? out : nil
    }

    func string(_ attribute: String) -> String? {
        guard let v = value(attribute) else { return nil }
        if let s = v as? String { return s.isEmpty ? nil : s }
        if let a = v as? NSAttributedString { return a.string.isEmpty ? nil : a.string }
        return nil
    }

    func flag(_ attribute: String) -> Bool? { value(attribute) as? Bool }

    func node(_ attribute: String) -> AXNode? {
        guard let v = value(attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    func nodes(_ attribute: String) -> [AXNode] {
        guard let list = value(attribute) as? [AnyObject] else { return [] }
        return list.compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? AXNode(item as! AXUIElement) : nil
        }
    }

    var role: String { string(kAXRoleAttribute) ?? "" }
    var subrole: String { string(kAXSubroleAttribute) ?? "" }
    var title: String? { string(kAXTitleAttribute) }
    var detail: String? { string(kAXDescriptionAttribute) }
    var help: String? { string(kAXHelpAttribute) }
    var textValue: String? { string(kAXValueAttribute) }
    var placeholder: String? { string("AXPlaceholderValue") }
    var children: [AXNode] { nodes(kAXChildrenAttribute) }
    var windows: [AXNode] { nodes(kAXWindowsAttribute) }
    var focusedWindow: AXNode? { node(kAXFocusedWindowAttribute) }
    var mainWindow: AXNode? { node(kAXMainWindowAttribute) }
    var focusedElement: AXNode? { node(kAXFocusedUIElementAttribute) }
    var menuBar: AXNode? { node(kAXMenuBarAttribute) }
    var isEnabled: Bool { flag(kAXEnabledAttribute) ?? true }

    var actions: [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let list = names as? [String] else { return [] }
        return list
    }

    var pid: pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(element, &p)
        return p
    }

    /// On-screen rectangle in global top-left coordinates (the Accessibility coordinate space).
    var frame: CGRect? {
        guard let p = value(kAXPositionAttribute), let s = value(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    /// The words a person would use for this element: its title, description, value or nearby label.
    var spokenLabel: String {
        if let t = title { return t }
        if let d = detail { return d }
        if let label = node(kAXTitleUIElementAttribute)?.textValue ?? node(kAXTitleUIElementAttribute)?.title { return label }
        if role == kAXStaticTextRole as String || role == kAXButtonRole as String, let v = textValue { return v }
        if let p = placeholder { return p }
        if let h = help { return h }
        // Web buttons and links often keep their words in a child text element.
        for child in children.prefix(4) where child.role == kAXStaticTextRole as String || child.role == kAXImageRole as String {
            if let v = child.textValue ?? child.detail ?? child.title { return v }
        }
        return ""
    }

    // MARK: Changing

    @discardableResult
    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    @discardableResult
    func set(_ attribute: String, _ v: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, v) == .success
    }

    @discardableResult
    func setOrigin(_ point: CGPoint) -> Bool {
        var p = point
        guard let v = AXValueCreate(.cgPoint, &p) else { return false }
        return set(kAXPositionAttribute, v)
    }

    @discardableResult
    func setSize(_ size: CGSize) -> Bool {
        var s = size
        guard let v = AXValueCreate(.cgSize, &s) else { return false }
        return set(kAXSizeAttribute, v)
    }

    func isSettable(_ attribute: String) -> Bool {
        var ok: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &ok) == .success && ok.boolValue
    }
}

extension AXNode: Equatable {
    static func == (a: AXNode, b: AXNode) -> Bool { CFEqual(a.element, b.element) }
}

/// Converts between AppKit screen coordinates (origin bottom-left of the main display)
/// and Accessibility coordinates (origin top-left of the main display).
enum ScreenSpace {
    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func toAX(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    static func fromAX(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    /// The screen showing most of an Accessibility-space rectangle.
    static func screen(containing axRect: CGRect) -> NSScreen? {
        let r = fromAX(axRect)
        return NSScreen.screens.max { a, b in
            a.frame.intersection(r).width * a.frame.intersection(r).height < b.frame.intersection(r).width * b.frame.intersection(r).height
        } ?? NSScreen.main
    }
}
