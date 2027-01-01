"""The pointer, the keyboard and other apps' windows on an X11 desktop, through the public X libraries."""
import ctypes as c
import ctypes.util
import os
import threading
import time

from .keys import KEYSYMS, keysym
from .runner import Problem

Window = Atom = c.c_ulong
_lib = {}
_ours, _errors = set(), {}


class _Error(c.Structure):
    _fields_ = [("type", c.c_int), ("display", c.c_void_p), ("resource", c.c_ulong), ("serial", c.c_ulong), ("code", c.c_ubyte),
                ("request", c.c_ubyte), ("minor", c.c_ubyte)]


class _Keyboard(c.Structure):
    _fields_ = [("group", c.c_ubyte), ("locked_group", c.c_ubyte), ("base_group", c.c_ushort), ("latched_group", c.c_ushort)] + \
        [(n, c.c_ubyte) for n in ("mods", "base_mods", "latched_mods", "locked_mods", "compat_state", "grab_mods", "compat_grab_mods",
                                  "lookup_mods", "compat_lookup_mods")] + [("buttons", c.c_ushort)]


class _Message(c.Structure):
    _fields_ = [("type", c.c_int), ("serial", c.c_ulong), ("send_event", c.c_int), ("display", c.c_void_p), ("window", Window),
                ("message_type", Atom), ("format", c.c_int), ("data", c.c_long * 5)]


class _Key(c.Structure):
    _fields_ = [("type", c.c_int), ("serial", c.c_ulong), ("send_event", c.c_int), ("display", c.c_void_p), ("window", Window),
                ("root", Window), ("subwindow", Window), ("time", c.c_ulong), ("x", c.c_int), ("y", c.c_int), ("x_root", c.c_int),
                ("y_root", c.c_int), ("state", c.c_uint), ("keycode", c.c_uint), ("same_screen", c.c_int)]


class _Event(c.Union):
    _fields_ = [("type", c.c_int), ("message", _Message), ("key", _Key), ("pad", c.c_long * 24)]


_Handler = c.CFUNCTYPE(c.c_int, c.c_void_p, c.POINTER(_Error))


@_Handler
def _on_error(display, error):
    # A window can close while it is being looked at. That must not end the app, which is what X does unless told otherwise.
    if display in _ours:
        _errors[display] = error.contents.code
        return 0
    return _lib["before"](display, error) if _lib.get("before") else 0


def _libraries():
    if "x" not in _lib:
        names = [ctypes.util.find_library(n) for n in ("X11", "Xtst")]
        if not all(names):
            raise Problem("This needs the X11 and Xtst libraries, which are missing here.")
        x, t = (c.CDLL(n) for n in names)
        d, i, u, w, p = c.c_void_p, c.c_int, c.c_uint, c.c_ulong, c.POINTER
        for lib, name, result, args in (
                (x, "XInitThreads", i, []), (x, "XOpenDisplay", d, [c.c_char_p]), (x, "XCloseDisplay", i, [d]),
                (x, "XDefaultRootWindow", w, [d]), (x, "XInternAtom", w, [d, c.c_char_p, i]), (x, "XFree", i, [d]),
                (x, "XSync", i, [d, i]), (x, "XFlush", i, [d]), (x, "XPending", i, [d]), (x, "XNextEvent", i, [d, p(_Event)]),
                (x, "XConnectionNumber", i, [d]), (x, "XKillClient", i, [d, w]), (x, "XSetErrorHandler", d, [_Handler]),
                (x, "XGetWindowProperty", i, [d, w, w, c.c_long, c.c_long, i, w, p(w), p(i), p(w), p(w), p(d)]),
                (x, "XSendEvent", i, [d, w, i, c.c_long, p(_Event)]),
                (x, "XGetGeometry", i, [d, w, p(w), p(i), p(i), p(u), p(u), p(u), p(u)]),
                (x, "XTranslateCoordinates", i, [d, w, w, i, i, p(i), p(i), p(w)]),
                (x, "XQueryPointer", i, [d, w, p(w), p(w), p(i), p(i), p(i), p(i), p(u)]),
                (x, "XDisplayKeycodes", i, [d, p(i), p(i)]), (x, "XkbKeycodeToKeysym", w, [d, c.c_ubyte, i, i]),
                (x, "XChangeKeyboardMapping", i, [d, i, i, p(w), i]), (x, "XkbGetState", i, [d, u, p(_Keyboard)]),
                (x, "XkbSetDetectableAutoRepeat", i, [d, i, p(i)]), (x, "XIconifyWindow", i, [d, w, i]),
                (x, "XGrabKey", i, [d, i, u, w, i, i, i]), (x, "XUngrabKey", i, [d, i, u, w]),
                (t, "XTestFakeKeyEvent", i, [d, u, i, w]), (t, "XTestFakeButtonEvent", i, [d, u, i, w]),
                (t, "XTestFakeMotionEvent", i, [d, i, i, i, w])):
            f = getattr(lib, name)
            f.restype, f.argtypes = result, args
        x.XInitThreads()
        before = x.XSetErrorHandler(_on_error)
        _lib.update(x=x, t=t, before=_Handler(before) if before else None)
    return _lib["x"], _lib["t"]


BUTTONS = {"left": 1, "middle": 2, "right": 3}


class X11:
    """One connection to the screen. Make it after GTK has started, so its error handler can step behind this one."""
    moves_windows = True

    def __init__(self):
        self.x, self.t = _libraries()
        self.d = self.x.XOpenDisplay(None)
        if not self.d:
            raise Problem("I can't reach the screen.")
        _ours.add(self.d)
        self.root = self.x.XDefaultRootWindow(self.d)
        self.lock = threading.RLock()
        self.atoms = {}

    def close(self):
        if self.d:
            self.x.XCloseDisplay(self.d)
            _ours.discard(self.d)
            self.d = None

    def atom(self, name):
        if name not in self.atoms:
            self.atoms[name] = self.x.XInternAtom(self.d, name.encode(), 0)
        return self.atoms[name]

    def _sync(self):
        """True when the last requests went through."""
        self.x.XSync(self.d, 0)
        return _errors.pop(self.d, 0) == 0

    # Windows --------------------------------------------------------------------------------------------------

    def prop(self, w, name):
        """A property as a list of numbers, or bytes when it is text."""
        kind, size, count, left, data = c.c_ulong(), c.c_int(), c.c_ulong(), c.c_ulong(), c.c_void_p()
        with self.lock:
            bad = self.x.XGetWindowProperty(self.d, w, self.atom(name), 0, 65536, 0, 0, c.byref(kind), c.byref(size), c.byref(count),
                                            c.byref(left), c.byref(data))
            _errors.pop(self.d, 0)
            if bad or not data.value:
                return []
            try:
                if size.value == 32:
                    return list(c.cast(data, c.POINTER(c.c_ulong))[:count.value])
                return c.string_at(data, count.value) if size.value == 8 else []
            finally:
                self.x.XFree(data)

    def tell(self, w, name, *data):
        """Asks the window manager for something, the standard way."""
        e = _Event()
        e.message.type, e.message.send_event, e.message.window = 33, 1, w
        e.message.message_type, e.message.format = self.atom(name), 32
        for i, v in enumerate(data):
            e.message.data[i] = v
        with self.lock:
            self.x.XSendEvent(self.d, self.root, 0, 0x180000, c.byref(e))
            return self._sync()

    def title(self, w):
        raw = self.prop(w, "_NET_WM_NAME") or self.prop(w, "WM_NAME") or b""
        return raw.decode("utf-8", "replace") if isinstance(raw, bytes) else ""

    def kind(self, w):
        raw = self.prop(w, "WM_CLASS") or b""
        parts = raw.decode("utf-8", "replace").split("\0") if isinstance(raw, bytes) else []
        return parts[1] if len(parts) > 1 and parts[1] else parts[0] if parts else ""

    def theirs(self, w):
        return bool(w) and self.prop(w, "_NET_WM_PID")[:1] != [os.getpid()]

    def has(self, w, *states):
        now = self.prop(w, "_NET_WM_STATE")
        return all(self.atom("_NET_WM_STATE_" + s) in now for s in states)

    def windows(self):
        """Ordinary windows of other apps, the front one first."""
        skip = {self.atom("_NET_WM_WINDOW_TYPE_" + n) for n in ("DESKTOP", "DOCK", "SPLASH", "MENU", "NOTIFICATION", "TOOLBAR")}
        every = self.prop(self.root, "_NET_CLIENT_LIST_STACKING") or self.prop(self.root, "_NET_CLIENT_LIST")
        return [w for w in reversed(every) if self.theirs(w) and not skip & set(self.prop(w, "_NET_WM_WINDOW_TYPE"))]

    def active(self):
        return (self.prop(self.root, "_NET_ACTIVE_WINDOW") or [0])[0]

    def bring(self, w):
        for i in range(20):
            if self.active() == w:
                return w
            if i % 5 == 0:
                self.tell(w, "_NET_ACTIVE_WINDOW", 2, 0, 0)
            time.sleep(0.05)
        raise Problem("That window couldn't be brought to the front. Click it once, then try again.")

    def minimize(self, w):
        with self.lock:
            self.x.XIconifyWindow(self.d, w, 0)
            self._sync()

    def state(self, w, on, *names):
        atoms = [self.atom("_NET_WM_STATE_" + n) for n in names] + [0]
        self.tell(w, "_NET_WM_STATE", 1 if on else 0, atoms[0], atoms[1], 2)

    def close_window(self, w):
        self.tell(w, "_NET_CLOSE_WINDOW", 0, 2)

    def force(self, w):
        with self.lock:
            self.x.XKillClient(self.d, w)   # acts on the app that owns this very window, never on a guessed process
            self._sync()

    def _extents(self, w):
        frame = [int(v) for v in self.prop(w, "_NET_FRAME_EXTENTS")[:4]] or [0] * 4
        shadow = [int(v) for v in self.prop(w, "_GTK_FRAME_EXTENTS")[:4]] or [0] * 4
        return [f - s for f, s in zip(frame, shadow)]   # left, right, top, bottom added around the app's own area

    def seen(self, w):
        """Where the window looks to be: with its title bar, without its shadow."""
        root, child = Window(), Window()
        x, y = c.c_int(), c.c_int()
        width, height, a, b = (c.c_uint() for _ in range(4))
        with self.lock:
            ok = self.x.XGetGeometry(self.d, w, c.byref(root), c.byref(x), c.byref(y), c.byref(width), c.byref(height), c.byref(a), c.byref(b)) and \
                self.x.XTranslateCoordinates(self.d, w, self.root, 0, 0, c.byref(x), c.byref(y), c.byref(child))
            _errors.pop(self.d, 0)
        if not ok:
            raise Problem("That window has closed.")
        left, right, top, bottom = self._extents(w)
        return x.value - left, y.value - top, width.value + left + right, height.value + top + bottom

    def move_window(self, w, box):
        if self.has(w, "FULLSCREEN"):
            self.state(w, False, "FULLSCREEN")
        self.state(w, False, "MAXIMIZED_VERT", "MAXIMIZED_HORZ")
        time.sleep(0.15)
        left, right, top, bottom = self._extents(w)
        # static gravity: the numbers are for the app's own area, so the title bar and shadow are allowed for here
        self.tell(w, "_NET_MOVERESIZE_WINDOW", 10 | 0xF << 8 | 2 << 12, box[0] + left, box[1] + top,
                  max(1, box[2] - left - right), max(1, box[3] - top - bottom))

    # Pointer --------------------------------------------------------------------------------------------------

    def mouse(self):
        a, b, m = Window(), Window(), c.c_uint()
        x, y, p, q = (c.c_int() for _ in range(4))
        with self.lock:
            self.x.XQueryPointer(self.d, self.root, *(c.byref(v) for v in (a, b, x, y, p, q, m)))
        return x.value, y.value

    def move(self, x, y):
        with self.lock:
            self.t.XTestFakeMotionEvent(self.d, -1, int(x), int(y), 0)
            self.x.XFlush(self.d)

    def button(self, name, down):
        with self.lock:
            self.t.XTestFakeButtonEvent(self.d, BUTTONS.get(name, 1) if isinstance(name, str) else name, int(down), 0)
            self.x.XFlush(self.d)

    def click(self, name, times=1):
        for _ in range(times):
            self.button(name, True)
            self.button(name, False)

    def wheel(self, up, right=0):
        for n, plus, minus in ((up, 4, 5), (right, 7, 6)):
            for _ in range(min(abs(n), 30)):
                self.click(plus if n > 0 else minus)

    # Keyboard -------------------------------------------------------------------------------------------------

    def _keyboard(self):
        s = _Keyboard()
        with self.lock:
            self.x.XkbGetState(self.d, 0x100, c.byref(s))
        return s

    def wait_for_hands(self):
        """Keys still held from the talk shortcut would change what is pressed next."""
        until = time.time() + 2
        while self._keyboard().base_mods & 0x4D and time.time() < until:   # shift, ctrl, alt, super
            time.sleep(0.02)
        if self._keyboard().base_mods & 0x4D:
            raise Problem("Let go of the keyboard first, then try again.")

    def _codes(self):
        lo, hi = c.c_int(), c.c_int()
        self.x.XDisplayKeycodes(self.d, c.byref(lo), c.byref(hi))
        return range(lo.value, hi.value + 1)

    def _find(self, sym, anywhere=False):
        """(keycode, needs shift) for a symbol on the layout in use, or on any layout when allowed."""
        group = self._keyboard().group
        for g in (group,) + (tuple(x for x in range(4) if x != group) if anywhere else ()):
            for level in (0, 1):
                for code in self._codes():
                    if self.x.XkbKeycodeToKeysym(self.d, code, g, level) == sym:
                        return code, bool(level)
        return None

    def _key(self, code, down):
        self.t.XTestFakeKeyEvent(self.d, code, int(down), 0)
        self.x.XSync(self.d, 0)

    def _tap(self, code, mods=()):
        held = []
        try:
            for m in list(mods) + [code]:
                held.append(m)
                self._key(m, True)
        finally:
            for m in reversed(held):
                self._key(m, False)   # never leaves a key held down

    def _modifier(self, name):
        found = self._find(KEYSYMS[name], True)
        if not found:
            raise Problem("This keyboard has no %s key." % name)
        return found[0]

    def press(self, combo):
        *mods, key = combo.split("+")
        with self.lock:
            found = self._find(keysym(key), True)
            if not found:
                raise Problem("This keyboard has no %s key." % key)
            if found[1] and "shift" not in mods:
                mods.append("shift")
            self._tap(found[0], [self._modifier(m) for m in mods])

    def type(self, text):
        with self.lock:
            caps = self._find(0xFFE5, True) if self._keyboard().locked_mods & 2 else None
            shift, spare = self._modifier("shift"), None
            if caps:
                self._tap(caps[0])
            try:
                for ch in text:
                    found = self._find(keysym(ch))
                    if not found:
                        # A letter this layout doesn't have borrows one unused key for a moment.
                        if spare is None:
                            spare = next((k for k in reversed(self._codes()) if not any(self.x.XkbKeycodeToKeysym(self.d, k, 0, n) for n in (0, 1))), None)
                            if spare is None:
                                raise Problem("This keyboard layout can't type \u201c%s\u201d." % ch)
                        self._lend(spare, keysym(ch))
                        found = spare, False
                    self._tap(found[0], [shift] if found[1] else ())
                    if found[0] == spare:
                        time.sleep(0.05)
            finally:
                if spare is not None:
                    self._lend(spare, 0)
                if caps:
                    self._tap(caps[0])

    def _lend(self, code, sym):
        self.x.XChangeKeyboardMapping(self.d, code, 2, (c.c_ulong * 2)(sym, sym), 1)
        self.x.XSync(self.d, 0)
        time.sleep(0.05)

    # Shortcuts that work in every app ---------------------------------------------------------------------------

    def grab(self, sym):
        """Listens for ctrl+alt+this key, without repeats. Returns its code, or None when another app has it."""
        found = self._find(sym, True)
        if not found:
            return None
        with self.lock:
            self.x.XkbSetDetectableAutoRepeat(self.d, 1, None)
            _errors.pop(self.d, 0)
            for locks in (0, 2, 16, 18):   # with caps lock and num lock in any state
                self.x.XGrabKey(self.d, found[0], 4 | 8 | locks, self.root, 0, 1, 1)
            if self._sync():
                return found[0]
            self.x.XUngrabKey(self.d, found[0], 1 << 15, self.root)
            self._sync()
            return None

    def ungrab(self):
        with self.lock:
            self.x.XUngrabKey(self.d, 0, 1 << 15, self.root)
            self._sync()

    def fileno(self):
        return self.x.XConnectionNumber(self.d)

    def events(self):
        """(key code, pressed) for what came in."""
        out, e = [], _Event()
        with self.lock:
            while self.x.XPending(self.d):
                self.x.XNextEvent(self.d, c.byref(e))
                if e.type in (2, 3):
                    out.append((e.key.keycode, e.type == 2))
        return out
