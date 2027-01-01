"""Reads and presses the controls of other apps through the desktop's accessibility service (AT-SPI).
Runs as a small separate program that starts when needed and leaves after two quiet minutes, so an app that
doesn't answer can never hang Larkhand. The decisions are plain functions on simple nodes, so they can be tested anywhere.

A node has: role, name, states (a set of words), children(), actions, and the methods do(i), focus(), middle(), text(), chosen()."""
import json
import sys
import time

from . import helpers

PRESSABLE = {"push button", "button", "toggle button", "link", "check box", "radio button", "menu item", "check menu item",
             "radio menu item", "menu", "page tab", "list item", "combo box", "entry", "text", "tree item", "icon", "table cell",
             "spin button", "slider", "switch", "push button menu", "password text", "editbar"}
BOXES = {"entry", "text", "password text", "spin button", "editbar"}
WORDS = {"label", "static", "paragraph", "heading", "text", "link", "section", "list item", "table cell", "document text", "terminal"}
DOCUMENTS = {"document web", "document frame", "document text", "document"}
SKIP = {"password text"}
LIMIT, TIME = 6000, 2.5


def walk(top, until=None, all_of_it=False):
    """Everything on screen under a node, in reading order, within a limit of time and number."""
    until = until or time.monotonic() + TIME
    stack, n = [top], 0
    while stack and n < LIMIT and time.monotonic() < until:
        node = stack.pop()
        n += 1
        if node is not top and not all_of_it and not ("showing" in node.states or "visible" in node.states and node.role in DOCUMENTS):
            continue
        yield node
        stack.extend(reversed(node.children()))


def focus_kind(node):
    """password, text, other or unknown. A terminal is unknown: it can be asking for a password without saying so."""
    if node is None or node.role == "terminal":
        return "unknown"
    if node.role == "password text":
        return "password"
    return "text" if "editable" in node.states else "other"


def focused(window):
    found = None
    for node in walk(window):
        if "focused" in node.states:
            found = node   # the innermost one
    return found


def best(nodes, target, nth):
    nodes = [n for n in nodes if n.name]
    at = helpers.pick(target, nth, [n.name for n in nodes])
    return None if at is None else nodes[at]


def find(window, target, nth):
    """Things made to be pressed come first; plain words are only tried when none of those fits."""
    nodes = [n for n in walk(window) if n is not window and n.name]
    press = [n for n in nodes if n.role in PRESSABLE or n.actions]
    return best(press, target, nth) or best([n for n in nodes if n not in press], target, nth)


def find_in_menu(window, item, menu, settle=time.sleep):
    top = best([n for n in walk(window) if n.role == "menu"], menu, 0)
    if top is None:
        return None
    for turn in range(2):
        inside = [n for n in walk(top, all_of_it=True) if n is not top and "menu item" in n.role or n.role == "menu" and n is not top]
        hit = best(inside, item, 0)
        if hit is not None or turn:
            return hit
        if top.actions:
            top.do(0)   # some apps only fill a menu when it opens
            settle(0.4)
    return None


def press(node):
    """Presses a control its own way. Returns a point to click when it has no way of its own, else None."""
    if node.role in BOXES and node.focus():
        return None
    for i, name in enumerate(node.actions):
        if name.lower() in ("click", "press", "activate", "jump", "toggle", "open", "select", "check", "uncheck", "") and node.do(i):
            return None
    return node.middle()


def names(window):
    out = []
    for n in walk(window):
        if n.name and n.role in PRESSABLE and n.name not in out:
            out.append(n.name)
    return out


def words(window, page=False, most=2000):
    """The words on show, without repeats and never from a password box."""
    top = window
    if page:
        top = next((n for n in walk(window) if n.role in DOCUMENTS), window)
    out, size = [], 0
    for n in walk(top):
        if n.role in SKIP or n.role not in WORDS:
            continue
        text = " ".join((n.text() or n.name or "").replace("\ufffc", " ").split())
        if not text or any(text in o for o in out[-6:]):
            continue
        out.append(text)
        size += len(text) + 1
        if size > most:
            break
    text = "\n".join(out)
    return text if len(text) <= most else text[:most].rstrip() + "\u2026"


class Real:
    """One control of a real app. Anything that has gone away simply reads as empty."""
    lib = None

    def __init__(self, a):
        self.a, self._states, self._children = a, None, None
        self.role = self._ask(a.get_role_name) or ""
        self.name = " ".join((self._ask(a.get_name) or "").split())

    @classmethod
    def _ask(cls, f, *args):
        from gi.repository import GLib
        try:
            return f(*args)
        except GLib.Error:
            return None

    @property
    def states(self):
        if self._states is None:
            s, kind = self._ask(self.a.get_state_set), self.lib.StateType
            self._states = set() if s is None else {n for n, v in (
                ("showing", kind.SHOWING), ("visible", kind.VISIBLE), ("focused", kind.FOCUSED), ("editable", kind.EDITABLE), ("active", kind.ACTIVE)) if s.contains(v)}
        return self._states

    def children(self):
        if self._children is None:
            count = min(self._ask(self.a.get_child_count) or 0, 1000)
            kids = (self._ask(self.a.get_child_at_index, i) for i in range(count))
            self._children = [Real(k) for k in kids if k is not None]
        return self._children

    @property
    def actions(self):
        n = self._ask(self.a.get_n_actions) if self._ask(self.a.get_action_iface) else 0
        return [self._ask(self.a.get_action_name, i) or "" for i in range(n or 0)]

    def do(self, i):
        return bool(self._ask(self.a.do_action, i))

    def focus(self):
        part = self._ask(self.a.get_component_iface)
        return bool(part and self._ask(part.grab_focus))

    def middle(self):
        part = self._ask(self.a.get_component_iface)
        r = part and self._ask(part.get_extents, self.lib.CoordType.SCREEN)
        return [r.x + r.width // 2, r.y + r.height // 2] if r and r.width > 0 and r.height > 0 else None

    def text(self):
        t = self._ask(self.a.get_text_iface)
        return (self._ask(self.lib.Text.get_text, t, 0, min(self._ask(t.get_character_count) or 0, 4000)) if t else None) or ""

    def chosen(self):
        t = self._ask(self.a.get_text_iface)
        if not t or not self._ask(t.get_n_selections):
            return ""
        r = self._ask(t.get_selection, 0)
        return self._ask(self.lib.Text.get_text, t, r.start_offset, min(r.end_offset, r.start_offset + 20000)) or "" if r else ""


class Server:
    def __init__(self, lib, mine):
        self.lib, self.mine, self.found = lib, mine, []
        Real.lib = lib

    def windows(self):
        desk = self.lib.get_desktop(0)
        desk.clear_cache()
        out = []
        for app in Real(desk).children():
            if Real._ask(app.a.get_process_id) != self.mine:
                out += [(app, w) for w in app.children() if w.role in ("frame", "window", "dialog", "alert", "file chooser")]
        return out

    def front(self, title=None):
        """The active window. When the screen said which title is in front, that one must match too."""
        active = [(a, w) for a, w in self.windows() if "active" in w.states]
        exact = [x for x in active if title and x[1].name == " ".join(title.split())]
        return (exact or active or [(None, None)])[0]

    def answer(self, what, a):
        app, window = self.front(a.pop(0)) if what != "list" and what != "press" else (None, None)
        if what == "front":
            return [app.name, window.name] if window else ["", ""]
        if what == "list":
            return [[app.name, w.name] for app, w in self.windows() if "showing" in w.states or "visible" in w.states]
        if what == "press":
            node = self.found[a[0]]
            fresh = Real(node.a)
            if fresh.name != node.name or "showing" not in fresh.states and "menu item" not in fresh.role:
                raise LookupError("That has changed on the screen since I found it, so I left it alone.")
            return press(fresh)
        if what == "focus":
            node = focused(window) if window else None
            return [focus_kind(node), node.name if node else ""]
        if window is None:
            raise LookupError("The app in front doesn't share its controls.")
        if what in ("find", "menu"):
            hit = find(window, a[0], a[1]) if what == "find" else find_in_menu(window, a[0], a[1])
            if hit is None:
                return None
            self.found.append(hit)
            return [len(self.found) - 1, hit.name]
        if what == "point":
            part, name = Real._ask(window.a.get_component_iface), ""
            for _ in range(40):
                hit = part and Real._ask(part.get_accessible_at_point, a[0], a[1], self.lib.CoordType.SCREEN)
                if not hit:
                    break
                name = Real(hit).name or name
                deeper = Real._ask(hit.get_component_iface)
                if deeper == part:
                    break
                part = deeper
            return name
        if what == "selection":
            node = focused(window)
            return "" if node is None or node.role in SKIP else node.chosen()
        if what == "names":
            return names(window)
        return words(window, what == "page")


def main():
    """Reads one request a line, answers one line. Leaves when Larkhand does, or after two quiet minutes."""
    import select
    try:
        import gi
        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi, GLib
        Atspi.init()
        Atspi.set_timeout(800, 3000)
        server, problem = Server(Atspi, int(sys.argv[1])), None
    except (ImportError, ValueError):
        server, problem = None, "Reading and clicking by name needs the accessibility part of the desktop (AT-SPI), which is missing here."
    while select.select([sys.stdin], [], [], 120)[0]:
        line = sys.stdin.readline()
        if not line:
            break
        try:
            if problem:
                raise LookupError(problem)
            for _ in range(200):
                if not GLib.MainContext.default().iteration(False):
                    break
            what, *args = json.loads(line)
            out = {"ok": server.answer(what, args)}
        except LookupError as e:
            out = {"no": str(e)}
        except Exception as e:   # one odd app must not end the helper
            out = {"no": "That app didn't share its controls (%s)." % type(e).__name__}
        print(json.dumps(out), flush=True)


if __name__ == "__main__":
    main()
