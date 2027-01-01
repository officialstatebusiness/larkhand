import AppKit
import ApplicationServices

/// Asks the person to approve something. The app shows a panel (and listens for "yes"/"no");
/// the command-line test runner answers automatically.
@MainActor
protocol Confirmer: AnyObject {
    func confirm(_ question: String, detail: String?) async -> Bool
}

/// Larkhand's own controls, for commands about Larkhand itself ("stop listening", "show history").
@MainActor
protocol LarkhandControls: AnyObject {
    func pauseListening()
    func stopSpeaking()
    func showCommands()
    func showHistory()
    func showSettings()
    var lastReply: String? { get }
}

/// Everything an action handler may use. One is made per spoken request.
@MainActor
final class ActionContext {
    let settings: Settings
    let confirmer: Confirmer
    let apps: AppCatalog
    /// The app that was in front when the person started talking: "this window", "type here" mean this app.
    let targetApp: NSRunningApplication?
    /// Lets actions speak an interim line ("Opening Safari…") into the on-screen indicator.
    var progress: (String) -> Void = { _ in }
    weak var controls: LarkhandControls?

    init(settings: Settings, confirmer: Confirmer, apps: AppCatalog, targetApp: NSRunningApplication?) {
        self.settings = settings
        self.confirmer = confirmer
        self.apps = apps
        self.targetApp = targetApp
    }

    /// Ask first if the confirmation level says this risk needs a yes. Throws `.declined` on no.
    func approve(_ risk: Risk, _ question: String, detail: String? = nil) async throws {
        try Task.checkCancellation()
        if settings.confirmLevel.asks(about: risk) {
            let yes = await confirmer.confirm(question, detail: detail)
            try Task.checkCancellation()
            if !yes { throw LarkhandError.declined }
        }
    }

    /// The app to act on: the remembered target if it's still running, else whatever is in front.
    var frontApp: NSRunningApplication? {
        if let t = targetApp, !t.isTerminated, t.bundleIdentifier != Bundle.main.bundleIdentifier { return t }
        return NSWorkspace.shared.frontmostApplication
    }

    func needAccessibility(for what: String) throws {
        if !Permissions.accessibilityWorks() {
            throw LarkhandError.needsPermission(.accessibility,
                "I need Accessibility permission to \(what). Open Larkhand's menu, then Permissions, and turn it on.")
        }
    }

    /// Short pause that also honours the kill switch.
    func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
