"""The small window, the tray icon and the off switch. Ties listening, hands, questions and the worker together."""
import queue
import threading
import time

import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

from . import dialogs, listen, settings as store  # noqa: E402
from .computer import Computer  # noqa: E402
from .ear import Ear, Voice  # noqa: E402
from .heard import heard  # noqa: E402
from .net import fetch  # noqa: E402
from .portal import Portal  # noqa: E402
from .runner import Problem, Runner  # noqa: E402
from .safety import yes_or_no  # noqa: E402
from .understanding import Interpreter, WakeWord  # noqa: E402

TALK, OFF = 0x20, 0xFF1B   # the space and escape keys


def on_wayland():
    return "wayland" in type(Gdk.Display.get_default()).__name__.lower()


def on_main(f):
    """Runs f on the window's thread and gives back what it returned, or raises what it raised."""
    if threading.current_thread() is threading.main_thread():
        return f()
    done, out = threading.Event(), []

    def work():
        try:
            out.extend((True, f()))
        except Exception as e:   # handed back to the worker that asked
            out.extend((False, e))
        done.set()
        return False
    GLib.idle_add(work)
    if not done.wait(20):
        raise Problem("The desktop isn't answering.")
    if not out[0]:
        raise out[1]
    return out[1]


def make_screen():
    """The pointer and keyboard of this desktop: X11, or on Wayland its own permission question."""
    if on_wayland():
        d = Gdk.Display.get_default()
        boxes = [d.get_monitor(i).get_geometry() for i in range(d.get_n_monitors())]
        x, y = min(b.x for b in boxes), min(b.y for b in boxes)
        return Portal((x, y, max(b.x + b.width for b in boxes) - x, max(b.y + b.height for b in boxes) - y))
    from .x11 import X11
    return X11()


class Front(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Larkhand", icon_name="larkhand", default_width=440, default_height=230,
                         window_position=Gtk.WindowPosition.CENTER)
        self.file = store.path()
        self.settings = store.load(self.file)
        self.wayland = on_wayland()
        self.screen = make_screen()
        self.computer = Computer(self.screen, self.wayland, on_main, lambda: on_main(self._step_aside))
        self.interpreter = Interpreter(self._name(), self.computer.knows, self.settings["shortcuts"])
        self.runner = Runner(self.computer, self, self.settings, self.interpreter, fetch)
        self.ear, self.voice = Ear(self.hear, self._partial, self._trouble), Voice()
        self.jobs, self.round, self.spoken = queue.Queue(), 0, False
        self.hands = self.question = self.keys = None
        self.on, self.talking, self.locked, self.open_until = True, False, False, 0.0
        self.closing = self.arming = 0
        self._build()
        self._tray()
        self._watch_lock()
        self._hot_keys(True)
        threading.Thread(target=self._work, name="worker", daemon=True).start()
        self.connect("delete-event", self._closed)
        self.listening()

    def _name(self):
        return WakeWord("larkhand", self.settings["sensitivity"], self.settings["requireHey"])

    def _build(self):
        bar = Gtk.MenuBar()
        for words, act in (("_Commands", self.show_commands), ("_History", self.show_history), ("_Settings", self.show_settings), ("_Quit", self.quit)):
            bar.add(self._item(words, act))
        self.box = Gtk.Entry(placeholder_text="Type a command, like: open calculator")
        self.box.get_accessible().set_name("Command")
        self.box.connect("activate", self._typed)
        hello = "Hello. Type above" + (", or press Listen and speak." if self.wayland else ", or hold Ctrl+Alt+Space and speak.")
        self.reply = Gtk.Label(label=hello, xalign=0, yalign=0, wrap=True, selectable=True, max_width_chars=50, can_focus=False)
        self.state = Gtk.Label(xalign=0, ellipsize=3)
        self.state.get_style_context().add_class("dim-label")
        self.listen_button, self.hand_button, self.off_button = Gtk.Button(label="Listen"), Gtk.Button(label="Hands on"), Gtk.Button()
        self.off_label = Gtk.Label()
        self.off_button.add(self.off_label)
        self.listen_button.connect("clicked", lambda _b: self.listen_for(6))
        self.hand_button.connect("clicked", lambda _b: self.switch_hands(self.hands is None))
        self.off_button.connect("clicked", lambda _b: self.switch(not self.on))
        row = Gtk.Box(spacing=8, homogeneous=True)
        for b in (self.listen_button, self.hand_button, self.off_button):
            row.pack_start(b, True, True, 0)
        inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, border_width=12)
        inner.add(self.box)
        scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, expand=True)
        scroll.add(self.reply)
        inner.add(scroll)
        inner.add(row)
        inner.add(self.state)
        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.add(bar)
        outer.add(inner)
        self.add(outer)
        outer.show_all()

    @staticmethod
    def _item(words, act):
        i = Gtk.MenuItem(label=words, use_underline=True)
        i.connect("activate", lambda _i: act())
        return i

    def _tray(self):
        menu = Gtk.Menu()
        self.tray_hands, self.tray_off = self._item("", lambda: self.switch_hands(self.hands is None)), self._item("", lambda: self.switch(not self.on))
        for i in (self._item("Open Larkhand", self.front), self._item("Listen now", lambda: self.listen_for(6)), self.tray_hands, self.tray_off,
                  Gtk.SeparatorMenuItem(), self._item("Quit", self.quit)):
            menu.add(i)
        menu.show_all()
        self.menu, self.icon, self.in_tray = menu, None, lambda: False
        for name in ("AyatanaAppIndicator3", "AppIndicator3"):
            try:
                gi.require_version(name, "0.1")
                kind = getattr(__import__("gi.repository", fromlist=[name]), name)
            except (ValueError, ImportError, AttributeError):
                continue
            self.icon = kind.Indicator.new("larkhand", "larkhand", kind.IndicatorCategory.APPLICATION_STATUS)
            self.icon.set_status(kind.IndicatorStatus.ACTIVE)
            self.icon.set_title("Larkhand")
            self.icon.set_menu(menu)
            self.in_tray = lambda: self.icon.get_property("connected")
            return
        if not self.wayland:
            self.icon = Gtk.StatusIcon(icon_name="larkhand", tooltip_text="Larkhand")
            self.icon.connect("activate", lambda _i: self.front())
            self.icon.connect("popup-menu", lambda _i, button, when: menu.popup(None, None, None, None, button, when))
            self.in_tray = self.icon.is_embedded

    # Requests -----------------------------------------------------------------------------------------------------

    def _typed(self, box):
        words = box.get_text().strip()
        box.set_text("")
        if words:
            self.submit(words, False)

    def submit(self, words, by_voice):
        """A request from any door: typed, spoken or a gesture."""
        if not self.on:
            return
        answer = yes_or_no(words) if self.question else None
        if answer is not None:
            self.question.answer(answer)
            return
        steps = self.interpreter.understand(words).steps
        if len(steps) == 1 and steps[0].command.id in ("k.cancel", "k.hush", "k.pause"):
            self._do(steps[0].command.id[2:])   # at once, not after whatever is being done now
            return
        self.state.set_text("\u201c%s\u201d" % words)
        self.spoken = by_voice
        self.jobs.put((words, self.round))

    def _work(self):
        while True:
            words, when = self.jobs.get()
            if when != self.round:
                continue
            try:
                self.runner.run(words)
            except Exception as e:   # one bad request must not end the app
                self.tell("That went wrong (%s)." % (str(e).strip() or type(e).__name__), False)

    def cancel_all(self):
        self.round += 1
        self.runner.cancelled = True
        if self.question:
            self.question.answer(False)
        self.voice.hush()

    # Called by the runner, from the worker ------------------------------------------------------------------------

    def _later(self, f, *args):
        GLib.idle_add(lambda: f(*args) and False)

    def tell(self, words, aloud):
        self._later(self._tell, words, aloud)

    def _tell(self, words, aloud):
        self.reply.set_text(words)
        if not self.on:
            return
        if aloud or self.settings["speak"] and self.spoken:
            self.voice.say(words)
        elif not self.is_visible() or self.get_window().get_state() & Gdk.WindowState.ICONIFIED:
            self._notify(words)

    def _notify(self, words):
        n = Gio.Notification.new("Larkhand")
        n.set_body(words)
        self.get_application().send_notification("reply", n)

    def ask(self, words):
        """Shows Yes and No and waits. Silence for 30 seconds is a no."""
        done, out = threading.Event(), [False]

        def answered(yes):
            self.question, out[0] = None, yes
            if self.hands:
                self.hands.core.question = False
            done.set()
            self.listening()

        def show():
            if not self.on:
                done.set()
                return
            self.question = dialogs.Question(words, self.is_active(), answered)
            if self.hands:
                self.hands.core.question = True
            self.question.show_all()
            if self.spoken and self.settings["speak"]:
                self.voice.say(words)
            self.listening()
        self._later(show)
        ok = done.wait(30) and out[0]
        self._later(lambda: self.question and self.question.answer(False))
        return ok

    def do(self, what):
        self._later(self._do, what)

    def _do(self, what):
        if what == "cancel":
            self.cancel_all()
            self.reply.set_text("Stopped.")
        else:
            {"timers": self.arm, "shortcuts": self.save, "hands.on": lambda: self.switch_hands(True), "hands.off": lambda: self.switch_hands(False),
             "pause": lambda: self.switch(False), "hush": self.voice.hush, "help": self.show_commands, "history": self.show_history,
             "settings": self.show_settings}[what]()

    # Listening ----------------------------------------------------------------------------------------------------

    def _hot_keys(self, wanted):
        """Ctrl + Alt: Space to talk, Escape to turn everything off. Wayland leaves such keys to the desktop's own settings."""
        if self.wayland:
            return
        if self.keys is None:
            from .x11 import X11
            self.keys = X11()
            GLib.io_add_watch(self.keys.fileno(), GLib.PRIORITY_DEFAULT, GLib.IOCondition.IN, self._hot_key)
        self.keys.ungrab()
        self.talk_key = self.keys.grab(TALK) if wanted else None
        self.off_key = self.keys.grab(OFF) if wanted else None
        if wanted and self.talk_key is None:
            self.reply.set_text("Another app uses Ctrl+Alt+Space, so use the Listen button.")

    def _hot_key(self, *_):
        for code, pressed in self.keys.events():
            if code == self.off_key and pressed:
                self.switch(False)
            elif code == self.talk_key and pressed and self.on:
                self.talking = True
                self.voice.hush()
                self.listening()
            elif code == self.talk_key and not pressed and self.talking:
                self.talking = False
                self.ear.end()
                self._keep_open(2.5)
        return True

    def _keep_open(self, seconds):
        self.open_until = time.monotonic() + seconds
        if self.closing:
            GLib.source_remove(self.closing)

        def close():
            self.closing = 0
            self.listening()
            return False
        self.closing = GLib.timeout_add(int(seconds * 1000) + 20, close)

    def listen_for(self, seconds):
        if self.on:
            self.voice.hush()
            self._keep_open(seconds)
            self.listening()

    def _is_open(self):
        return self.talking or time.monotonic() < self.open_until

    def listening(self):
        """Opens the microphone only as far as it is needed right now, and says which."""
        is_open, always = self._is_open(), self.settings["alwaysListening"] and not getattr(self, "deaf", False)
        mode = "off" if not self.on or self.locked else \
            ("answer" if is_open or self.ear.now != "off" and self.spoken or always else "off") if self.question else \
            "open" if is_open else "named" if always else "off"
        try:
            self.ear.want(mode)
        except Problem as p:
            self._trouble(str(p))
            return
        on, now = self.on, self.ear.now
        if self.hands:
            self.hands.core.talking = now == "open"
        for w in (self.listen_button, self.hand_button, self.box, self.tray_hands):
            w.set_sensitive(on)
        words = "Turn off" if on else "Turn on"
        self.off_label.set_markup("<b>%s</b>" % words)
        self.tray_off.set_label(words)
        words = "Hands off" if self.hands else "Hands on"
        self.hand_button.set_label(words)
        self.tray_hands.set_label(words)
        idle = "Microphone off." + ("" if self.wayland else " Hold Ctrl+Alt+Space to talk.")
        self.state.set_text("Off. Nothing is listening or watching." if not on else
                            {"open": "Listening\u2026", "named": "Say \u201cLarkhand\u201d and a command.", "answer": "Say yes or no."}.get(now, idle)
                            + (" Hands on." if self.hands else ""))

    def _partial(self, words):
        self.state.set_text(words + "\u2026")

    def _trouble(self, words):
        """No listening for now; the saved choice stays."""
        self.deaf, self.talking, self.open_until = True, False, 0.0
        self.reply.set_text(words)
        self.listening()

    def hear(self, guesses):
        if not self.on or self.voice.speaking and not self.talking:
            return   # that was Larkhand's own voice
        what = heard(self.interpreter, guesses, self._is_open(), self.question is not None)
        if what in ("yes", "no"):
            if self.question:
                self.question.answer(what == "yes")
        elif what == "awake":
            self.listen_for(6)
        elif what:
            if not self.talking:
                self.open_until = 0.0
            self.listening()
            self.submit(what[4:], True)

    # Hands --------------------------------------------------------------------------------------------------------

    def switch_hands(self, wanted):
        if wanted == (self.hands is not None) or wanted and (not self.on or self.locked):
            return
        if not wanted:
            hands, self.hands = self.hands, None
            hands.finish()
            if not self.wayland:
                hands.screen.close()
            self.listening()
            return
        try:
            gi.require_version("Soup", "3.0")
            gi.require_version("WebKit2", "4.1")
            from .handview import Hands
        except (ValueError, ImportError):
            self.reply.set_text("Hand control needs the desktop's web view part (WebKitGTK 4.1), which is missing here. The guide says how to add it.")
            return
        screen = self.screen if self.wayland else make_screen()   # its own line to the screen, so typing never slows the pointer
        self.hands = Hands(self.settings, screen, self._hand_action)
        self.hands.core.question = self.question is not None
        self.hands.show_all()
        if self.wayland and not self.settings["practice"]:
            self.screen.ask_soon(lambda words: self._later(self._hand_action, "stop " + words))
        self.listening()

    def _hand_action(self, action):
        what, _, rest = action.partition(" ")
        if what == "run":
            self.submit(rest, False)
        elif what == "listen":
            self.listen_for(6)
        elif what in ("yes", "no"):
            if self.question:
                self.question.answer(what == "yes")
        elif what == "stop":
            self.reply.set_text(rest)
            self._later(self.switch_hands, False)

    # The off switch -----------------------------------------------------------------------------------------------

    def switch(self, wanted):
        self.on = wanted
        if not wanted:
            self.cancel_all()
            self.talking, self.open_until = False, 0.0
            self.switch_hands(False)
            self.ear.close()
            if self.wayland:
                self.screen.close()   # gives the desktop's permission back
        self.deaf = False
        self.reply.set_text("On again." if wanted else "Everything is off. Timers keep running.")
        self._hot_keys(wanted)
        self.listening()

    def _watch_lock(self):
        """Stops listening and watching while the screen is locked, and looks at the timers again after sleep."""
        self.buses = []
        for kind, face, signal, act in (
                (Gio.BusType.SESSION, "org.freedesktop.ScreenSaver", "ActiveChanged", self._lock), (Gio.BusType.SESSION, "org.gnome.ScreenSaver", "ActiveChanged", self._lock),
                (Gio.BusType.SESSION, "org.cinnamon.ScreenSaver", "ActiveChanged", self._lock), (Gio.BusType.SESSION, "org.mate.ScreenSaver", "ActiveChanged", self._lock),
                (Gio.BusType.SESSION, "org.xfce.ScreenSaver", "ActiveChanged", self._lock),
                (Gio.BusType.SYSTEM, "org.freedesktop.login1.Manager", "PrepareForSleep", lambda going: going or self.take_due())):
            try:
                bus = Gio.bus_get_sync(kind, None)
            except GLib.Error:
                continue
            bus.signal_subscribe(None, face, signal, None, None, Gio.DBusSignalFlags.NONE, lambda *a, act=act: act(a[5].unpack()[0]))
            self.buses.append(bus)

    def _lock(self, locked):
        self.locked = bool(locked)
        if self.locked:
            self.talking, self.open_until = False, 0.0
            self.switch_hands(False)
            if self.question:
                self.question.answer(False)
        self.listening()

    # Timers -------------------------------------------------------------------------------------------------------

    def arm(self):
        if self.arming:
            GLib.source_remove(self.arming)
            self.arming = 0
        due = self.runner.timers.next_due()
        if due is not None:
            def ring():
                self.arming = 0
                self.take_due()
                return False
            self.arming = GLib.timeout_add(int(min(max(due - time.time(), 0) * 1000 + 20, 2 ** 31)), ring)

    def take_due(self):
        for words in self.runner.timers.take_due():
            Gdk.Display.get_default().beep()
            self.reply.set_text(words)
            self._notify(words)
            if self.on and self.settings["speak"] and not self.locked:
                self.voice.say(words)
        self.arm()

    # Windows of its own -------------------------------------------------------------------------------------------

    def _step_aside(self):
        if self.is_active():
            self.iconify()

    def front(self):
        self.show()
        self.deiconify()
        self.present()
        self.box.grab_focus()

    def save(self):
        try:
            store.save(self.settings, self.file)
        except OSError as e:
            self.reply.set_text("Your settings couldn't be saved (%s)." % e.strerror)

    def _parent(self):
        return self if self.is_visible() else None

    def show_commands(self):
        dialogs.show_commands(self._parent(), self.interpreter)

    def show_history(self):
        dialogs.show_list(self._parent(), "History", "Since Larkhand was opened. This list is never saved.", list(self.runner.history) or ["Nothing yet."])

    def show_settings(self):
        if not dialogs.ask_settings(self._parent(), self.settings, listen.missing()):
            return
        self.save()
        self.interpreter.wake = self._name()
        self.deaf = False
        if self.hands:
            self.switch_hands(False)
            self.switch_hands(True)
        self.listening()

    def _closed(self, *_):
        if self.in_tray():
            self.hide()
            self._notify("Larkhand is still here, in the tray. Its menu has Quit.")
        else:
            self.iconify()   # no tray on this desktop: stay reachable
        return True

    def quit(self):
        self.on = False
        self.cancel_all()
        self.switch_hands(False)
        self.ear.close()
        self.computer.close()
        if self.keys:
            self.keys.ungrab()
        self.screen.close()
        self.get_application().quit()


class App(Gtk.Application):
    """One Larkhand at a time. Starting it again with --listen or --off tells the one that is running."""

    def __init__(self):
        super().__init__(application_id="io.github.officialstatebusiness.Larkhand", flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
        self.main = None

    def do_command_line(self, line):
        order = line.get_arguments()[1:]
        first = self.main is None
        if first:
            try:
                self.main = Front(self)
            except Problem as p:
                print(p)
                return 1
        if "--off" in order:
            self.main.switch(False)
        elif "--listen" in order:
            self.main.listen_for(6)
        if first or not order:
            self.main.front()
        return 0


def run(args):
    if Gdk.Display.get_default() is None:
        print("Larkhand needs a desktop to run on. \u201clarkhand --plan\u201d works without one.")
        return 1
    GLib.set_prgname("io.github.officialstatebusiness.Larkhand")
    GLib.set_application_name("Larkhand")
    return App().run(["larkhand"] + args)
