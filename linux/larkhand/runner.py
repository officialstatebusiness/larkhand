"""Carries out a plan, one step at a time. Everything that touches the computer goes through `system.do(verb, ...)`,
so the whole of this file can be tested with a pretend computer."""
import json
import random
import re
import time

from . import helpers, safety
from .wording import simplify


class Problem(Exception):
    """Something that couldn't be done, in words for the person."""


class Timers:
    """Timers and reminders. Nothing polls: `next_due` says when to wake up."""

    def __init__(self, clock=time.time):
        self.clock, self.items = clock, []

    def add(self, after, label, reminder):
        self.items.append((self.clock() + after, label, reminder))
        self.items.sort(key=lambda t: t[0])

    def cancel_all(self):
        n, self.items = len(self.items), []
        return n

    def next_due(self):
        return self.items[0][0] if self.items else None

    def take_due(self):
        now = self.clock()
        due = [t for t in self.items if t[0] <= now]
        self.items = [t for t in self.items if t[0] > now]
        return ["Reminder: %s." % t[1] if t[2] else "%s is done." % t[1] for t in due]

    def summary(self):
        if not self.items:
            return "No timers or reminders are running."
        now = self.clock()
        return " ".join(("Reminder \u201c%s\u201d has %s left." if r else "%s has %s left.") %
                        (label, helpers.spoken_time(max(0, at - now))) for at, label, r in self.items)


WEATHER = {0: "clear", 1: "mostly clear", 2: "partly cloudy", 3: "cloudy", 45: "foggy", 48: "foggy", 51: "light drizzle",
           53: "drizzle", 55: "heavy drizzle", 56: "freezing drizzle", 57: "freezing drizzle", 61: "light rain", 63: "rain",
           65: "heavy rain", 66: "freezing rain", 67: "freezing rain", 71: "light snow", 73: "snow", 75: "heavy snow",
           77: "snow grains", 80: "light showers", 81: "showers", 82: "heavy showers", 85: "snow showers",
           86: "heavy snow showers", 95: "thunderstorms", 96: "thunderstorms with hail", 99: "thunderstorms with hail"}


def page_words(html):
    """Title and opening paragraphs of a web page, as plain text."""
    html = re.sub(r"(?is)<(script|style|noscript|svg|head(?=>))\b.*?</\1\s*>", lambda m: " " if m.group(1).lower() != "head" else
                  " ".join(re.findall(r"(?is)<title[^>]*>.*?</title>", m.group())), html)
    from html import unescape

    def clean(s):
        return " ".join(unescape(re.sub(r"(?s)<[^>]*>", " ", s)).split())
    title = re.search(r"(?is)<title[^>]*>(.*?)</title>", html)
    parts = [clean(p) for p in re.findall(r"(?is)<p\b[^>]*>(.*?)</p>", html)]
    text = " ".join(p for p in parts if len(p) > 40)
    if len(text) > 900:
        text = text[:900].rsplit(" ", 1)[0] + "\u2026"
    return ". ".join(x for x in (clean(title.group(1)) if title else "", text) if x)


class Runner:
    """system.do(verb, *words) -> str acts on the computer. ui.ask(question) -> bool, ui.tell(words, aloud),
    ui.do(what) handles Larkhand's own windows and switches. fetch(url) -> str goes online."""

    def __init__(self, system, ui, settings, interpreter, fetch=None, timers=None, pause=time.sleep, roll=random.randint):
        self.system, self.ui, self.settings, self.interpreter = system, ui, settings, interpreter
        self.fetch, self.timers, self.pause, self.roll = fetch, timers or Timers(), pause, roll
        self.last, self.history, self.cancelled = "", [], False

    def run(self, sentence):
        """Understands and does it. Returns the replies; stops at the first thing that doesn't work."""
        self.cancelled = False
        plan = self.interpreter.understand(sentence)
        if plan.heard is not None:
            hint = " Try \u201c%s\u201d." % plan.suggestion if plan.suggestion else ""
            return [self._tell("I don't know how to \u201c%s\u201d yet.%s" % (plan.heard, hint))]
        if not plan.steps:
            return []
        self.history = ([sentence] + self.history)[:30]
        replies = []
        for i, step in enumerate(plan.steps):
            if i:
                self.pause(0.35)
            try:
                if self.cancelled:
                    raise Problem("Stopped.")
                reply = self._step(step)
            except Problem as e:
                replies.append(self._tell(str(e)))
                break
            if reply:
                replies.append(reply if step.command.id == "k.repeat" else self._tell(reply))
        return replies

    def _tell(self, words, aloud=False):
        self.last = words
        self.ui.tell(words, aloud)
        return words

    def _approve(self, risk, question):
        if self.cancelled:
            raise Problem("Stopped.")
        if safety.level_asks(self.settings.get("confirm", "standard"), risk):
            if not self.ui.ask(question):
                raise Problem("OK, I didn't do it.")
            if self.cancelled:
                raise Problem("Stopped.")

    def _obey(self, rule, risk):
        """Carries out a safety rule; anything not already asked about falls to the chosen level."""
        what, words = rule
        if what == "refuse":
            raise Problem(words)
        self._approve(2 if what == "ask" else risk[0], words or risk[1])

    def _focus(self):
        parts = (self.system.do("focus") or "").split("\t")
        state = parts[0] if parts[0] in ("password", "text", "other") else "unknown"
        return state, parts[1] if len(parts) > 1 else ""

    def _front(self):
        return (self.system.do("front") or "").split("\t")[0]

    def _press(self, mods, key, risk=0, name=None):
        state, label = self._focus()
        combo = "+".join(mods + [key])
        self._obey(safety.key_rule(mods, key, self._front(), state, label), (risk, "Press %s?" % (name or combo)))
        self.system.do("keys", combo)

    def _type(self, text):
        state, _ = self._focus()
        shown = text if len(text) <= 60 else text[:60] + "\u2026"
        self._obey(safety.type_rule(text, self._front(), state), (1, "Type \u201c%s\u201d?" % shown))
        self.system.do("type", text)

    def _click(self, spoken):
        target, nth = helpers.click_target(spoken)
        if not target:
            raise Problem("Click what?")
        self._activate(self.system.do("find", target, str(nth or 0)), target)

    def _activate(self, found, wanted):
        if not found:
            raise Problem("I couldn't find \u201c%s\u201d in the front window." % wanted)
        ref, _, label = found.partition("\t")
        label = label or wanted
        risky = helpers.risky_label(label) or helpers.risky_label(wanted)
        self._approve(2 if risky else 1, "Click \u201c%s\u201d?" % label)
        self.system.do("press", ref)
        self._done = "Clicked \u201c%s\u201d." % label

    def _online(self, host):
        if self.fetch is None:
            raise Problem("Going online isn't available here.")
        if not self.settings.get("online", False) and not self.ui.ask("Go online to %s?" % host):
            raise Problem("OK, I stayed offline.")

    def _step(self, s):
        c = s.command
        reason = c.unavailable.get(self.interpreter.system)
        if reason:
            raise Problem(reason)
        if c.keys:
            *mods, key = c.keys_on(self.interpreter.system).split("+")
            self._press(mods, key, c.risk, c.summary)
            return c.summary + "."
        if c.id in _KEYS_ZOOM:
            self._press(["ctrl"], _KEYS_ZOOM[c.id])
            return None
        area, _, name = c.id.partition(".")
        handler = getattr(self, "_do_" + area.lower(), None)
        if handler is None:
            raise Problem("I can't do that here yet.")
        return handler(name, s, c)

    # Apps and windows -----------------------------------------------------------------------------------------

    def _do_app(self, name, s, c):
        do, app = self.system.do, s.text("app")
        if name == "list":
            names = [n for n in do("app.list").split("\n") if n]
            return "Open now: %s." % ", ".join(names) if names else "No apps are open."
        if name in ("open", "bare"):
            found = do("app.find", app)
            if found:
                do("app.open", found)
                return "Opened %s." % found
            folder = helpers.well_known_folder(app)
            if folder:
                do("folder.open", folder)
                return "Opened %s." % folder
            if helpers.looks_like_address(app):
                return self._open_site(app)
            raise Problem("I couldn't find an app called \u201c%s\u201d." % app)
        if name == "switch":
            shown = do("app.switch", app)
            if not shown:
                shown = do("app.find", app)
                if not shown:
                    raise Problem("I couldn't find an app called \u201c%s\u201d." % app)
                do("app.open", shown)
            return "Switched to %s." % shown
        if name == "hide":
            key = simplify(app)
            if key in ("everything else", "others", "other apps", "all others", "the others"):
                do("app.hideOthers")
                return "Hid everything else."
            shown = do("app.hide", "" if key in ("this app", "this", "app", "it") else app)
            return self._need(shown, app, "Hid %s.")
        running = do("app.running", "" if simplify(app) in ("this app", "this", "it") else app)
        if not running:
            raise Problem("\u201c%s\u201d isn't open." % app)
        if name == "quit":
            self._approve(c.risk, "Close %s?" % running)
            do("app.quit", running)
            return "Asked %s to close." % running
        self._approve(2, "Force %s to close? Unsaved work in it will be lost." % running)
        do("app.force", running)
        return "Forced %s to close." % running

    @staticmethod
    def _need(shown, asked, words):
        if not shown:
            raise Problem("\u201c%s\u201d isn't open." % asked)
        return words % shown

    def _do_win(self, name, s, c):
        do = self.system.do
        if name == "place":
            where = s.text("where")
            kind = helpers.placement(where) if where else "center"
            if kind is None:
                raise Problem("I don't know where \u201c%s\u201d is. Try left, right, top, bottom, a corner or the middle." % where)
            do("win", "place", kind)
            return "Moved the window."
        if name == "close":
            self._approve(c.risk, "Close the front window?")
        if name == "switchTitle":
            shown = do("win.title", s.text("title"))
            if not shown:
                raise Problem("I couldn't find a window called \u201c%s\u201d." % s.text("title"))
            return "Switched to %s." % shown
        if name == "next" and s.utterance.keys[0] in ("previous", "last"):
            name = "previous"
        do("win", name)
        return {"minimize": "Minimised.", "restore": "Brought back.", "maximize": "Filled the screen.",
                "close": "Closed the window.", "sideBySide": "Side by side."}.get(name)

    def _do_missioncontrol(self, name, s, c):
        self.system.do("win", "showAll")

    def _do_where(self, name, s, c):
        app, _, title = self.system.do("front").partition("\t")
        if not app:
            return "No window is in front."
        return "%s, %s." % (app, title) if title and title != app else "%s." % app

    # Sound, screen, power -------------------------------------------------------------------------------------

    def _do_vol(self, name, s, c):
        do = self.system.do
        if name in ("mute", "unmute"):
            do("vol." + name)
            return "Muted." if name == "mute" else "Sound on."
        if name == "get":
            now = do("vol.get")
            return "The sound is muted." if now == "muted" else "The volume is %s." % now
        return "Volume %d." % self._level("vol", name, s)

    def _do_bright(self, name, s, c):
        return "Brightness %d." % self._level("bright", name, s)

    def _level(self, what, name, s):
        n = s.number("n")
        if name != "set":
            now = self.system.do(what + ".get")
            now = int(now) if now.isdigit() else 0
            n = now + (1 if name == "up" else -1) * (10 if n is None else n)
        n = max(0, min(100, n))
        self.system.do(what + ".set", str(n))
        return n

    def _do_media(self, name, s, c):
        self.system.do("media", name)

    def _do_info(self, name, s, c):
        if name == "battery":
            return self.system.do("battery")
        now = time.localtime()
        if name == "time":
            return time.strftime("It's %H:%M.", now) if self.settings.get("clock24") else \
                "It's %d:%02d %s." % (now.tm_hour % 12 or 12, now.tm_min, "AM" if now.tm_hour < 12 else "PM")
        return time.strftime("It's %A, ", now) + "%d " % now.tm_mday + time.strftime("%B %Y.", now)

    def _do_sys(self, name, s, c):
        do = self.system.do
        if name == "screenshot":
            return do("screenshot")
        if name == "dark":
            words = set(s.utterance.keys)
            way = "toggle" if "toggle" in words else "off" if words & {"light", "off", "disable"} else "on"
            self._approve(c.risk, {"on": "Turn dark mode on?", "off": "Turn dark mode off?", "toggle": "Switch dark mode?"}[way])
            do("dark", way)
            return None
        question = {"lock": "Lock the screen?", "sleep": "Put the computer to sleep?",
                    "restart": "Restart the computer? Save your work first.",
                    "shutdown": "Shut down the computer? Save your work first.",
                    "logout": "Sign out? Save your work first."}[name]
        self._approve(1 if name == "lock" else 2, question)
        do("power", name)
        return None

    # Files ----------------------------------------------------------------------------------------------------

    def _do_folder(self, name, s, c):
        do = self.system.do
        if name == "open":
            spoken = s.text("folder")
            path = do("folder.find", helpers.well_known_folder(spoken) or "", spoken)
            if not path:
                raise Problem("I couldn't find a folder called \u201c%s\u201d." % spoken)
            do("path.open", path)
            return "Opened %s." % re.split(r"[/\\]", path)[-1]
        place = s.text("place") or "desktop"
        where = helpers.well_known_folder(place)
        if where is None:
            raise Problem("I can make folders on the desktop or in documents, downloads, pictures, music or videos.")
        wanted = helpers.clean_name(s.text("name") or "New folder")
        if not wanted:
            raise Problem("That name can't be used for a folder.")
        self._approve(c.risk, "Make a folder called \u201c%s\u201d?" % wanted)
        return "Made \u201c%s\u201d in %s." % (do("folder.create", where, wanted), where)

    def _do_finder(self, name, s, c):
        self.system.do("folder.open", "home")

    def _do_files(self, name, s, c):
        files = [f for f in self.system.do("files.selected").split("\n") if f]
        if not files:
            raise Problem("No files are selected.")
        names = [re.split(r"[/\\]", f.rstrip("/\\"))[-1] for f in files]
        shown = ", ".join(names[:5]) + (" and %d more" % (len(names) - 5) if len(names) > 5 else "")
        bin_name = "Recycle Bin" if self.interpreter.system == "windows" else "Trash"
        self._approve(2, "Move %s to the %s: %s?" % ("1 item" if len(files) == 1 else "%d items" % len(files), bin_name, shown))
        return "Moved %s to the %s." % (self.system.do("files.trash", *files), bin_name)

    def _do_file(self, name, s, c):
        do = self.system.do
        if name == "latestDownload":
            path = do("file.latest")
            if not path:
                raise Problem("Your Downloads folder is empty.")
            if s.utterance.keys[0] in ("show", "reveal"):
                do("path.show", path)
                return "Here is %s." % re.split(r"[/\\]", path)[-1]
        else:
            path = do("file.find", s.text("name"))
            if not path:
                raise Problem("I couldn't find a file called \u201c%s\u201d in your own folders." % s.text("name"))
        shown = re.split(r"[/\\]", path)[-1]
        if helpers.runs_as_program(shown):
            self._approve(2, "%s is a program. Run it?" % shown)
        do("path.open", path)
        return "Opened %s." % shown

    # Typing, keys, clicking -----------------------------------------------------------------------------------

    def _do_type(self, name, s, c):
        text = s.text("text") or ""
        if s.utterance.keys[:1] != ["type"] or self.settings.get("punctuation", True):
            text = helpers.punctuate(text)
        if s.slots["text"][1] == len(s.utterance.keys):
            tail = s.utterance.text[s.utterance.words[-1][2] - 1:].strip() if s.utterance.words else ""
            if tail in ("!", "?") and not text.endswith(tail):
                text += tail
        self._type(text)
        return None

    def _do_key(self, name, s, c):
        combo = helpers.key_combo(s.text("keys"))
        if combo is None:
            self._click(s.text("keys"))
            return self._done
        self._press(combo[0], combo[1], c.risk)
        return None

    def _do_click(self, name, s, c):
        if name == "here":
            return self._click_here("left", "Click")
        self._click(s.text("target"))
        return self._done

    def _click_here(self, button, verb):
        label = self.system.do("pointer")
        if helpers.risky_label(label) and button != "right":
            self._approve(2, "%s \u201c%s\u201d?" % (verb, label))
        else:
            self._approve(1, "%s here?" % verb)
        self.system.do("click", button)

    def _do_mouse(self, name, s, c):
        return self._click_here("right" if name == "right" else "double", "Right-click" if name == "right" else "Double-click")

    def _do_menu(self, name, s, c):
        item, menu = s.text("item"), s.text("menu")
        self._activate(self.system.do("menu.find", re.sub(r"(?i)^the ", "", item), re.sub(r"(?i)^the | menu$", "", menu)), item)
        return self._done

    def _do_scroll(self, name, s, c):
        k = s.utterance.keys
        amount = 8 if "lot" in k or k[0] == "page" else 2 if {"bit", "little"} & set(k) else 4
        self.system.do("scroll", "up" if "up" in k else "down", str(amount))

    def _do_find(self, name, s, c):
        self._press(["ctrl"], "f")
        self.pause(0.3)
        self._type(s.text("text"))

    def _do_tab(self, name, s, c):
        n = s.number("n")
        if not 1 <= n <= 9:
            raise Problem("Tabs 1 to 9 can be opened by number.")
        mods = ["ctrl"] if self.interpreter.system == "windows" or "firefox" not in self._front().lower() else ["alt"]
        self._press(mods, str(n))

    # Web ------------------------------------------------------------------------------------------------------

    def _open_site(self, spoken):
        url = helpers.address(spoken)
        if not url:
            raise Problem("\u201c%s\u201d doesn't look like a web address." % spoken)
        self.system.do("url", url)
        return "Opened %s." % helpers.host(url)

    def _do_web(self, name, s, c):
        if name == "open":
            return self._open_site(s.text("site") + (" dot " + s.text("tld") if s.text("tld") else ""))
        if name == "search":
            base = self.settings.get("search") or ""
            if not re.match(r"https://[A-Za-z0-9.-]+\.[A-Za-z]{2,}/", base):
                raise Problem("The search address in Settings isn't a web address.")
            self.system.do("url", base + helpers.percent(s.text("query")))
            return "Searching for \u201c%s\u201d." % s.text("query")
        if name == "read":
            url = helpers.address(s.text("site"))
            if not url:
                raise Problem("\u201c%s\u201d doesn't look like a web address." % s.text("site"))
            self._online(helpers.host(url))
            words = page_words(self.fetch(url))
            self._tell(words or "That page has no text I can read.", True)
            return None
        return self._weather(s.text("place") or self.settings.get("place") or "")

    def _weather(self, place):
        if not place:
            raise Problem("Say a place, like \u201cweather in Chicago\u201d, or set your usual place in Settings.")
        self._online("open-meteo.com")
        try:
            found = json.loads(self.fetch("https://geocoding-api.open-meteo.com/v1/search?count=1&name=" + helpers.percent(place)))
            spot = (found.get("results") or [None])[0]
            if not spot:
                raise Problem("I couldn't find a place called \u201c%s\u201d." % place)
            unit = "fahrenheit" if self.settings.get("fahrenheit", True) else "celsius"
            w = json.loads(self.fetch(
                "https://api.open-meteo.com/v1/forecast?latitude=%.3f&longitude=%.3f&current=temperature_2m,weather_code"
                "&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&forecast_days=1&timezone=auto"
                "&temperature_unit=%s" % (float(spot["latitude"]), float(spot["longitude"]), unit)))
            now, day = w["current"], w["daily"]
            rain = day["precipitation_probability_max"][0]
            return "%s: %.0f degrees and %s. Today %.0f to %.0f%s. Weather data by Open-Meteo.com." % (
                spot["name"], now["temperature_2m"], WEATHER.get(int(now["weather_code"]), "mixed weather"),
                day["temperature_2m_min"][0], day["temperature_2m_max"][0],
                ", %.0f percent chance of rain" % rain if rain is not None else "")
        except (KeyError, ValueError, TypeError, IndexError, AttributeError):
            raise Problem("The weather service sent something I couldn't read.")

    # Reading, helpers -----------------------------------------------------------------------------------------

    def _read(self, verb, nothing):
        words = self.system.do(verb).strip()
        if not words:
            raise Problem(nothing)
        self._tell(words, True)

    def _do_read(self, name, s, c):
        self._read("selection", "Nothing is selected that I can read.")

    def _do_page(self, name, s, c):
        self._read("page", "I can't read the text of this page.")

    def _do_screen(self, name, s, c):
        if name == "window":
            self._read("window.text", "This window doesn't share its text.")
        elif name == "pointer":
            return self.system.do("pointer") or "Nothing there has a name."
        else:
            names = [n for n in self.system.do("controls").split("\n") if n]
            if not names:
                raise Problem("This window doesn't share its buttons.")
            return "You can click: %s." % ", ".join(names[:25])

    def _do_clip(self, name, s, c):
        if name == "read":
            self._read("clipboard", "There is no text on the clipboard.")
            return None
        self._approve(2, "Empty the clipboard?")
        self.system.do("clipboard.clear")
        return "The clipboard is empty."

    def _do_timer(self, name, s, c):
        if name in ("set", "remind"):
            secs = helpers.seconds(s.keys("d"))
            if secs > 7 * 86400:
                raise Problem("The longest timer is a week.")
            spoken = helpers.spoken_time(secs)
            task = s.text("task")
            self.timers.add(secs, task if name == "remind" else "The %s timer" % spoken, name == "remind")
            self.ui.do("timers")
            return "I'll remind you in %s." % spoken if name == "remind" else "Timer set for %s." % spoken
        if name == "status":
            return self.timers.summary()
        n = self.timers.cancel_all()
        self.ui.do("timers")
        return "Cancelled." if n else "No timers were running."

    def _do_calc(self, name, s, c):
        return "That's %s." % helpers.show(helpers.calculate(helpers.calc_keys(s.keys("expr"), s.utterance.keys[0])))

    def _do_convert(self, name, s, c):
        n, a, b, what = helpers.conversion(s.keys("what"), s.keys("target"))
        return "%s %s is %s %s." % (helpers.show(n), helpers.unit_name(what), helpers.show(helpers.convert(n, a, b)),
                                    helpers.unit_name(s.keys("target")))

    def _do_say(self, name, s, c):
        self._tell(s.text("text"), True)

    def _do_random(self, name, s, c):
        if name == "coin":
            return "Heads." if self.roll(0, 1) else "Tails."
        lo, hi = s.number("lo"), s.number("hi")
        lo, hi = 1 if lo is None else lo, 6 if hi is None else hi
        return "%d." % self.roll(min(lo, hi), max(lo, hi))

    # Your own shortcuts and Larkhand itself -------------------------------------------------------------------

    def _do_my(self, name, s, c):
        i = self.interpreter
        if name == "list":
            return "Your shortcuts: %s." % "; ".join("%s: %s" % t for t in sorted(i.my_commands.items())) \
                if i.my_commands else "You haven't made any shortcuts yet."
        if name == "forget":
            if not i.remove_my_command(s.text("trigger")):
                raise Problem("You have no shortcut called \u201c%s\u201d." % s.text("trigger"))
            self.ui.do("shortcuts")
            return "Forgotten."
        action = s.utterance.text[s.utterance.words[s.slots["action"][0]][1]:s.utterance.words[s.slots["action"][1] - 1][2]]
        problem = i.add_my_command(s.text("trigger"), action)
        if problem:
            raise Problem(problem)
        self.ui.do("shortcuts")
        return "Saved. Say \u201c%s\u201d to use it." % s.text("trigger")

    def _do_hand(self, name, s, c):
        self.ui.do("hands." + name)

    def _do_k(self, name, s, c):
        if name == "repeat":
            self.ui.tell(self.last or "I haven't said anything yet.", True)
            return self.last
        if name == "hello":
            return "I'm here."
        self.ui.do(name)
        return None


_KEYS_ZOOM = {"zoom.in": "=", "zoom.out": "-", "zoom.reset": "0"}
