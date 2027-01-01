import SwiftUI

/// What opens from the menu bar icon.
struct MenuView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var permissions: Permissions
    @ObservedObject var settings: Settings
    @State private var typed = ""
    @ObservedObject private var hands = HandControl.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                StatusOrb(phase: assistant.phase, level: assistant.level)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Larkhand").font(.headline)
                    Text(statusLine).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !permissions.canListen || permissions.accessibility != .granted {
                PermissionNudge(permissions: permissions, assistant: assistant)
            }

            HStack {
                Button {
                    assistant.talkPressed(hold: false)
                } label: {
                    Label(assistant.phase == .listening ? "Listening…" : "Talk", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(assistant.phase == .listening || assistant.phase == .acting)

                Button {
                    assistant.phase == .paused ? assistant.resume() : assistant.killSwitch()
                } label: {
                    Label(assistant.phase == .paused ? "Resume" : "Stop all", systemImage: assistant.phase == .paused ? "play.fill" : "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .tint(assistant.phase == .paused ? .green : .red)
            }

            Text("Hold \(settings.talkShortcut.title) to talk\(settings.wakeWordEnabled ? ", or say “\(settings.requireHey ? "Hey " : "")Larkhand”" : ""). \(assistant.talkShortcutOK ? "" : "(That shortcut is taken by another app — pick another in Settings.)")  Kill switch: ⌃⌥ Esc.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            TextField("Or type a command and press Return", text: $typed)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    let t = typed
                    typed = ""
                    assistant.submitTyped(t)
                }

            if !assistant.words.isEmpty || !assistant.reply.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !assistant.words.isEmpty { Text("“\(assistant.words)”").font(.callout) }
                    if !assistant.reply.isEmpty {
                        Text(assistant.reply).font(.callout)
                            .foregroundStyle(assistant.replyOK ? Color.primary : Color.red)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            Toggle("Listen for “Larkhand”", isOn: $settings.wakeWordEnabled)
                .toggleStyle(.switch).controlSize(.small)
            Toggle("Keep listening after a command", isOn: $settings.followUp)
                .toggleStyle(.switch).controlSize(.small)
            HStack {
                Toggle("Hand and motion control", isOn: Binding(get: { hands.running }, set: { $0 ? hands.start() : hands.stop() }))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("Set up…") { assistant.showSettings(tab: .hands) }.controlSize(.small)
            }
            if hands.running {
                Text("\(hands.practice ? "Practice mode · " : "")\(hands.paused ? "Paused" : hands.seen)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()
            HStack {
                Button("Commands") { assistant.showCommands() }
                Button("History") { assistant.showHistory() }
                Button("Settings") { assistant.showSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 340)
    }

    private var statusLine: String {
        if assistant.phase == .idle && settings.wakeWordEnabled && permissions.canListen { return "Listening for “Larkhand”" }
        return assistant.phase.label
    }
}

struct PermissionNudge: View {
    @ObservedObject var permissions: Permissions
    let assistant: Assistant

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(permissions.accessibilityLostAfterUpdate ? "Larkhand was updated: re-enable Accessibility" : "Some permissions are still needed",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold)).foregroundStyle(.orange)
            ForEach([Permission.microphone, .speech, .accessibility]) { p in
                if permissions.status(p) != .granted {
                    HStack {
                        Text(p.title).font(.caption)
                        Spacer()
                        Button("Allow…") { permissions.request(p) }.controlSize(.small)
                        if p == .accessibility {
                            Button("Repair…") { assistant.showSettings(tab: .permissions) }.controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}
