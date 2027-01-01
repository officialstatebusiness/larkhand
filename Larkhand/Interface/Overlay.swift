import AppKit
import SwiftUI
import Combine

/// The floating indicator at the bottom of the screen: shows when Larkhand is listening,
/// thinking or working, what it heard, the result, and (when needed) Yes / No buttons.
/// It never takes keyboard focus away from the app you're working in.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private var bag: Set<AnyCancellable> = []
    private var hideLater: DispatchWorkItem?

    init(assistant: Assistant) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
                        styleMask: [.nonactivatingPanel, .borderless],
                        backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.becomesKeyOnlyIfNeeded = true
        let host = NSHostingView(rootView: OverlayView(assistant: assistant))
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        assistant.$phase.combineLatest(assistant.$reply, assistant.$confirmation)
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, reply, confirmation in
                self?.update(phase: phase, reply: reply, confirming: confirmation != nil)
            }
            .store(in: &bag)
    }

    private func update(phase: Assistant.Phase, reply: String, confirming: Bool) {
        hideLater?.cancel()
        switch phase {
        case .listening, .thinking, .acting, .confirming:
            show(interactive: confirming)
        case .idle, .paused:
            if reply.isEmpty { panel.orderOut(nil); return }
            show(interactive: false)
            let item = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            hideLater = item
            DispatchQueue.main.asyncAfter(deadline: .now() + max(3, Double(reply.count) / 18), execute: item)
        }
    }

    private func show(interactive: Bool) {
        panel.ignoresMouseEvents = !interactive
        guard let screen = NSScreen.main else { return }
        let size = panel.frame.size
        let area = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.minY + 40))
        panel.orderFrontRegardless()
    }
}

struct OverlayView: View {
    @ObservedObject var assistant: Assistant

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    StatusOrb(phase: assistant.phase, level: assistant.level)
                    Text(assistant.phase == .idle || assistant.phase == .paused ? (assistant.replyOK ? "Larkhand" : "Larkhand — couldn't do that") : assistant.phase.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if assistant.phase == .acting {
                        Text("Esc to stop").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                if let c = assistant.confirmation {
                    Text(c.question).font(.system(size: 15, weight: .semibold))
                    if let d = c.detail { Text(d).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3) }
                    HStack {
                        Text("Say “yes” or “no”").font(.system(size: 11)).foregroundStyle(.tertiary)
                        Spacer()
                        Button("No") { assistant.answer(false) }.keyboardShortcut(.cancelAction)
                        Button("Yes") { assistant.answer(true) }.buttonStyle(.borderedProminent)
                    }
                } else if assistant.phase == .listening || assistant.phase == .thinking || assistant.phase == .acting {
                    Text(assistant.words.isEmpty ? "Go ahead…" : "“\(assistant.words)”")
                        .font(.system(size: 15))
                        .lineLimit(3)
                    if !assistant.progressNote.isEmpty {
                        Text(assistant.progressNote).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                } else {
                    Text(assistant.reply).font(.system(size: 14)).lineLimit(4)
                }
            }
            .padding(14)
            .frame(width: 440, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(assistant.phase == .listening ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.1), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        }
        .frame(width: 460, height: 150)
    }
}

/// A round light: pulses with your voice while listening, spins while working.
struct StatusOrb: View {
    let phase: Assistant.Phase
    let level: Float

    var color: Color {
        switch phase {
        case .listening: return .accentColor
        case .thinking, .acting: return .orange
        case .confirming: return .yellow
        case .paused: return .gray
        case .idle: return .green
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.25))
                .frame(width: 22, height: 22)
                .scaleEffect(phase == .listening ? 1 + CGFloat(level) * 0.6 : 1)
                .animation(.easeOut(duration: 0.08), value: level)
            Circle().fill(color).frame(width: 12, height: 12)
        }
        .frame(width: 26, height: 26)
    }
}
