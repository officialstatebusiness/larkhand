"""Tries what only a real desktop can show. It works on a small window of its own and one file it makes itself."""
import json
import os
import subprocess
import sys
import threading
import time

import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import GLib, Gtk  # noqa: E402

from . import settings  # noqa: E402
from .computer import Computer  # noqa: E402
from .front import make_screen, on_main, on_wayland  # noqa: E402
from .understanding import Interpreter  # noqa: E402

TITLE = "Larkhand check"


def target():
    """The window that is tried out, in a program of its own. Writes down what happens to it."""
    w = Gtk.Window(title=TITLE, default_width=420, default_height=200)
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, border_width=10)

    def say(**what):
        print(json.dumps(what), flush=True)
    button = Gtk.Button(label="Count up")
    button.connect("clicked", lambda _b: say(pressed=True))
    words, secret = Gtk.Entry(), Gtk.Entry(visibility=False)
    words.get_accessible().set_name("Words")
    secret.get_accessible().set_name("Secret")
    words.connect("changed", lambda e: say(words=e.get_text()))
    secret.connect("changed", lambda e: say(secret=e.get_text()))
    for x in (button, words, secret):
        box.add(x)
    w.add(box)
    w.connect("destroy", Gtk.main_quit)
    w.show_all()
    say(ready=True)
    Gtk.main()


def run(file):
    if Gtk.init_check([])[0] is False:
        print("This check needs a desktop.")
        return 1
    results, loop = [], GLib.MainLoop()
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    p = subprocess.Popen([sys.executable, "-c", "from larkhand.check import target; target()"], cwd=here, stdout=subprocess.PIPE)
    saw = []
    threading.Thread(target=lambda: [saw.append(json.loads(line)) for line in p.stdout], daemon=True).start()
    computer = Computer(make_screen(), on_wayland(), on_main)

    def must(yes, why):
        if not yes:
            raise AssertionError(why)

    def until(f, seconds=5):
        end = time.monotonic() + seconds
        while not f() and time.monotonic() < end:
            time.sleep(0.05)
        return f()

    def last(key):
        return next((s[key] for s in reversed(saw) if key in s), None)

    def plan():
        got = Interpreter(system="linux").understand("open calculator then mute").line()
        must(got == "app.open(app=calculator) \u2192 vol.mute", got)
        return got

    def front():
        must(until(lambda: computer.do("front").endswith("\t" + TITLE), 20), repr(computer.do("front")))

    def press():
        hit = until(lambda: computer.do("find", "count up", "0"), 10)
        must(hit, "not found")
        computer.do("press", hit.split("\t")[0])
        must(until(lambda: last("pressed")), "nothing was pressed")
        must(sum("pressed" in s for s in saw) == 1, "pressed more than once")

    def choose(name):
        computer.do("press", computer.do("find", name, "0").split("\t")[0])
        time.sleep(0.3)

    def typing():
        choose("words")
        must(computer.do("focus") == "text\tWords", computer.do("focus"))
        computer.do("type", "Caf\u00e9 \u2013 100%")
        must(until(lambda: last("words") == "Caf\u00e9 \u2013 100%"), repr(last("words")))

    def keys():
        computer.do("keys", "ctrl+a")
        computer.do("keys", "x")
        must(until(lambda: last("words") == "x"), repr(last("words")))

    def password():
        choose("secret")
        must(computer.do("focus").startswith("password"), computer.do("focus"))
        try:
            computer.do("type", "no")
        except Exception as e:
            must("password" in str(e), str(e))
        time.sleep(0.5)
        must(not last("secret"), "something was typed into the password box")

    def place():
        computer.do("win", "place", "left")

        def box():
            return computer.screen.seen(computer._target())
        area = computer._area(computer._target())
        must(until(lambda: abs(box()[0] - area[0]) < 12 and abs(box()[2] - area[2] // 2) < 12), "%r in %r" % (box(), area))
        return "%r in %r" % (box(), area)

    def trash():
        path = os.path.join(os.path.expanduser("~"), "larkhand-check-%d.txt" % os.getpid())
        with open(path, "w", encoding="utf-8") as f:
            f.write("made by Larkhand's check")
        must(computer.do("files.trash", path) == "1 item" and not os.path.exists(path), "still there")

    def apps():
        n = len(computer.apps())
        must(n > 0, "no apps")
        return "%d apps" % n

    def camera():
        gi.require_version("Soup", "3.0")
        gi.require_version("WebKit2", "4.1")
        from .handview import Hands
        seen, stopped, view = [], [], []

        def show():
            view.append(Hands(settings.checked({}), computer.screen, stopped.append, True, seen.append))
            view[0].show_all()
        on_main(show)
        until(lambda: stopped or any("checked" in m or "error" in m for m in seen), 90)
        on_main(view[0].finish)
        must(any("checked" in m for m in seen), repr((stopped or seen or ["nothing came"])[-1]))
        return repr(seen[-1])

    def work():
        for name, f in (("plan", plan), ("the window in front", front), ("press a button by name", press), ("a text box takes words", typing),
                        ("keys", keys), ("a password box is left alone", password), ("put a window on the left", place),
                        ("a file goes to the Trash", trash), ("apps", apps), ("camera window", camera)):
            try:
                ok, said = True, f() or "ok"
            except Exception as e:   # every result is written down, good or bad
                ok, said = False, "%s: %s" % (type(e).__name__, e)
            results.append({"name": name, "ok": ok, "said": said})
        GLib.idle_add(loop.quit)
    threading.Thread(target=work, daemon=True).start()
    loop.run()
    p.terminate()
    p.wait()
    computer.close()
    good = all(r["ok"] for r in results)
    with open(file, "w", encoding="utf-8") as f:
        json.dump({"good": good, "results": results}, f, indent=2, ensure_ascii=False)
    return 0 if good else 1
