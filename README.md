# Larkhand

<a href="https://github.com/officialstatebusiness/larkhand/releases/latest"><img src="art/preview.jpg" width="100%" alt="Larkhand: a blue lark singing on a gloved hand"></a>

**Run your computer with your voice, your hands or your head. Free and open, for Mac, Windows and Linux.**

This page describes the Mac version first. The [Windows and Linux versions](#larkhand-for-windows-and-linux) are new and do less.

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

A Mac with Apple silicon (M1 or newer) and macOS 14 or newer. There are [Windows and Linux versions](#larkhand-for-windows-and-linux) too, with a few things missing. Loosely worded requests also need Apple Intelligence; everything else works without it.

## Get it

**[Download Larkhand for Mac](https://github.com/officialstatebusiness/larkhand/releases/latest/download/Larkhand.dmg)**, open it, and drag Larkhand into Applications.

The app isn't registered with Apple, so your Mac shows a warning the first time. Go to System Settings > Privacy & Security and choose Open Anyway. After installing a newer version, macOS may ask for its permissions again.

## Larkhand for Windows and Linux

Larkhand also runs on Windows and Linux. It understands the same sentences as the Mac version, and it treats you the same way: it asks before anything that may not be undoable, it never types into password boxes, and deleting only ever means the Recycle Bin or the Trash.

These two versions are new. They pass their checks on GitHub's test computers, but nobody has tried them on an everyday Windows or Linux computer yet, and a real microphone and camera haven't been tested there. If something is off, [tell us](https://github.com/officialstatebusiness/larkhand/issues).

### Windows

You need Windows 10 (version 1809 or newer) or Windows 11, on a 64-bit Intel or AMD computer.

1. **[Download Larkhand for Windows](https://github.com/officialstatebusiness/larkhand/releases/latest/download/Larkhand-Windows.zip)** and unpack it.
2. Open `Larkhand.exe`. The app isn't signed, so Windows shows a warning the first time. Choose More info, then Run anyway.
3. Hold Ctrl+Alt+Space and talk, press Listen, or type. You can turn on "Hey Larkhand" in Settings.

To remove it, choose Quit from its tray icon and delete the folder.

Good to know:

- Listening uses Windows' own speech recognition and stays on your computer. If Larkhand says English speech is missing, add it in Windows Settings, under Time & language.
- Camera control needs the WebView2 part of Windows. Windows 11 has it; some Windows 10 computers need it added from Microsoft.
- Windows doesn't let Larkhand control apps that run as administrator.
- "This file" and "the selected files" need a File Explorer window.

### Linux

You need Python 3 and GTK 3, which most desktops have. Python 3.9 is the oldest version the tests have run on.

1. **[Download Larkhand for Linux](https://github.com/officialstatebusiness/larkhand/releases/latest/download/Larkhand-linux.tar.gz)** and unpack it.
2. Run `./install.sh`. It installs for you only, never asks for your password, and tells you if a package is missing.
3. Open Larkhand from your apps menu and type what you want.

To remove it, run `~/.local/lib/larkhand/uninstall.sh`. Add `--purge` to delete its settings and the speech engine too.

**Listening.** Linux has no speech recognition of its own, so Larkhand brings none and downloads none. Typing, hand control and head control work without it. To add listening yourself:

1. Install the speech engine for Larkhand only:
   ```bash
   python3 -m pip install --target ~/.local/share/larkhand/speech/python vosk
   ```
2. Download a small English model from the engine's website, [alphacephei.com/vosk/models](https://alphacephei.com/vosk/models).
3. Unpack it, and rename the folder so that it becomes `~/.local/share/larkhand/speech/model`.
4. Open Larkhand again. Hold Ctrl+Alt+Space and talk, or press Listen.

Recording uses `parec`, `pw-record` or `arecord`. Most desktops have one of them. What you say stays on your computer.

**X11 and Wayland.** Your sign-in screen usually lets you choose between the two. Larkhand can do the most with X11. Wayland keeps apps apart, so there:

- Larkhand can't move, resize, switch to or close other apps' windows.
- Your desktop asks for permission before Larkhand may use the pointer and keyboard. Some desktops don't offer this at all.
- Ctrl+Alt+Space doesn't work. Make your own shortcut in your desktop's settings that runs `~/.local/bin/larkhand --listen`, and one that runs `~/.local/bin/larkhand --off`.
- Some buttons can't be clicked by name, because Larkhand can't click at a place it is told.

Some desktops hide tray icons. Larkhand's window then stays in the taskbar. On Ubuntu and Debian the icon needs `gir1.2-ayatanaappindicator3-0.1`.

### On both

- **Turning it off:** press Turn off in the window, choose Turn off from the tray icon, or press Ctrl+Alt+Escape (not on Wayland).
- **Trying a sentence safely:** `larkhand --plan "open calculator then mute"` shows what would happen and does nothing.
- **Going online:** Larkhand goes online only for the weather, for fetching a web page you ask it to read aloud, and for opening a site or a search. It asks before the first two, unless you tell it not to in Settings. Your search words go to the search site, and your town goes to the weather site. Nothing else leaves your computer.
- **Hands and head:** a click you make with your hand or head counts as your own mouse click, so Larkhand doesn't ask about it.
- **Names of buttons:** clicking by name only works in apps that share their controls with the system. Some games and older apps don't.

### Only on the Mac

- Loosely worded requests, questions, summaries, translations and explanations. They use a writing model built into the Mac.
- Looking words up in the dictionary, and reading words out of a picture of the screen.
- Pointing with your eyes, teaching your own hand shapes, and flicks that learn from you.
- Zooming by hand, the presenter mode, the curtain, and the pull towards buttons.
- "Show all windows" works on Windows but not on Linux.
- Neither system lets Larkhand read other apps' notifications.

### Build them yourself

```bash
# Windows version, on any computer with .NET 9
dotnet publish windows/Larkhand.csproj -c Release -r win-x64 --self-contained -o build/Larkhand

# Linux version
python3 linux/package.py

# The tests: both read the same files in shared/
dotnet run --project windows/tests
python3 linux/tests/run.py
```

`larkhand --check FILE` tries the parts that need a real desktop, on a small window of its own, and writes down the results.

The hand, head and face tracking uses MediaPipe under Apache 2.0, see [the notices](Web/vendor/NOTICES.txt).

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
