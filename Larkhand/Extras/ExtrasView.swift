import SwiftUI
import AppKit

struct ExtrasSettings: View {
    @ObservedObject var extras: Extras
    @State private var clearing = false
    @State private var cleared = ""
    @State private var chosenApp = ""

    var body: some View {
        Form {
            Section("Voice") {
                Toggle("One word pauses microphone and camera", isOn: $extras.pauseWordOn)
                if extras.pauseWordOn {
                    TextField("The word", text: $extras.pauseWord)
                    Text(extras.activePauseWord == nil ? "Use one word of four letters or more, not Larkhand's name."
                         : "Heard only while the microphone is listening. Come back with the Resume button or your talk shortcut.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Dictation: “start dictation” types what you say", isOn: $extras.dictation)
                Text("Types into the app in front until “stop dictation”, Esc, a minute of quiet, or you switch apps. Never into password fields, and it never presses Return.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("“Ask local …” asks the model on this Mac", isOn: $extras.localAsk)
                Text("Answers are only shown and spoken. They never make Larkhand do anything.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Let the model on this Mac pick a command for words Larkhand doesn't know", isOn: $extras.localPick)
                Text("It can only choose one of Larkhand's own commands, and anything that changes something asks first. It never deletes, goes online or touches passwords. With “Ask local” on as well, a question is answered in words. Nothing leaves this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("More voice words") {
                Toggle("“That's not what I said” undoes the last action", isOn: $extras.undoWord)
                Text("Only volume, window moves, typing, switching apps and play/pause. Anything else is left alone.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("“Voice note …” saves your words to a text file", isOn: $extras.voiceNotes)
                if extras.voiceNotes {
                    HStack {
                        Text(extras.noteFolderPath.isEmpty ? "No folder chosen yet" : extras.noteFolderPath)
                            .font(.caption).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose folder…") { chooseFolder() }
                    }
                }
                Toggle("“Say that again” repeats the last reply out loud", isOn: $extras.sayAgain)
                Toggle("“What did you hear” shows the words heard before", isOn: $extras.whatHeard)
                Toggle("Short window words: “snap left”, “save my layout”, “restore my layout”", isOn: $extras.layouts)
            }
            Section("Everyday helpers") {
                Toggle("Shopping and to-do lists by voice", isOn: $extras.lists)
                Text("“Add milk to my shopping list”, “tick off milk”, “read my to-do list”, “remove ticked items”. Kept in a file on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("“Where was I” reopens the last document or web page", isOn: $extras.whereWasI)
                Text("Uses what Larkhand opened itself and the Mac's recent documents. The screen is not watched.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("“Word count” gives words and reading time for selected text", isOn: $extras.wordCount)
                Toggle("Show sums and unit conversions on a small card", isOn: $extras.sumCard)
                Toggle("Privacy curtain: “cover my screen”, “uncover”", isOn: $extras.curtain)
                Text("With camera control on, an open hand held still with fingers up (about 1½ seconds) covers and uncovers. Click or Esc also uncovers. \(Curtain.note)")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Stretch and eye-rest reminder", isOn: $extras.nudge)
                if extras.nudge {
                    Picker("Every", selection: $extras.nudgeMinutes) {
                        ForEach([20, 30, 45, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                }
            }
            Section("Presenting and finding") {
                Toggle("Presentation mode: “start presenting”, “next slide”, “previous slide”", isOn: $extras.presentWords)
                Text("While presenting, a hand flick to the left turns forward, to the right back. No sounds or spoken replies. “Stop presenting” says how long you took.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("“Find my pointer” flashes a ring around it", isOn: $extras.findPointer)
                Toggle("“Clip this” saves the selected text to a file", isOn: $extras.saveSelection)
                if extras.saveSelection && !extras.voiceNotes {
                    HStack {
                        Text(extras.noteFolderPath.isEmpty ? "No folder chosen yet" : extras.noteFolderPath)
                            .font(.caption).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose folder…") { chooseFolder() }
                    }
                }
                Toggle("“What's switched on” lists the extras you turned on", isOn: $extras.whatsOn)
                Toggle("“How do I …” shows what to say", isOn: $extras.howDoI)
            }
            Section("Showing and quiet") {
                Toggle("Show running timers and reminders on a small card", isOn: $extras.timerCard)
                Toggle("Show a microphone in the menu bar while it is open", isOn: $extras.micBadge)
                Toggle("Quiet at night (no sounds, no spoken replies)", isOn: $extras.quietNight)
                if extras.quietNight {
                    Picker("From", selection: $extras.quietFrom) { hours }
                    Picker("Until", selection: $extras.quietUntil) { hours }
                    Text("Timers and things you ask to have read aloud still speak.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Camera") {
                Toggle("Tip your head towards a shoulder to scroll", isOn: $extras.tiltScroll)
                Text("Right shoulder moves down the page, left moves up. Needs camera control on; practice mode only shows it.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Sound gesture: thumb, index and little finger up", isOn: $extras.mediaGesture)
                Text("Hold still to play or pause; move the hand up or down for the volume.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Raise to start: hands do nothing until an open hand is held still", isOn: $extras.raiseToStart)
                Text("Off again after your hand has been out of view for 5 seconds. Good for talking with your hands or presenting.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Pinch to drag: hold a pinch, move, open to drop", isOn: $extras.pinchDrag)
                Text("A long pinch that does not move is still a right click, given when you let go.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Fine pointing: a slow hand moves the pointer less", isOn: $extras.finePointer)
                Toggle("Edge scroll: rest the pointer at a screen edge", isOn: $extras.edgeScroll)
                Toggle("Easy pinch: fingers need not meet so closely", isOn: $extras.easyPinch)
                Toggle("Click magnet: a click just beside a button lands on it", isOn: $extras.clickMagnet)
                Toggle("Open mouth to click (open wide and hold a moment)", isOn: $extras.mouthClick)
                Toggle("Second screen: turn your head to point on it", isOn: $extras.headPicksScreen)
                Toggle("Eye pointing: the pointer follows your eyes when no hand is pointing (rough)", isOn: $extras.eyePointing)
                if extras.eyePointing {
                    EyeRow()
                    Toggle("Eye pointing rests while you look away", isOn: $extras.lookAwayRests)
                    if extras.lookAwayRests {
                        Text("Uses how you sat while teaching it your eyes. Taught before 26 December? Teach it once more.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Learned flicks: ignore the movements you didn't mean", isOn: $extras.learnedFlicks)
                if extras.learnedFlicks { FlickRow() }
                Toggle("Hand zoom: three fingers up, move nearer or farther", isOn: $extras.handZoom)
                if extras.handZoom { ZoomRow() }
                Toggle("Swipe between desktops: flick an open hand left or right", isOn: $extras.deskSwipe)
                if extras.deskSwipe {
                    Text("Needs Mission Control's usual Control + arrow keys. One finger moves the pointer, so swipe with an open hand. It still misses some swipes and now and then goes the wrong way.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Practice swipes: a one-minute screen showing which swipes were caught", isOn: $extras.swipePractice)
                if extras.swipePractice { PracticeRow() }
                Toggle("Different gesture words for different apps", isOn: $extras.perAppGestures)
                if extras.perAppGestures { appSets }
                Toggle("Your own hand shapes: hold one to say its words", isOn: $extras.handShapes)
                if extras.handShapes { ShapeRows() }
            }
            Section("Help and records") {
                Toggle("Show a short how-to next time Larkhand opens", isOn: $extras.howTo)
                Toggle("Accept “clear logs” by voice (asks first)", isOn: $extras.clearLogsVoice)
                HStack {
                    Button("Clear logs…") { clearing = true }
                    Text(cleared).font(.caption)
                }
                Text("Your command history and the hand-tracking numbers stay on this Mac. Clearing moves both files to the Trash.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear Larkhand's history and tracking log?", isPresented: $clearing) {
            Button("Move to Trash") {
                Extras.clearLogs()
                cleared = "Cleared."
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use this folder"
        if panel.runModal() == .OK, let url = panel.url { extras.noteFolderPath = url.path }
    }

    private var hours: some View {
        ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
    }

    @ViewBuilder private var appSets: some View {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { a in a.bundleIdentifier.map { (id: $0, name: a.localizedName ?? $0) } }
            .filter { extras.appGestures[$0.id] == nil }
            .sorted { $0.name < $1.name }
        HStack {
            Picker("Add an open app", selection: $chosenApp) {
                Text("Choose…").tag("")
                ForEach(running, id: \.id) { Text($0.name).tag($0.id) }
            }
            Button("Add") { extras.appGestures[chosenApp] = [:]; chosenApp = "" }.disabled(chosenApp.isEmpty)
        }
        ForEach(extras.appGestures.keys.sorted(), id: \.self) { app in
            DisclosureGroup(Self.name(app)) {
                ForEach(HandControl.customGestures, id: \.key) { g in
                    TextField(g.title, text: Binding(get: { extras.appGestures[app]?[g.key] ?? "" },
                                                     set: { extras.appGestures[app]?[g.key] = $0 }),
                              prompt: Text("Same as normal"))
                }
                Button("Remove this app", role: .destructive) { extras.appGestures[app] = nil }
            }
        }
        Text("Empty means the normal words. Type “nothing” to switch a gesture off in that app.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private static func name(_ identifier: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)?.deletingPathExtension().lastPathComponent ?? identifier
    }
}

struct HowToView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Getting started").font(.title2.weight(.semibold))
            Text("Talk: hold your talk shortcut, or say “Larkhand”, then say what you want. “What can you do” lists everything.")
            Text("Hands: turn on camera control. Point to move, pinch to click, hold a fist to pause. Start in practice mode.")
            Text("Stop: ⌃⌥ Esc stops everything at once. Esc stops the action in progress.")
            Text("Extras: the optional switches are in Settings › Extras.")
            Text("Everything runs on this Mac unless you ask for something online.").foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 420, alignment: .leading)
    }
}

/// The taught shapes, and the form to teach another.
private struct ShapeRows: View {
    @ObservedObject private var hands = HandControl.shared
    @State private var name = ""
    @State private var words = ""

    var body: some View {
        ForEach(hands.shapes) { shape in
            HStack {
                Text(shape.name)
                Text(shape.words.isEmpty ? "does nothing" : "“\(shape.words)”").foregroundStyle(.secondary)
                Spacer()
                Button("Forget") { hands.forget(shape) }.controlSize(.small)
            }
        }
        TextField("Name, for example “horns”", text: $name)
        TextField("What it says, for example “open calculator”", text: $words)
        HStack {
            Button("Teach this shape") { hands.teach(name: name, words: words) }
                .disabled(!hands.running)
            Text(hands.running ? hands.teaching : "Turn hand control on to teach a shape.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct EyeRow: View {
    @ObservedObject private var hands = HandControl.shared

    var body: some View {
        HStack {
            Button("Teach it your eyes") { hands.learnEyes() }.disabled(!hands.running)
            Button("Stop") { hands.stopLearningEyes() }
            Text(hands.running ? hands.eyeStatus : "Turn hand control on first.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PracticeRow: View {
    @ObservedObject private var hands = HandControl.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Start practice") { hands.startSwipePractice() }.disabled(!hands.running)
                Button("Forget saved practice") { hands.trialStore.forget() }
            }
            Text(hands.running ? "Saves where your hand was, as numbers, on this Mac. No pictures." : "Turn hand control on first.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ZoomRow: View {
    @ObservedObject private var hands = HandControl.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Fit zoom to your hand") { hands.learnZoom() }.disabled(!hands.running)
                Button("Stop") { hands.stopLearningZoom() }
                Button("Forget") { hands.forgetZoom() }
            }
            Text(hands.running ? hands.zoomStatus : "Turn hand control on first.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct FlickRow: View {
    @ObservedObject private var hands = HandControl.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Teach it your flicks") { hands.learnFlicks() }.disabled(!hands.running)
                Button("Stop") { hands.stopLearningFlicks() }
                Button("Forget") { hands.forgetFlicks() }
            }
            Text(hands.running ? hands.flickStatus : "Turn hand control on first.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
