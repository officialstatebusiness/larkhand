import SwiftUI

struct HandSettingsView: View {
    @ObservedObject var control: HandControl

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Camera control", isOn: Binding(get: { control.running }, set: { $0 ? control.start() : control.stop() }))
                    .toggleStyle(.switch)
                Toggle("Practice only (show gestures, move and click nothing)", isOn: $control.practice)

                if control.running {
                    Text("\(control.paused ? "Paused · " : "")\(control.seen)\(control.lastGesture.isEmpty ? "" : " · last: \(control.lastGesture)")")
                        .font(.callout.monospacedDigit())
                }
                if !control.problem.isEmpty { Text(control.problem).font(.caption).foregroundStyle(.red) }

                Text("Point with one finger to move. Pinch to click, hold the pinch to right click. Pinch with an open hand and drag to scroll. Two fingers held starts listening. A fist held pauses. Thumbs up or down answers a question. Your mouse or trackpad always takes over.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("Arm movement")
                    Slider(value: $control.reach, in: 0.3...0.8)
                    Text(control.reach < 0.45 ? "Small" : control.reach > 0.62 ? "Large" : "Medium").frame(width: 56, alignment: .leading)
                }
                Toggle("Hold your finger still to click", isOn: $control.holdClick)
                Toggle("Move the pointer by turning your head", isOn: $control.headPointer)
                Toggle("Holding your head still clicks", isOn: $control.dwellClick).disabled(!control.headPointer)

                Divider()
                Text("Your own gestures: type anything you could say to Larkhand.").font(.caption)
                ForEach(HandControl.customGestures, id: \.key) { g in
                    HStack {
                        Text(g.title).frame(width: 160, alignment: .leading)
                        TextField("Does nothing", text: Binding(get: { control.actions[g.key] ?? "" },
                                                               set: { control.actions[g.key] = $0 }))
                            .textFieldStyle(.roundedBorder)
                    }
                }
                Button("Put the gestures back to normal") { control.actions = HandControl.defaultActions }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
