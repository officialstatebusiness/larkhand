"""Larkhand's smaller windows: the yes or no question, the command list, history and settings."""
from gi.repository import Gdk, Gtk, Pango

from . import safety
from .wording import WORDS, load


def gesture_words(settings):
    """The words each gesture stands for: the usual ones, with the person's own on top."""
    return dict(WORDS["gestures"]["linux"], **settings["gestures"])


def label(words, dim=False):
    w = Gtk.Label(label=words, xalign=0, wrap=True, max_width_chars=58)
    if dim:
        w.get_style_context().add_class("dim-label")
    return w


class Question(Gtk.Window):
    """Stays on top, but doesn't take the keyboard from the app you are using. Return, Escape and closing all mean no."""

    def __init__(self, words, keyboard, done):
        super().__init__(title="Larkhand asks", resizable=False, window_position=Gtk.WindowPosition.CENTER, icon_name="larkhand")
        self.done = done
        self.set_keep_above(True)
        self.stick()
        self.set_skip_taskbar_hint(True)
        self.set_accept_focus(keyboard)
        self.set_focus_on_map(keyboard)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=16, border_width=18)
        box.add(label(words))
        row = Gtk.ButtonBox(layout_style=Gtk.ButtonBoxStyle.END, spacing=8)
        for name, yes in (("_Yes", True), ("_No", False)):
            b = Gtk.Button(label=name, use_underline=True)
            b.connect("clicked", lambda _b, y=yes: self.answer(y))
            row.add(b)
        box.add(row)
        self.add(box)
        self.set_focus(b)
        self.connect("key-press-event", self._key)
        self.connect("delete-event", lambda *_: self.answer(False) or True)

    def _key(self, _w, e):
        if e.keyval == Gdk.KEY_Escape:
            self.answer(False)
            return True

    def answer(self, yes):
        done, self.done = self.done, None
        if done:
            self.destroy()
            done(yes)


def _scrolled(child):
    s = Gtk.ScrolledWindow(expand=True)
    s.add(child)
    return s


def show_list(parent, title, about, lines):
    w = Gtk.Window(title=title, transient_for=parent, default_width=560, default_height=480, icon_name="larkhand")
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, border_width=12)
    box.add(label(about, True))
    text = label("\n".join(lines))
    text.set_selectable(True)
    text.set_yalign(0)
    box.add(_scrolled(text))
    w.add(box)
    _close_on_escape(w)
    w.show_all()


def _close_on_escape(w):
    w.connect("key-press-event", lambda _w, e: e.keyval == Gdk.KEY_Escape and (w.destroy() or True))


def show_commands(parent, interpreter):
    """Everything you can say, with a search box."""
    w = Gtk.Window(title="Everything you can say", transient_for=parent, default_width=780, default_height=560, icon_name="larkhand")
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, border_width=10)
    find = Gtk.SearchEntry(placeholder_text="Search")
    titles, store = load("commands.json")["groups"], Gtk.ListStore(str, str, str, str)

    def fill(*_):
        store.clear()
        want, last = find.get_text().strip().lower(), None
        for c in sorted(interpreter.commands, key=lambda c: list(titles).index(c.group)):
            no = c.unavailable.get("linux")
            what, say = c.summary + (" (not on Linux)" if no else ""), ", or ".join(c.examples[:2])
            if want in (what + " " + say).lower():
                store.append([titles[c.group] if c.group != last else "", what, say, no or what])
                last = c.group
    find.connect("search-changed", fill)
    fill()
    view = Gtk.TreeView(model=store, tooltip_column=3, enable_search=False)
    for i, name in enumerate(("", "What it does", "Say, for example")):
        cell = Gtk.CellRendererText(weight=Pango.Weight.BOLD if i == 0 else Pango.Weight.NORMAL, ellipsize=Pango.EllipsizeMode.END if i else Pango.EllipsizeMode.NONE)
        view.append_column(Gtk.TreeViewColumn(name, cell, text=i, expand=i > 0, resizable=True))
    box.add(find)
    box.add(_scrolled(view))
    w.add(box)
    _close_on_escape(w)
    w.show_all()


CHECKS = {
    "listening": (("alwaysListening", "Keep listening for the name \u201cLarkhand\u201d (keeps the microphone on)"),
                  ("requireHey", "Only after \u201chey\u201d or \u201cokay\u201d, as in \u201chey Larkhand\u201d")),
    "general": (("speak", "Speak the answers to spoken requests"), ("punctuation", "Turn spoken \u201ccomma\u201d and \u201cquestion mark\u201d into marks"),
                ("clock24", "24-hour clock"), ("fahrenheit", "Fahrenheit"),
                ("online", "Go online for weather and page reading without asking each time")),
    "hands": (("practice", "Practice: show what it sees but do nothing"), ("raiseToStart", "Start only after an open hand is held still"),
              ("drag", "Pinch and move drags instead of scrolling"), ("edgeScroll", "Scroll when pointing at the edge of the view"),
              ("holdClick", "Click by holding the pointing hand still"), ("headPointer", "Move the pointer with the head"),
              ("dwellClick", "Click by holding the head still"), ("tiltScroll", "Scroll by tilting the head"), ("mouthClick", "Click by opening the mouth"))}
GESTURES = (("swipe.left", "Flick left"), ("swipe.right", "Flick right"), ("swipe.up", "Flick up"), ("swipe.down", "Flick down"),
            ("thumbUp", "Thumbs up"), ("thumbDown", "Thumbs down"))


def ask_settings(parent, settings, speech_problem):
    """Changes settings in place. True when Save was pressed."""
    d = Gtk.Dialog(title="Larkhand settings", transient_for=parent, modal=True, default_width=560, icon_name="larkhand")
    d.add_button("Cancel", Gtk.ResponseType.CANCEL)
    d.add_button("Save", Gtk.ResponseType.OK)
    d.set_default_response(Gtk.ResponseType.OK)
    tabs, save = Gtk.Notebook(), []

    def page(title, about):
        p = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, border_width=14)
        p.add(label(about))
        tabs.append_page(p, Gtk.Label(label=title))
        return p

    def checks(p, group):
        for key, words in CHECKS[group]:
            c = Gtk.CheckButton(label=words, active=settings[key])
            p.add(c)
            save.append(lambda key=key, c=c: settings.__setitem__(key, c.get_active()))

    def write(p, words, now, put):
        e = Gtk.Entry(text=now, activates_default=True)
        e.get_accessible().set_name(words)
        p.add(label(words))
        p.add(e)
        save.append(lambda: put(e.get_text().strip()))

    def slide(p, words, key, low):
        s = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, low, 1, 0.05)
        s.set_draw_value(False)
        s.set_value(settings[key])
        s.get_accessible().set_name(words)
        p.add(label(words))
        p.add(s)
        save.append(lambda: settings.__setitem__(key, round(s.get_value(), 2)))

    p = page("General", "Larkhand always asks before anything that may not be undone: the Trash, forcing an app to close, restart, shut down, "
                        "sleep, sign out, buttons like Send or Delete, and Return in messaging apps. Nothing here turns that off.")
    when = Gtk.ComboBoxText()
    for words in ("Ask only then", "Also ask before typing, clicking and other changes", "Ask before everything"):
        when.append_text(words)
    when.set_active(safety.LEVELS.index(settings["confirm"]))
    when.get_accessible().set_name("When to ask")
    p.add(when)
    save.append(lambda: settings.__setitem__("confirm", safety.LEVELS[when.get_active()]))
    checks(p, "general")
    write(p, "Your usual place, for the weather", settings["place"], lambda v: settings.__setitem__("place", v))
    write(p, "Search address (the words you search for are sent to this site)", settings["search"], lambda v: settings.__setitem__("search", v))

    p = page("Listening", speech_problem or "Speech is understood on this computer by the engine you added. Hold Ctrl+Alt+Space to talk, or switch on the name.")
    checks(p, "listening")
    slide(p, "How easily it hears its name", "sensitivity", 0)

    p = page("Hands and head", "Point to move the pointer, pinch to click, pinch and hold for a right click, pinch and move to scroll, make a fist to pause. "
                               "A click you make with your hand is your own click: Larkhand doesn't ask about it.")
    checks(p, "hands")
    slide(p, "How far the hand has to move (further right is further)", "reach", 0.3)

    p = page("Gestures", "What each gesture says for you. Any command works; leave it empty for nothing.")
    now = gesture_words(settings)
    for key, words in GESTURES:
        was = now.get(key, "")
        write(p, words, was, lambda v, key=key, was=was: v != was and settings["gestures"].__setitem__(key, v))
    d.get_content_area().add(tabs)
    d.show_all()
    ok = d.run() == Gtk.ResponseType.OK
    if ok:
        for f in save:
            f()
    d.destroy()
    return ok
