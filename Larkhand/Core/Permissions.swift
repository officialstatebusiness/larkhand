import AppKit
import AVFoundation
import Speech
import ApplicationServices

/// Watches the four permissions Larkhand uses and asks for them through the official prompts.
@MainActor
final class Permissions: ObservableObject {
    enum Status: Equatable {
        case granted, denied, notAsked, unknown
        var label: String {
            switch self {
            case .granted: return "Allowed"
            case .denied: return "Not allowed"
            case .notAsked: return "Not asked yet"
            case .unknown: return "Asks when needed"
            }
        }
    }

    @Published private(set) var microphone: Status = .unknown
    @Published private(set) var speech: Status = .unknown
    @Published private(set) var accessibility: Status = .unknown
    @Published private(set) var automation: Status = .unknown
    @Published private(set) var screen: Status = .unknown
    /// Accessibility worked in an earlier version of Larkhand but not this one: macOS dropped it after an update.
    @Published private(set) var accessibilityLostAfterUpdate = false
    private var askedThisLaunch: Set<Permission> = []

    /// Called when the permissions needed for listening have all just become available.
    var onListeningReady: (() -> Void)?
    private var timer: Timer?

    var canListen: Bool { microphone == .granted && speech == .granted }

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func status(_ p: Permission) -> Status {
        switch p {
        case .microphone: return microphone
        case .speech: return speech
        case .accessibility: return accessibility
        case .automation: return automation
        case .screen: return screen
        }
    }

    func refresh() {
        let couldListen = canListen
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .granted
        case .notDetermined: microphone = .notAsked
        default: microphone = .denied
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = .granted
        case .notDetermined: speech = .notAsked
        default: speech = .denied
        }
        accessibility = Permissions.accessibilityWorks() ? .granted : .denied
        screen = CGPreflightScreenCaptureAccess() ? .granted : .unknown
        trackAccessibilityAcrossUpdates()
        automation = automationStatus(bundleID: "com.apple.finder")
        if !couldListen && canListen { onListeningReady?() }
    }

    /// Remembers which build last had working Accessibility, so a loss after an update can be explained plainly.
    private func trackAccessibilityAcrossUpdates() {
        let build = Permissions.buildStamp
        let key = "accessibilityWorkedInBuild"
        if accessibility == .granted {
            UserDefaults.standard.set(build, forKey: key)
            accessibilityLostAfterUpdate = false
        } else if let last = UserDefaults.standard.string(forKey: key), last != build {
            accessibilityLostAfterUpdate = true
        }
    }

    /// Identifies this exact build (its executable's size and date).
    static let buildStamp: String = {
        let exe = Bundle.main.executableURL?.path ?? ""
        let attrs = try? FileManager.default.attributesOfItem(atPath: exe)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let date = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)-\(Int(date))"
    }()

    /// Asks macOS at most once per launch for each permission (no more prompt after prompt).
    /// Returns false if it was already asked; the caller then just explains instead.
    @discardableResult
    func requestOnce(_ p: Permission) -> Bool {
        guard !askedThisLaunch.contains(p) else { return false }
        askedThisLaunch.insert(p)
        request(p)
        return true
    }

    /// True when Accessibility really works for this copy of Larkhand: the official check, plus a real
    /// harmless Accessibility question (which macOS refuses with "API disabled" when not allowed).
    static func accessibilityWorks() -> Bool {
        if AXIsProcessTrusted() { return true }
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &value)
        return err != .apiDisabled && err != .notImplemented && value != nil
    }

    /// Fixes the most common Accessibility problem: the switch in System Settings is on, but it belongs to an
    /// older build of Larkhand, so macOS doesn't apply it to this one. Apple's own `tccutil` tool removes
    /// Larkhand's outdated entry; macOS then asks again and adds a fresh entry for this exact copy.
    /// Only ever touches Larkhand's own entry. Returns a line describing what happened.
    func repairAccessibility() -> String {
        guard let id = Bundle.main.bundleIdentifier else { return "Couldn't tell which app this is." }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tool.arguments = ["reset", "Accessibility", id]
        let pipe = Pipe()
        tool.standardOutput = pipe
        tool.standardError = pipe
        do {
            try tool.run()
            tool.waitUntilExit()
        } catch {
            openPane("Privacy_Accessibility")
            return "Couldn't run the reset. In the list that just opened, select Larkhand, click –, then click Allow in Larkhand again."
        }
        let ok = tool.terminationStatus == 0
        // Ask again: macOS adds a fresh entry and opens the list so the switch can be turned on.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPane("Privacy_Accessibility")
        refresh()
        return ok
            ? "Cleared the old entry. In the list that just opened, switch Larkhand on (it may ask for your password)."
            : "macOS didn't let me clear the old entry. In the list that just opened, select Larkhand, click –, then click Allow in Larkhand again."
    }

    /// Checks (without prompting) whether Apple Events to an app are allowed.
    private func automationStatus(bundleID: String) -> Status {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false)
        switch Int(status) {
        case Int(noErr): return .granted
        case Int(errAEEventNotPermitted): return .denied
        case -1744: return .notAsked     // errAEEventWouldRequireUserConsent
        default: return .unknown         // e.g. Finder not answering
        }
    }

    // MARK: Asking

    func request(_ p: Permission) {
        switch p {
        case .microphone:
            if microphone == .notAsked {
                AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.refresh() } }
            } else { openPane("Privacy_Microphone") }
        case .speech:
            if speech == .notAsked {
                SFSpeechRecognizer.requestAuthorization { _ in Task { @MainActor in self.refresh() } }
            } else { openPane("Privacy_SpeechRecognition") }
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options) { openPane("Privacy_Accessibility") }
        case .screen:
            if !CGRequestScreenCaptureAccess() { openPane("Privacy_ScreenCapture") }
            refresh()
        case .automation:
            // Asking Finder something harmless brings up macOS's own Automation prompt.
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
                if let desc = target.aeDesc {
                    let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, true)
                    if status == OSStatus(errAEEventNotPermitted) {
                        DispatchQueue.main.async { self.openPane("Privacy_Automation") }
                    }
                }
                DispatchQueue.main.async { self.refresh() }
            }
        }
    }

    /// Asks for microphone and speech in a row (used the first time push-to-talk is pressed).
    func requestListening(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { mic in
            SFSpeechRecognizer.requestAuthorization { speech in
                Task { @MainActor in
                    self.refresh()
                    done(mic && speech == .authorized)
                }
            }
        }
    }

    func openPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
