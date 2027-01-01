import Carbon.HIToolbox
import AppKit

/// Global keyboard shortcuts through the public Carbon hot-key API (no Accessibility needed).
/// Each shortcut reports both press and release, which push-to-talk needs.
@MainActor
final class Hotkeys {
    enum Role: UInt32 { case talk = 1, killSwitch = 2, escape = 3 }

    var onPress: ((Role) -> Void)?
    var onRelease: ((Role) -> Void)?

    private var refs: [Role: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x4B524953 // 'KRIS'

    init() {
        var kinds = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let box = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            let raw = id.id
            DispatchQueue.main.async {
                guard let role = Role(rawValue: raw) else { return }
                if pressed { box.onPress?(role) } else { box.onRelease?(role) }
            }
            return noErr
        }, kinds.count, &kinds, me, &handler)
    }

    /// Registers (or re-registers) a shortcut. Returns false if another app already owns it.
    @discardableResult
    func register(_ role: Role, keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister(role)
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Hotkeys.signature, id: role.rawValue)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[role] = ref
        return true
    }

    func unregister(_ role: Role) {
        if let ref = refs.removeValue(forKey: role) { UnregisterEventHotKey(ref) }
    }

    var killSwitchTitle: String { "⌃⌥ Esc" }

    func registerKillSwitch() -> Bool {
        register(.killSwitch, keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey | optionKey))
    }

    /// Plain Esc stops Larkhand, but only while an action is running (so it never steals Esc otherwise).
    func armEscape(_ on: Bool) {
        escapeWanted = on
        if on || escapeHeld { register(.escape, keyCode: UInt32(kVK_Escape), modifiers: 0) } else { unregister(.escape) }
    }

    /// Keeps Esc registered while the privacy curtain is up, whatever else starts or finishes.
    func holdEscape(_ on: Bool) {
        escapeHeld = on
        armEscape(escapeWanted)
    }

    private var escapeWanted = false
    private var escapeHeld = false
}
