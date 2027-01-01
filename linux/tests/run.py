"""Runs every check that needs no screen: python3 linux/tests/run.py. Uses the same case files as the Windows version."""
import json
import math
import os
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.dont_write_bytecode = True
from larkhand import helpers, runner, safety, wording  # noqa: E402
from larkhand import access, computer, keys, listen, net, settings  # noqa: E402
from larkhand.hands import HandCore, Notches, start_script  # noqa: E402
from larkhand.understanding import Interpreter, WakeWord  # noqa: E402

passed, failed = 0, []


def check(name, got, want):
    global passed
    if got == want:
        passed += 1
    else:
        failed.append("%s\n   wanted %r\n   got    %r" % (name, want, got))


def interpreter(system="linux", known=True):
    return Interpreter(WakeWord(threshold=0.75), lambda n: known and wording.best_name(n, ["Calculator"]) is not None, system=system)


def words(s):
    return wording.Utterance(s).keys


def plans():
    i = interpreter()
    for sentence, plan in wording.load("cases.json")["cases"]:
        check("plan: " + sentence, i.understand(sentence).line(), plan)
    for c in i.commands:
        for e in c.examples:
            if "\u2026" not in e and c.id != "app.bare":
                check("example: " + e, c.id in [s.command.id for s in i.understand(e).steps], True)


def helper_cases():
    h = wording.load("helper-cases.json")
    for s, want in h["calculate"]:
        got = helpers.calculate(words(s))
        check("calculate " + s, "nan" if got is not None and math.isnan(got) else got, want)
    for n, want in h["show"]:
        check("show %s" % n, helpers.show(n), want)
    for a, b, want in h["convert"]:
        c = helpers.conversion(words(a), words(b))
        check("convert %s to %s" % (a, b), c and helpers.show(helpers.convert(*c[:3])), want)
    for s, want in h["seconds"]:
        check("seconds " + s, helpers.seconds(words(s)), want)
    for n, want in h["spokenTime"]:
        check("spoken time %s" % n, helpers.spoken_time(n), want)
    for s, want in h["keys"]:
        k = helpers.key_combo(s)
        check("keys " + s, k and "+".join(k[0] + [k[1]]), want)
    for name, f in (("punctuate", helpers.punctuate), ("cleanName", helpers.clean_name), ("address", helpers.address),
                    ("host", helpers.host), ("percent", helpers.percent), ("program", helpers.runs_as_program),
                    ("risky", helpers.risky_label), ("messaging", helpers.is_messaging)):
        for s, want in h[name]:
            check("%s %s" % (name, s), f(s), want)
    for s, target, nth in h["clickTarget"]:
        t, n = helpers.click_target(s)
        check("click target " + s, [t, n or 0], [target, nth])
    for s, want in h["number"]:
        check("number " + s, wording.number(words(s)), want)
    for s, names, want in h["best"]:
        check("best %s in %s" % (s, names), wording.best_name(s, names), want)
    for s, want in h["wake"]:
        check("wake " + s, WakeWord(threshold=0.8).locate(words(s)), want)
    for target, nth, labels, want in h["pick"]:
        check("pick %s %d" % (target, nth), helpers.pick(target, nth, labels), want)
    for name, taken, want in h["freeName"]:
        check("free name " + want, helpers.free_name(name, lambda n: n in taken), want)
    for kind, want in h["place"]:
        check("place " + kind, list(helpers.place(kind, (0, 0, 1920, 1040), (5, 5, 800, 600))), want)


VERBS = set()


class FakeSystem:
    def __init__(self, answers, calls):
        self.answers, self.calls = answers, calls

    def do(self, verb, *args):
        VERBS.add(verb)
        line = (verb + " " + "\t".join(args)).strip()
        self.calls.append(line)
        return self.answers.get(line, self.answers.get(verb, ""))


class FakeUI:
    def __init__(self, yes):
        self.yes, self.asks, self.tells, self.done = yes, [], [], []

    def ask(self, q):
        self.asks.append(q)
        return self.yes

    def tell(self, words, aloud):
        self.tells.append(words)

    def do(self, what):
        self.done.append(what)


def run_one(c, system="linux", i=None):
    calls, ui = [], FakeUI(c.get("yes", True))
    fake = FakeSystem(c.get("answers", {}), calls)
    settings = {"confirm": c.get("confirm", "standard"), "search": "https://find.example/?q="}

    def fetch(url):
        return fake.do("fetch", url)
    r = runner.Runner(fake, ui, settings, i or interpreter(system), fetch, pause=lambda s: None, roll=lambda a, b: b)
    r.run(c["say"])
    return calls, ui, r


def runs():
    for c in wording.load("run-cases.json"):
        calls, ui, _ = run_one(c)
        check("run calls: " + c["say"], calls, c["calls"])
        check("run questions: " + c["say"], ui.asks, c["asks"])
        check("run windows: " + c["say"], ui.done, c.get("ui", []))
        check("run says: " + c["say"], ui.tells, c["tells"])


def every_command_has_a_way():
    """Each command either acts, answers or says plainly why it can't, without crashing; risky ones always ask first."""
    from larkhand.understanding import Invocation
    fills = {"app": "calculator", "n": "5", "where": "left", "folder": "documents", "name": "taxes", "text": "hello", "keys": "return",
             "target": "save", "item": "save", "menu": "file", "site": "example.com", "query": "tea", "place": "Springfield",
             "d": "5 minutes", "task": "tea", "expr": "2 plus 2", "what": "5 miles", "title": "tea", "trigger": "tea time",
             "action": "mute"}
    answers = {"app.find": "Calculator", "app.running": "Calculator", "app.switch": "Calculator", "app.hide": "Calculator",
               "find": "1\tSave", "menu.find": "1\tSave", "files.selected": "/x/a", "file.find": "/x/a", "file.latest": "/x/a",
               "folder.find": "/x", "win.title": "Tea", "selection": "x", "page": "x", "window.text": "x", "clipboard": "x",
               "controls": "x", "focus": "text", "vol.get": "5", "bright.get": "5", "folder.create": "Taxes", "files.trash": "1 item",
               "screenshot": "ok", "battery": "ok", "fetch": "{}"}
    i = interpreter()
    for system in ("linux", "windows"):
        for c in i.commands:
            i.system = system
            best = max(c.phrases[0].sequences, key=len)
            parts, slots, at = [], {}, 0
            for a in best:
                w = a if isinstance(a, str) else {"to": "kilometers"}.get(a[0], fills.get(a[0], "5"))
                if not isinstance(a, str):
                    slots[a[0]] = (at, at + len(w.split()))
                    if c.id == "convert" and a[0] == "target":
                        w = "kilometers"
                        slots[a[0]] = (at, at + 1)
                at += len(w.split())
                parts.append(w)
            step = Invocation(c, wording.Utterance(" ".join(parts)), slots, 0)
            for yes in (True, False):
                calls, ui = [], FakeUI(yes)
                r = runner.Runner(FakeSystem(answers, calls), ui, {"search": "https://find.example/?q="}, i,
                                  lambda u: "{}", pause=lambda s: None)
                try:
                    r._step(step)
                    ok = "done"
                except runner.Problem as e:
                    ok = str(e)
                check("handler: %s on %s" % (c.id, system), ok != "I can't do that here yet.", True)
                if c.risk == 2 and system not in c.unavailable:
                    check("risky asks: %s, yes=%s" % (c.id, yes), len(ui.asks), 1)
                    doing = [x for x in calls if x.split(" ")[0] not in ("app.running", "files.selected", "focus", "front")]
                    check("risky acts only after yes: %s" % c.id, bool(doing), yes)


def safety_rules():
    for level in safety.LEVELS + ("", "off", "never"):
        check("risky always asks at %r" % level, safety.level_asks(level, 2), True)
    check("harmless is not asked", safety.level_asks("standard", 0), False)
    check("everything asks", safety.level_asks("everything", 0), True)
    for s, want in (("yes", True), ("Yes please.", True), ("no", False), ("cancel", False), ("maybe", None), ("yes no", None)):
        check("answer " + s, safety.yes_or_no(s), want)
    for mods, key, focus, want in ((["shift"], "delete", "text", "refuse"), ([], "delete", "text", "ok"), ([], "delete", "unknown", "ask"),
                                   (["ctrl"], "v", "password", "refuse"), (["shift"], "insert", "password", "refuse"),
                                   ([], "tab", "password", "ok"), (["ctrl"], "d", "other", "ask"), (["alt"], "f4", "text", "ask")):
        check("key %s+%s in %s" % (mods, key, focus), safety.key_rule(mods, key, "Notes", focus, "")[0], want)


def timers():
    now = [1000.0]
    t = runner.Timers(lambda: now[0])
    check("nothing due", t.next_due(), None)
    t.add(300, "The 5 minutes timer", False)
    t.add(60, "check the oven", True)
    check("soonest first", t.next_due(), 1060.0)
    check("summary", t.summary(), "Reminder \u201ccheck the oven\u201d has 1 minute left. The 5 minutes timer has 5 minutes left.")
    now[0] = 1061
    check("due", t.take_due(), ["Reminder: check the oven."])
    check("cancel", (t.cancel_all(), t.next_due()), (1, None))


def descriptions():
    for c in wording.load("describe-cases.json"):
        for system in ("windows", "linux"):
            check("--plan %s %s" % (system, c["say"]), interpreter(system).understand(c["say"]).describe(system), c[system])


def hearing():
    from larkhand import heard
    i = interpreter("linux")
    for c in wording.load("heard-cases.json"):
        check("heard %s" % c["guesses"], heard.heard(i, c["guesses"], c["open"], c["question"]), c["expect"])


def hands():
    for c in wording.load("hand-cases.json"):
        s = dict(c["settings"])
        core = HandCore(s, c["words"])
        core.question, core.talking = s.pop("question", False), s.pop("talking", False)
        got = [list(core.take(p, at, m) if kind == "take" else core.step(at, m)) for at, kind, p, m in c["events"]]
        check("hands: " + c["name"], got, c["expect"])
    for c in wording.load("start-cases.json"):
        check("tracker start %s" % c["settings"], start_script(c["settings"], c["check"]), c["expect"])
    n = Notches()
    check("wheel clicks", [n.read(0, 30), n.read(0, 30), n.read(0, -45), n.read(120, 0)], [(0, 0), (0, 1), (0, -1), (3, 0)])


class Node:
    """A pretend control of a pretend app."""

    def __init__(self, role, name="", *kids, states="showing", actions=(), words="", fills=()):
        self.role, self.name, self.kids, self.states = role, name, list(kids), set(states.split())
        self.actions, self.words, self.fills, self.did = list(actions), words, list(fills), []

    def children(self):
        return self.kids

    def do(self, i):
        self.did.append(self.actions[i])
        self.kids += self.fills
        return True

    def focus(self):
        self.did.append("focus")
        return True

    def middle(self):
        return [50, 60]

    def text(self):
        return self.words


def controls():
    """Finding, pressing and reading another app's controls, on pretend ones."""
    save, hidden = Node("push button", "Save", actions=["click"]), Node("push button", "Close", states="")
    secret = Node("password text", "Password", words="hunter2", states="showing focused editable")
    plain = Node("label", "Plain")
    late = Node("menu item", "Export", states="", actions=["click"])
    menu = Node("menu", "File", Node("menu item", "Open", states=""), actions=["click"], fills=[late])
    window = Node("frame", "Notes", menu, Node("panel", "", Node("label", "Save"), save, hidden, plain), secret,
                  Node("paragraph", "", words="Some words"), Node("text", "", words="More words", states="showing editable"))
    check("a button before its label", access.find(window, "save", 0) is save, True)
    check("words when nothing can be pressed", access.find(window, "plain", 0) is plain, True)
    check("hidden controls are not found", access.find(window, "close", 0), None)
    check("a menu that fills when opened", access.find_in_menu(window, "export", "file", lambda s: None) is late, True)
    check("the menu was opened", menu.did, ["click"])
    check("no such menu", access.find_in_menu(window, "open", "tools", lambda s: None), None)
    check("pressed its own way", (access.press(save), save.did), (None, ["click"]))
    check("a box gets the keyboard", (access.press(secret), secret.did), (None, ["focus"]))
    check("nothing to press, so a place to click", access.press(plain), [50, 60])
    check("the focused control", access.focused(window) is secret, True)
    for node, want in ((None, "unknown"), (Node("terminal"), "unknown"), (secret, "password"), (save, "other"),
                       (Node("entry", states="editable"), "text")):
        check("focus kind " + want, access.focus_kind(node), want)
    read = access.words(window)
    check("reads the words", "Some words" in read and "More words" in read, True)
    check("never reads a password", "hunter2" in read, False)
    check("names on show", access.names(window), ["File", "Save", "Password"])
    check("long text is cut", len(access.words(Node("frame", "", Node("label", words="a" * 900)), most=100)), 101)


def this_computer():
    """Reading what the system says. Nothing here touches the real one."""
    for verb in sorted(VERBS - {"fetch"}):   # fetching is net.py's job
        name = "_" + verb.replace(".", "_")
        check("linux can do " + verb, hasattr(computer.Computer, name), True)
    for said, want in (("Volume: 0.45\n", (45, False)), ("Volume: 1.20 [MUTED]\n", (120, True)), (None, None), ("", None),
                       ("Volume: front-left: 29491 /  45% / -20.81 dB", (45, False))):
        check("volume %r" % said, computer.read_volume(said), want)
    f = computer.user_folders('# x\nXDG_DOWNLOAD_DIR="$HOME/Mes t\\"l"\nXDG_MUSIC_DIR="/data/music"\n', "/h")
    check("folders", (f["downloads"], f["music"], f["desktop"], f["home"]), ('/h/Mes t"l', "/data/music", "/h/Desktop", "/h"))
    check("copied files", computer.copied_files("copy\nfile:///a/b%20c.txt\nhttps://x.example/y\nfile://other/z\nfile:///\n"), ["/a/b c.txt"])
    with tempfile.TemporaryDirectory() as t:
        def put(path, words="", when=None):
            full = os.path.join(t, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w", encoding="utf-8") as o:
                o.write(words)
            if when:
                os.utime(full, (when, when))
            return full
        power = os.path.join(t, "power")
        check("no battery", computer.battery(power), "This computer has no battery.")
        for name, words_ in (("type", "Battery"), ("scope", "Device"), ("capacity", "9"), ("status", "Discharging")):
            put("power/AMouse/" + name, words_)
        check("a mouse is not the computer", computer.battery(power), "This computer has no battery.")
        for name, words_ in (("type", "Battery"), ("capacity", "60"), ("status", "Discharging"), ("energy_now", "30000"), ("power_now", "15000")):
            put("power/BAT0/" + name, words_)
        check("battery", computer.battery(power), "The battery is at 60 percent, with about 2 hours left.")
        put("power/BAT0/status", "Charging")
        check("charging", computer.battery(power), "The battery is at 60 percent and charging.")
        old, new = put("files/a/budget.txt", when=1000), put("files/b/budget.txt", when=2000)
        put("files/.hidden/budget.txt", when=3000)
        top = os.path.join(t, "files")
        check("newest match, never hidden ones", computer.search("budget", [top, t + "/none"], False), new)
        check("no such file", computer.search("giraffe", [top], False), None)
        check("a folder by name", computer.search("a", [top], True), os.path.dirname(old))
        late = put("files/one.pdf", when=1500)
        put("files/two.pdf.part", when=9000)
        check("latest finished download", computer.newest(top), late)
        check("no folder", computer.newest(t + "/none"), "")
        where = os.path.join(t, "deep", "settings.json")
        settings.save(settings.checked({"confirm": "careful", "shortcuts": {"tea": "mute"}}), where)
        kept = settings.load(where)
        check("settings kept", (kept["confirm"], kept["shortcuts"]), ("careful", {"tea": "mute"}))
        put("deep/settings.json", '{"confirm": "never", "gestures": null, "reach": 9, "speak": 1, "other": 2}')
        check("odd settings go back to usual", settings.load(where), dict(settings.DEFAULTS, reach=1.0))
        put("deep/settings.json", "not json")
        check("a broken settings file", settings.load(where), settings.DEFAULTS)
    check("keys", [keys.keysym(k) for k in ("a", "\u00e9", "\u20ac", "f12", "enter")], [0x61, 0xE9, 0x10020AC, 0xFFC9, 0xFF0D])
    for name, f, a in (("an unknown key", keys.keysym, "hyper"), ("an unsafe address", net.fetch, "http://example.com/")):
        try:
            f(a)
            check(name + " is refused", "done", "refused")
        except (ValueError, runner.Problem):
            check(name + " is refused", "refused", "refused")


class Engine:
    """A pretend speech engine: each piece of sound is a word, and "." ends a sentence."""

    def __init__(self):
        self.words = []

    def AcceptWaveform(self, data):
        if data == ".":
            return True
        self.words += [data] if data else []
        return False

    def PartialResult(self):
        return json.dumps({"partial": " ".join(self.words)})

    def Result(self):
        said, self.words = " ".join(self.words), []
        return json.dumps({"alternatives": [{"text": said}, {"text": ""}, {"text": said}]})

    FinalResult = Result

    def Reset(self):
        self.words = []


def listening():
    now, out = [0.0], []
    s = listen.Session(Engine(), out.append, lambda: now[0])
    for data in ("open", "", "notes", "."):
        s.sound(data)
    check("a spoken sentence", out, [{"partial": "open"}, {"partial": "open notes"}, {"heard": ["open notes"]}])
    del out[:]
    s.sound("mute")
    s.end()
    s.sound("")
    check("waits a moment after the key", out, [{"partial": "mute"}])
    now[0] = 0.5
    s.sound("")
    s.sound("")
    check("then finishes once", out, [{"partial": "mute"}, {"heard": ["mute"]}])
    del out[:]
    s.sound("stop")
    s.reset()
    s.finish()
    check("switched off means forgotten", out, [{"partial": "stop"}])
    check("older answer form", (listen.guesses('{"text": " hi "}'), listen.guesses('{"text": ""}')), (["hi"], []))


def main():
    start = time.time()
    for f in (plans, helper_cases, runs, every_command_has_a_way, safety_rules, timers, descriptions, hearing, hands,
              controls, this_computer, listening):
        f()
    for f in failed[:25]:
        print("FAILED", f)
    print("%d passed, %d failed, %.1f s" % (passed, len(failed), time.time() - start))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
