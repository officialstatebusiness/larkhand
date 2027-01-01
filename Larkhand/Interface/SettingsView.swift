import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var permissions: Permissions
    @State var tab: Tab = .voice

    enum Tab: Hashable { case voice, hands, safety, shortcuts, permissions, extras }

    var body: some View {
        TabView(selection: $tab) {
            VoiceSettings(settings: settings).tabItem { Label("Voice", systemImage: "waveform") }.tag(Tab.voice)
            HandSettingsView(control: HandControl.shared).tabItem { Label("Hands & Motion", systemImage: "hand.raised") }.tag(Tab.hands)
            SafetySettings(settings: settings).tabItem { Label("Safety", systemImage: "checkmark.shield") }.tag(Tab.safety)
            ShortcutsView(shortcuts: MyCommands.shared).tabItem { Label("My Shortcuts", systemImage: "text.bubble") }.tag(Tab.shortcuts)
            PermissionsView(permissions: permissions).tabItem { Label("Permissions", systemImage: "lock.open") }.tag(Tab.permissions)
            ExtrasSettings(extras: Extras.shared).tabItem { Label("Extras", systemImage: "plus.circle") }.tag(Tab.extras)
        }
        .padding(18)
        .frame(width: 560, height: 560)
    }
}

struct VoiceSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Talking") {
                Picker("Hold to talk", selection: $settings.talkShortcut) {
                    ForEach(TalkShortcut.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Listen for the wake word “Larkhand”", isOn: $settings.wakeWordEnabled)
                Toggle("Only wake for “Hey Larkhand”", isOn: $settings.requireHey)
                    .disabled(!settings.wakeWordEnabled)
                LabeledContent("Wake word sensitivity") {
                    HStack {
                        Text("Strict").font(.caption)
                        Slider(value: $settings.wakeSensitivity, in: 0...1)
                        Text("Loose").font(.caption)
                    }
                }
                .disabled(!settings.wakeWordEnabled)
                LabeledContent("Pause that ends a command") {
                    HStack {
                        Slider(value: $settings.endOfSpeechPause, in: 0.6...2.5, step: 0.1)
                        Text(String(format: "%.1f s", settings.endOfSpeechPause)).monospacedDigit().frame(width: 44)
                    }
                }
                Toggle("Keep speech on this Mac (on-device recognition)", isOn: $settings.onDeviceOnly)
            }
            Section("Replies") {
                Toggle("Speak replies", isOn: $settings.speakReplies)
                Toggle("Play sounds", isOn: $settings.playSounds)
                Toggle("Turn spoken “comma”, “period”, “new line” into punctuation when typing", isOn: $settings.dictationPunctuation)
            }
        }
        .formStyle(.grouped)
    }
}

struct SafetySettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Ask before acting") {
                Picker("Confirm", selection: $settings.confirmLevel) {
                    ForEach(ConfirmLevel.allCases) { Text($0.title).tag($0) }
                }
                Text(settings.confirmLevel.detail).font(.caption).foregroundStyle(.secondary)
                Text("Deleting, sending, buying and system changes always ask, at every level. Larkhand never types into password fields.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Accept a spoken “yes” / “no”", isOn: $settings.spokenConfirm)
            }
            Section("Internet") {
                Picker("Search with", selection: $settings.searchEngine) {
                    ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Fetch data online without asking each time (weather, page summaries)", isOn: $settings.allowInternetFetch)
                TextField("Home place for weather", text: $settings.homePlace, prompt: Text("e.g. Austin"))
                Text("Larkhand only goes online when you ask. Weather comes from open-meteo.com; nothing about you is sent except the place name.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Apple Intelligence") {
                Toggle("Let Apple Intelligence help understand requests", isOn: $settings.useAppleIntelligence)
                Toggle("Answer general questions with Apple Intelligence", isOn: $settings.aiAnswersQuestions)
                    .disabled(!settings.useAppleIntelligence)
                LabeledContent("Status", value: AppleIntelligence.shared.status.label)
                Text("Runs on this Mac only. When it rewords a request, the result must be one of Larkhand's own commands, and anything that changes something is shown to you first. Answers can be wrong.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("History") {
                Toggle("Keep a history of commands on this Mac", isOn: $settings.keepHistory)
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionsView: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Larkhand uses only the permissions macOS asks you for. Nothing is bypassed, and you can turn any of them off in System Settings › Privacy & Security.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            row(.microphone, "To hear you.")
            row(.speech, "To turn speech into text (on this Mac when on-device is on).")
            row(.accessibility, "To click, type, press keys, read selections and move windows.")
            row(.automation, "To ask Finder for the selected files and System Events for sleep / dark mode. macOS asks the first time.")
            row(.screen, "Optional: to read text anywhere on screen and click things in apps that hide their buttons (games, Steam). Nothing is recorded or saved.")
            if permissions.accessibility != .granted {
                AccessibilityRepair(permissions: permissions)
            }
            Spacer()
            Text("Changes take effect straight away — no restart needed.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ p: Permission, _ why: String) -> some View {
        let status = permissions.status(p)
        return HStack(alignment: .top) {
            Image(systemName: status == .granted ? "checkmark.circle.fill" : (status == .denied ? "xmark.circle.fill" : "circle.dashed"))
                .foregroundStyle(status == .granted ? .green : (status == .denied ? .red : .secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).font(.headline)
                Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(status.label).font(.caption).foregroundStyle(.secondary)
            if status != .granted {
                Button(status == .denied ? "Open Settings" : "Allow") { permissions.request(p) }
            }
        }
    }
}

/// Shown while Accessibility isn't working: the usual cause is a switch that belongs to an older build.
struct AccessibilityRepair: View {
    @ObservedObject var permissions: Permissions
    @State private var note = ""
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if permissions.accessibilityLostAfterUpdate {
                Text("Larkhand was updated, and macOS turned its Accessibility permission off for the new version.").font(.callout.weight(.semibold))
            }
            Text("Already switched on in System Settings, but still “Not allowed”?").font(.callout.weight(.semibold))
            Text("Then macOS is holding an outdated entry from an older build of Larkhand. Repair removes only Larkhand's own entry and asks again; then switch Larkhand on once more.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Repair Accessibility…") { asking = true }
                if !note.isEmpty { Text(note).font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .confirmationDialog("Remove Larkhand's Accessibility entry and ask again?", isPresented: $asking) {
            Button("Repair") { note = permissions.repairAccessibility() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This only affects Larkhand. You'll switch it on again in the list that opens.")
        }
    }
}

struct ShortcutsView: View {
    @ObservedObject var shortcuts: MyCommands
    @State private var trigger = ""
    @State private var action = ""
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Say a short phrase, and Larkhand runs your own list of commands. Example: “good morning” → open Mail then open Calendar. You can also say: when I say good morning, do open Mail then open Calendar.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(shortcuts.shortcuts) { s in
                    HStack {
                        Text("“\(s.trigger)”").bold()
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(s.action)
                        Spacer()
                        Button(role: .destructive) { shortcuts.remove(id: s.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                if shortcuts.shortcuts.isEmpty { Text("No shortcuts yet.").foregroundStyle(.secondary) }
            }
            HStack {
                TextField("When I say…", text: $trigger)
                TextField("…do (any Larkhand command, chain with “then”)", text: $action)
                Button("Add") {
                    switch shortcuts.add(trigger: trigger, action: action) {
                    case .success: note = ""; trigger = ""; action = ""
                    case .failure(.actionNotUnderstood): note = "Larkhand doesn't understand that action. Try it in the menu's text box first."
                    case .failure(.loops): note = "A shortcut can't run itself."
                    case .failure(.empty): note = "Fill in both boxes."
                    }
                }
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.red) }
            Text("Shortcuts only run Larkhand's normal commands, so every confirmation still applies.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct HistoryView: View {
    @ObservedObject var history: History

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Recent commands").font(.headline)
                Spacer()
                Button("Clear") { history.clear() }.disabled(history.entries.isEmpty)
            }
            if history.entries.isEmpty {
                Spacer()
                Text("Nothing yet. Things you ask Larkhand will appear here (stored only on this Mac).")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(history.entries) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Image(systemName: e.ok ? "checkmark.circle" : "exclamationmark.circle")
                                .foregroundStyle(e.ok ? .green : .orange)
                            Text("“\(e.heard)”").font(.body)
                            Spacer()
                            Text(e.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(e.result).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 520, minHeight: 380)
    }
}

struct CommandsView: View {
    let registry: CommandRegistry
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter", text: $filter).textFieldStyle(.roundedBorder)
            List {
                ForEach(CommandGroup.allCases) { group in
                    let items = registry.commands.filter { $0.group == group && matches($0) }
                    if !items.isEmpty {
                        Section(group.rawValue) {
                            ForEach(items) { c in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(c.summary).font(.body)
                                        if c.risk == .risky {
                                            Text("asks first").font(.caption2).padding(.horizontal, 5)
                                                .background(Color.orange.opacity(0.2), in: Capsule())
                                        }
                                    }
                                    Text(c.examples.map { "“\($0)”" }.joined(separator: "   "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Text("Chain commands with “then”: “open Notes then type shopping list”.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(minWidth: 560, minHeight: 480)
    }

    private func matches(_ c: Command) -> Bool {
        guard !filter.isEmpty else { return true }
        let f = filter.lowercased()
        return c.summary.lowercased().contains(f) || c.examples.contains { $0.lowercased().contains(f) }
    }
}
