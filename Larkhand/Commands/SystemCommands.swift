import AppKit
import Carbon.HIToolbox

enum SystemCommands {
    static var all: [Command] {
        [
            // MARK: Volume
            Command("vol.set", .system, "Set the volume (0–100)",
                    examples: ["set volume to 40", "volume 70 percent", "volume to half"],
                    say: ["(set | change | turn | put) [the] (volume | sound) (to | at) {n:number}",
                          "(volume | sound) [to | at] {n:number}"]) { s, _ in
                let n = max(0, min(100, s.number("n") ?? 50))
                try SoundLevel.set(n)
                return Outcome("Volume \(n)%.")
            },
            Command("vol.up", .system, "Turn the volume up",
                    examples: ["volume up", "turn it up by 20", "louder"],
                    say: ["(turn up | raise | increase | bump up) [the] (volume | sound) [by {n:number}]",
                          "turn [the] (volume | sound | it) up [by {n:number}]",
                          "(volume | sound) up [by {n:number}]",
                          "[a bit | a little] louder", "make it louder"]) { s, _ in
                let now = try SoundLevel.get()
                let next = min(100, now + (s.number("n") ?? 10))
                try SoundLevel.set(next)
                return Outcome("Volume \(next)%.")
            },
            Command("vol.down", .system, "Turn the volume down",
                    examples: ["volume down", "turn it down by 20", "quieter"],
                    say: ["(turn down | lower | decrease | reduce) [the] (volume | sound) [by {n:number}]",
                          "turn [the] (volume | sound | it) down [by {n:number}]",
                          "(volume | sound) down [by {n:number}]",
                          "[a bit | a little] (quieter | softer)", "make it (quieter | softer)"]) { s, _ in
                let now = try SoundLevel.get()
                let next = max(0, now - (s.number("n") ?? 10))
                try SoundLevel.set(next)
                return Outcome("Volume \(next)%.")
            },
            Command("vol.mute", .system, "Mute the sound",
                    examples: ["mute", "mute the sound"],
                    say: ["mute [the] [sound | volume | audio | computer | mac]",
                          "turn [the] (sound | volume | audio) off", "turn off [the] (sound | volume | audio)"]) { _, _ in
                try SoundLevel.setMuted(true)
                return Outcome("Muted.")
            },
            Command("vol.unmute", .system, "Unmute the sound",
                    examples: ["unmute"],
                    say: ["unmute [the] [sound | volume | audio | computer | mac]",
                          "turn [the] (sound | volume | audio) [back] on", "turn on [the] (sound | volume | audio)"]) { _, _ in
                try SoundLevel.setMuted(false)
                return Outcome("Sound is on, at \((try? SoundLevel.get()) ?? 0)%.")
            },
            Command("vol.get", .system, "Say the current volume",
                    examples: ["what's the volume"],
                    say: ["(what's | what is) [the] (volume | sound level)", "how loud is it"]) { _, _ in
                let muted = (try? SoundLevel.isMuted()) ?? false
                return Outcome(muted ? "Sound is muted." : "Volume is \(try SoundLevel.get())%.")
            },

            // MARK: Brightness
            Command("bright.set", .system, "Set screen brightness (built-in display)",
                    examples: ["set brightness to 60", "brightness 30 percent"],
                    say: ["(set | change | turn | put) [the] [screen | display] brightness (to | at) {n:number}",
                          "[screen] brightness [to | at] {n:number}"]) { s, _ in
                let n = max(0, min(100, s.number("n") ?? 50))
                try await Brightness.set(percent: n)
                return Outcome("Brightness about \(n)%.")
            },
            Command("bright.up", .system, "Make the screen brighter",
                    examples: ["brighter", "turn up the brightness"],
                    say: ["(turn up | raise | increase) [the] [screen | display] brightness [by {n:number}]",
                          "[screen] brightness up [by {n:number}]", "[a bit | a little] brighter",
                          "make [the | it] [screen | display] brighter"]) { s, _ in
                let steps = s.number("n").map { max(1, Int((Double($0) / 100 * 16).rounded())) } ?? 2
                try await Brightness.step(up: true, times: steps)
                return Outcome("Brighter.")
            },
            Command("bright.down", .system, "Make the screen dimmer",
                    examples: ["dimmer", "dim the screen", "turn down the brightness"],
                    say: ["(turn down | lower | decrease | reduce) [the] [screen | display] brightness [by {n:number}]",
                          "[screen] brightness down [by {n:number}]", "[a bit | a little] (dimmer | darker)",
                          "dim [the] (screen | display)", "make [the | it] [screen | display] (dimmer | darker)"]) { s, _ in
                let steps = s.number("n").map { max(1, Int((Double($0) / 100 * 16).rounded())) } ?? 2
                try await Brightness.step(up: false, times: steps)
                return Outcome("Dimmer.")
            },

            // MARK: Media
            Command("media.playPause", .system, "Play or pause music and video",
                    examples: ["play", "pause the music", "resume"],
                    say: ["(play | pause | resume | unpause) [the] [music | song | track | video | audio | podcast]",
                          "(play | pause) it"]) { _, _ in
                try Keyboard.tap(.playPause)
                return Outcome("Done.")
            },
            Command("media.next", .system, "Next track",
                    examples: ["next song", "skip"],
                    say: ["(next | skip) [the] [song | track]", "skip [this] [song | track]"]) { _, _ in
                try Keyboard.tap(.next)
                return Outcome("Next.")
            },
            Command("media.previous", .system, "Previous track",
                    examples: ["previous song"],
                    say: ["(previous | last | go back a) (song | track)"]) { _, _ in
                try Keyboard.tap(.previous)
                return Outcome("Previous.")
            },

            // MARK: Info
            Command("info.battery", .reading, "Battery level",
                    examples: ["what's my battery"],
                    say: ["(what's | what is | how's | how is) [my | the] battery [level | percentage | life]",
                          "how much battery [is left | do i have | left]", "battery [level | status | percentage]"]) { _, _ in
                guard let b = Battery.summary() else { return Outcome("This Mac doesn't have a battery.") }
                return Outcome("Battery is at \(b).")
            },
            Command("info.time", .reading, "The time",
                    examples: ["what time is it"],
                    say: ["what time is it", "(what's | what is) the time", "time [please]", "tell me the time"]) { _, _ in
                Outcome("It's \(Date().formatted(date: .omitted, time: .shortened)).")
            },
            Command("info.date", .reading, "Today's date",
                    examples: ["what's the date"],
                    say: ["(what's | what is) [the | today's] date [today]", "what day is it [today]", "what's today"]) { _, _ in
                Outcome("Today is \(Date().formatted(date: .complete, time: .omitted)).")
            },

            // MARK: System state (always confirmed)
            Command("sys.dark", .system, "Turn dark mode on, off, or toggle it", risk: .risky,
                    examples: ["turn on dark mode", "switch to light mode"],
                    say: ["(turn on | enable | switch to | use | go to) dark mode", "dark mode on",
                          "(turn off | disable) dark mode", "dark mode off",
                          "(turn on | enable | switch to | use | go to) light mode", "toggle dark mode"]) { s, ctx in
                let keys = s.utterance.keys
                let want: Bool? = keys.contains("toggle") ? nil
                    : keys.contains("light") ? false
                    : (keys.contains("off") || keys.contains("disable")) ? false : true
                let label = want.map { $0 ? "Turn on dark mode" : "Switch to light mode" } ?? "Toggle dark mode"
                try await ctx.approve(.risky, "\(label)?")
                let now = try Power.setDarkMode(want)
                return Outcome(now ? "Dark mode is on." : "Light mode is on.")
            },
            Command("sys.lock", .system, "Lock the screen", risk: .changes,
                    examples: ["lock the screen"],
                    say: ["lock [the | my] (screen | computer | mac)"]) { _, ctx in
                try await ctx.approve(.changes, "Lock the screen?")
                try Power.lockScreen()
                return Outcome("Locking.")
            },
            Command("sys.sleep", .system, "Put the Mac to sleep", risk: .risky,
                    examples: ["put the computer to sleep"],
                    say: ["put [the | my] (computer | mac) to sleep", "sleep [the | my] (computer | mac)",
                          "(computer | mac) (go to sleep | sleep)"]) { _, ctx in
                try await ctx.approve(.risky, "Put the Mac to sleep?")
                try Power.sleepNow()
                return Outcome("Good night.")
            },
            Command("sys.restart", .system, "Restart the Mac", risk: .risky,
                    examples: ["restart the computer"],
                    say: ["(restart | reboot) [the | my] [computer | mac]"]) { _, ctx in
                try await ctx.approve(.risky, "Restart the Mac?", detail: "Apps will be asked to save and quit.")
                try Power.restart()
                return Outcome("Restarting.")
            },
            Command("sys.shutdown", .system, "Shut down the Mac", risk: .risky,
                    examples: ["shut down the computer"],
                    say: ["(shut down | shutdown | power off | turn off) [the | my] (computer | mac)", "shut down"]) { _, ctx in
                try await ctx.approve(.risky, "Shut down the Mac?", detail: "Apps will be asked to save and quit.")
                try Power.shutDown()
                return Outcome("Shutting down.")
            },
            Command("sys.logout", .system, "Log out", risk: .risky,
                    examples: ["log out"],
                    say: ["(log | sign) (out | off) [of] [the | my] [computer | mac | account]"]) { _, ctx in
                try await ctx.approve(.risky, "Log out of this Mac?", detail: "Apps will be asked to save and quit.")
                try Power.logOut()
                return Outcome("Logging out.")
            },
            Command("sys.screenshot", .system, "Take a screenshot (saved where macOS saves them)",
                    examples: ["take a screenshot"],
                    say: ["(take | grab | capture) a screenshot", "(take | grab) a (picture | shot) of the screen",
                          "screenshot", "capture [the] screen"]) { _, _ in
                try Keyboard.press(KeyCombo.make(kVK_ANSI_3, [.maskCommand, .maskShift], "screenshot"))
                return Outcome("Screenshot taken.")
            },
        ]
    }
}
