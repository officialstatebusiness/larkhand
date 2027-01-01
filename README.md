# Larkhand

<a href="https://github.com/officialstatebusiness/larkhand/releases/latest"><img src="art/preview.jpg" width="100%" alt="Larkhand: a blue lark singing on a gloved hand"></a>

**Run your Mac with your voice, your hands or your head. Free, open, and it stays on your Mac.**

A lark for the voice, a hand for the gestures. Larkhand lives in the menu bar. Hold Option and Space and talk, or turn on the wake word and say "Hey Larkhand".

## What you can say

- "open Notes", "switch to Finder", "move this window to the left"
- "set volume to 30", "what's the battery"
- "click Save", "type hello there", "scroll down"
- "create a folder called Recipes", "open my latest download"
- "set a timer for ten minutes", "what's 15 percent of 80"

Say "what can I say" in the app, or open its Commands window, for the full list.

## Hands and head

Turn on camera control to point with a finger, pinch to click or drag, and flick between desktops. You can also move the pointer with your head. It starts off, and there is a practice mode that clicks nothing.

## How it treats you

- Speech is understood on your Mac by default. Camera pictures stay on your Mac and are never saved.
- It goes online only when you ask for something that needs it, such as the weather or a web search.
- It asks before deleting, sending, quitting by force, or shutting down. That can't be switched off.
- It never types into password boxes, and deleting only ever means moving to the Trash.

## What you need

A Mac with Apple silicon (M1 or newer) and macOS 14 or newer. There is no Windows or Linux version, because Larkhand is built on the Mac's own speech and accessibility features. Loosely worded requests also need Apple Intelligence; everything else works without it.

## Get it

**[Download Larkhand for Mac](https://github.com/officialstatebusiness/larkhand/releases/latest/download/Larkhand.dmg)**, open it, and drag Larkhand into Applications.

The app isn't registered with Apple, so your Mac shows a warning the first time. Go to System Settings > Privacy & Security and choose Open Anyway. After installing a newer version, macOS may ask for its permissions again.

## Build it yourself

You need Xcode, which is free from Apple.

```bash
./build.sh
```

The app appears in the `build` folder. `./build.sh test` runs the tests. Be careful with `./build.sh flows`: it really operates your Mac.

The first time, macOS asks for Microphone, Speech Recognition and Accessibility. Camera is asked for only if you turn on camera control.

## Good to know

- Made-up names and noisy rooms can be misheard. Anything risky is asked first for that reason.
- The wake word keeps the microphone open while it is on, which uses some power. Holding the keys does not.
- Flicking between desktops is the newest part and may miss some flicks.
- Larkhand is a helper, not a certified assistive device.

## Licence

MIT, see [LICENSE](LICENSE). The hand, head and face tracking uses MediaPipe under Apache 2.0, see [the notices](Web/vendor/NOTICES.txt).
