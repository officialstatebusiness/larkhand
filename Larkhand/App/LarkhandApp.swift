import SwiftUI
import AppKit

@main
struct LarkhandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(assistant: delegate.assistant, permissions: delegate.assistant.permissions, settings: delegate.assistant.settings)
        } label: {
            MenuIcon(assistant: delegate.assistant)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon changes with what Larkhand is doing.
struct MenuIcon: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject private var extras = Extras.shared

    var body: some View {
        if extras.micBadge && assistant.micOpen && assistant.phase == .idle {
            Image(systemName: "mic.circle.fill")
        } else {
            phaseIcon
        }
    }

    @ViewBuilder private var phaseIcon: some View {
        switch assistant.phase {
        case .listening: Image(systemName: "waveform.circle.fill")
        case .thinking, .acting: Image(systemName: "ellipsis.circle.fill")
        case .confirming: Image(systemName: "questionmark.circle.fill")
        case .paused: Image(systemName: "pause.circle")
        case .idle: Image(systemName: "waveform.circle")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Made up front so the menu bar has something to show from the first frame; started in didFinishLaunching.
    let assistant = Assistant()
    private var overlay: Overlay?
    private var windows: [String: NSWindow] = [:]

    func applicationDidFinishLaunching(_ note: Notification) {
        // Unit tests load the app as a host; they need none of this.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        // `Larkhand --ax-status`: reads, and changes nothing. Says what macOS reports for this exact copy.
        if CommandLine.arguments.contains("--ax-status") {
            let trusted = AXIsProcessTrusted()
            let works = Permissions.accessibilityWorks()
            var focusedName = "none"
            var value: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &value)
            if err == .success, let app = value as? NSObject, let name = (app.value(forKey: "localizedDescription") as? String) ?? (try? (app as AnyObject).value(forKey: "AXTitle")) as? String {
                focusedName = name
            }
            print("bundle: \(Bundle.main.bundleIdentifier ?? "none") path: \(Bundle.main.bundleURL.path)")
            print("AXIsProcessTrusted: \(trusted)  accessibilityWorks: \(works)  system-wide call: \(err.rawValue) (0 = success, -25211 = not allowed)")
            print("focused app seen: \(focusedName)")
            exit(works ? 0 : 1)
        }

        // Command-line test mode: Larkhand --run "open textedit" [--run …] [--yes]
        if ["--run", "--plan", "--bench", "--hear", "--find", "--listen"].contains(where: CommandLine.arguments.contains) {
            TestRunner.start()
            return
        }

        // One copy at a time.
        let mine = NSRunningApplication.current
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0 != mine }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }

        let a = assistant
        a.openCommandsWindow = { [weak self] in
            self?.show("commands", title: "What you can say", CommandsView(registry: a.registry))
        }
        a.openHistoryWindow = { [weak self] in
            self?.show("history", title: "Larkhand History", HistoryView(history: a.history))
        }
        a.openSettingsWindow = { [weak self] tab in
            self?.show("settings", title: "Larkhand Settings", SettingsView(settings: a.settings, permissions: a.permissions, tab: tab))
        }
        overlay = Overlay(assistant: a)
        a.start()
        // `--hands`: start hand control right away (only when asked for on the command line).
        if CommandLine.arguments.contains("--hands") { HandControl.shared.start() }

        // First launch (or anything still missing): show the Permissions page once.
        let p = a.permissions
        let needsSetup = !UserDefaults.standard.bool(forKey: "welcomed") || !p.canListen
        if !needsSetup { showHome() }
        if needsSetup {
            UserDefaults.standard.set(true, forKey: "welcomed")
            show("settings", title: "Larkhand Settings",
                 SettingsView(settings: a.settings, permissions: a.permissions, tab: .permissions))
        }
        if Extras.shared.howTo && !Extras.shared.howToShown {
            Extras.shared.howToShown = true
            show("howto", title: "Larkhand how-to", HowToView())
            windows["howto"]?.setContentSize(NSSize(width: 420, height: 300))
        }
    }

    /// Double-clicking the app (or its Desktop shortcut) while it's already running lands here.
    /// A menu bar app has no window of its own, so show Larkhand's panel in a window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHome()
        return false
    }

    func showHome() {
        let a = assistant
        show("home", title: "Larkhand", MenuView(assistant: a, permissions: a.permissions, settings: a.settings))
        windows["home"]?.setContentSize(NSSize(width: 340, height: 510))
    }

    private func show<V: View>(_ key: String, title: String, _ view: V) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = windows[key] {
            w.contentView = NSHostingView(rootView: view)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view)
        w.center()
        w.makeKeyAndOrderFront(nil)
        windows[key] = w
    }
}
