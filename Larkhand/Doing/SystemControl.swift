import AppKit
import CoreAudio
import AudioToolbox
import IOKit.ps
import Carbon.HIToolbox

/// Volume (CoreAudio), brightness (the keyboard's own brightness keys), battery (IOKit power sources),
/// and power/appearance (System Events, through AppleScript).
enum SoundLevel {
    private static func defaultOutput() throws -> AudioObjectID {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var where_ = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &device)
        guard status == noErr, device != 0 else { throw LarkhandError.cannotDo("I couldn't find a sound output.") }
        return device
    }

    private static var volumeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Volume 0...100.
    static func get() throws -> Int {
        let device = try defaultOutput()
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else {
            throw LarkhandError.cannotDo("This sound output (\(outputName())) doesn't let apps change its volume.")
        }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else {
            throw LarkhandError.cannotDo("I couldn't read the volume.")
        }
        return Int((value * 100).rounded())
    }

    static func set(_ percent: Int) throws {
        let device = try defaultOutput()
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else {
            throw LarkhandError.cannotDo("This sound output (\(outputName())) doesn't let apps change its volume.")
        }
        var value = Float32(max(0, min(100, percent))) / 100
        let size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr else {
            throw LarkhandError.cannotDo("macOS didn't let me change the volume.")
        }
        if percent > 0, (try? isMuted()) == true { try? setMuted(false) }
    }

    static func isMuted() throws -> Bool {
        let device = try defaultOutput()
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value != 0
    }

    static func setMuted(_ mute: Bool) throws {
        let device = try defaultOutput()
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else {
            // No mute switch on this output: going to zero is the next best thing.
            if mute { try set(0) }
            return
        }
        var value = UInt32(mute ? 1 : 0)
        guard AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr else {
            throw LarkhandError.cannotDo("macOS didn't let me \(mute ? "mute" : "unmute") the sound.")
        }
    }

    static func outputName() -> String {
        guard let device = try? defaultOutput() else { return "unknown" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let n = name else { return "this output" }
        return n.takeRetainedValue() as String
    }
}

@MainActor
enum Brightness {
    /// macOS has 16 brightness steps on the keyboard keys.
    static let steps = 16

    static func step(up: Bool, times: Int) async throws {
        for _ in 0..<max(1, times) {
            try Task.checkCancellation()
            try Keyboard.tap(up ? .brightnessUp : .brightnessDown)
            try await Task.sleep(nanoseconds: 35_000_000)
        }
    }

    /// No public API reads the built-in display's brightness, so "set to N%" goes to the
    /// bottom and climbs back up the right number of steps.
    static func set(percent: Int) async throws {
        try await step(up: false, times: steps)
        let ups = Int((Double(max(0, min(100, percent))) / 100 * Double(steps)).rounded())
        if ups > 0 { try await step(up: true, times: ups) }
    }
}

enum Battery {
    /// "82%, charging" or nil on a Mac without a battery.
    static func summary() -> String? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (info[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let percent = current * 100 / max
            let charging = info[kIOPSIsChargingKey] as? Bool ?? false
            let plugged = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let state = charging ? "charging" : (plugged ? "plugged in" : "on battery")
            return "\(percent)%, \(state)"
        }
        return nil
    }
}

/// Runs AppleScript through the official NSAppleScript interface and turns its errors into plain words.
@MainActor
enum Script {
    @discardableResult
    static func run(_ source: String, app: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw LarkhandError.cannotDo("Internal script error.") }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let e = error {
            let code = e[NSAppleScript.errorNumber] as? Int ?? 0
            switch code {
            case -1743, -1744:
                throw LarkhandError.needsPermission(.automation,
                    "macOS blocked me from controlling \(app). Allow it in System Settings › Privacy & Security › Automation › Larkhand.")
            case -600, -609:
                throw LarkhandError.cannotDo("\(app) isn't responding.")
            case -128:
                throw LarkhandError.declined
            default:
                let message = e[NSAppleScript.errorMessage] as? String ?? "error \(code)"
                throw LarkhandError.cannotDo("\(app) said: \(message)")
            }
        }
        return result
    }
}

@MainActor
enum Power {
    static func sleepNow() throws {
        try Script.run("tell application \"System Events\" to sleep", app: "System Events")
    }

    static func restart() throws {
        try Script.run("tell application \"System Events\" to restart", app: "System Events")
    }

    static func shutDown() throws {
        try Script.run("tell application \"System Events\" to shut down", app: "System Events")
    }

    static func logOut() throws {
        try Script.run("tell application \"System Events\" to log out", app: "System Events")
    }

    static func lockScreen() throws {
        // The standard ⌃⌘Q shortcut.
        try Keyboard.press(KeyCombo.make(kVK_ANSI_Q, [.maskControl, .maskCommand], "lock"))
    }

    static func setDarkMode(_ on: Bool?) throws -> Bool {
        let value = on.map { $0 ? "true" : "false" } ?? "not dark mode"
        let result = try Script.run("""
            tell application "System Events" to tell appearance preferences
                set dark mode to \(value)
                return dark mode
            end tell
            """, app: "System Events")
        return result.booleanValue
    }

    static var isDarkMode: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
