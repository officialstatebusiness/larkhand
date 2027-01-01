import AppKit

/// Words for camera control, and for doing things to whatever you are pointing at.
enum GestureCommands {
    static var all: [Command] {
        [
            Command("hand.on", .larkhand, "Turn camera hand control on",
                    examples: ["turn on hand control", "start motion control"],
                    say: ["(turn on | start | enable) [the] (hand | hands | gesture | motion | camera) (control | controls | tracking)",
                          "(hand | gesture | motion) (control | controls | tracking) on"]) { _, _ in
                HandControl.shared.start()
                return Outcome(HandControl.shared.practice ? "Camera control is on, in practice mode." : "Camera control is on.")
            },
            Command("hand.off", .larkhand, "Turn camera hand control off",
                    examples: ["turn off hand control", "stop motion control"],
                    say: ["(turn off | stop | disable) [the] (hand | hands | gesture | motion | camera) (control | controls | tracking)",
                          "(hand | gesture | motion) (control | controls | tracking) off"]) { _, _ in
                HandControl.shared.stop()
                return Outcome("Camera control is off.")
            },
            Command("mouse.right", .clicking, "Right-click where the pointer is", risk: .changes,
                    examples: ["right click", "right click that"],
                    say: ["(right | secondary) click [it | this | here | there | that]"]) { _, ctx in
                try ctx.needAccessibility(for: "click")
                try await ctx.approve(.changes, "Right-click where the pointer is?")
                let p = HandControl.mouseLocation()
                for type in [CGEventType.rightMouseDown, .rightMouseUp] {
                    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .right)?.post(tap: .cghidEventTap)
                }
                return Outcome("Right-clicked.")
            },
            Command("mouse.open", .clicking, "Double-click what you are pointing at", risk: .changes,
                    examples: ["open this", "open that one"],
                    say: ["open (this | that | this one | that one)"]) { _, ctx in
                try ctx.needAccessibility(for: "open that")
                try await ctx.approve(.changes, "Open what the pointer is on?")
                let p = HandControl.mouseLocation()
                for count in Int64(1)...2 {
                    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                        e?.setIntegerValueField(.mouseEventClickState, value: count)
                        e?.post(tap: .cghidEventTap)
                    }
                    try await ctx.pause(0.06)
                }
                return Outcome("Opened.")
            },
        ]
    }
}
