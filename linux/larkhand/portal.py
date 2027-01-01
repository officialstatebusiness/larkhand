"""The pointer and keyboard on a Wayland desktop, through the desktop's own remote control permission (the official portal).
The desktop shows its own question first. Without a yes, nothing is moved or pressed."""
import itertools
import threading

from .keys import keysym
from .runner import Problem

NAME, PATH = "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop"
REMOTE = "org.freedesktop.portal.RemoteDesktop"
_count = itertools.count(1)


def request(interface, method, kinds, before, options, wait=120):
    """One portal call and its answer. Call from a worker: the answer arrives on the main loop. None when the person said no."""
    from gi.repository import Gio, GLib
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    token = "larkhand%d" % next(_count)
    path = "%s/request/%s/%s" % (PATH, bus.get_unique_name()[1:].replace(".", "_"), token)
    done, answer = threading.Event(), []

    def came(_bus, _sender, _path, _interface, _signal, values):
        answer[:] = values.unpack()
        done.set()
    watch = bus.signal_subscribe(NAME, "org.freedesktop.portal.Request", "Response", path, None, Gio.DBusSignalFlags.NONE, came)
    try:
        options = dict(options, handle_token=GLib.Variant("s", token))
        bus.call_sync(NAME, PATH, interface, method, GLib.Variant(kinds, tuple(before) + (options,)), None, Gio.DBusCallFlags.NONE, 10000, None)
        if not done.wait(wait) or answer[0] != 0:
            return None
        return answer[1]
    except GLib.Error:
        raise Problem("This desktop doesn't offer that to apps.")
    finally:
        bus.signal_unsubscribe(watch)


class Portal:
    moves_windows = False

    def __init__(self, screen):
        """screen: (x, y, width, height) of the whole desktop."""
        self.screen, self.session, self.at = screen, None, None
        self.asking, self.lock = False, threading.Lock()

    def close(self):
        session, self.session = self.session, None
        if session:
            self._bus().call(NAME, session, "org.freedesktop.portal.Session", "Close", None, None, 0, 1000, None, None)

    @staticmethod
    def _bus():
        from gi.repository import Gio
        return Gio.bus_get_sync(Gio.BusType.SESSION, None)

    def ready(self):
        """Asks the desktop for permission once. Only from a worker."""
        from gi.repository import Gio, GLib
        with self.lock:
            if self.session:
                return
            made = request(REMOTE, "CreateSession", "(a{sv})", (), {"session_handle_token": GLib.Variant("s", "larkhand%d" % next(_count))})
            handle = (made or {}).get("session_handle")
            if not handle:
                raise Problem("This desktop doesn't let apps move the pointer or press keys.")
            chosen = request(REMOTE, "SelectDevices", "(oa{sv})", (handle,), {"types": GLib.Variant("u", 3), "persist_mode": GLib.Variant("u", 1)})
            begun = chosen is not None and request(REMOTE, "Start", "(osa{sv})", (handle, ""), {})
            if not begun or begun.get("devices", 0) & 3 != 3:
                raise Problem("The desktop didn't give permission for the pointer and keyboard.")

            def ended(*_):
                self.session = None
            self._bus().signal_subscribe(NAME, "org.freedesktop.portal.Session", "Closed", handle, None, Gio.DBusSignalFlags.NONE, ended)
            self.session, self.at = handle, None

    def ask_soon(self, failed):
        """For the camera window, which must not wait: asks in the background and reports only a no."""
        if self.session or self.asking:
            return
        self.asking = True

        def work():
            try:
                self.ready()
            except Problem as p:
                failed(str(p))
            finally:
                self.asking = False
        threading.Thread(target=work, daemon=True).start()

    def _send(self, method, kinds, *values):
        from gi.repository import GLib
        if not self.session:
            if threading.current_thread() is threading.main_thread():
                return   # still asking
            self.ready()
        self._bus().call(NAME, PATH, REMOTE, method, GLib.Variant("(oa{sv}%s)" % kinds, (self.session, {}) + values), None, 0, 1000, None, None)

    def mouse(self):
        """Wayland doesn't say where the pointer is, so this is where Larkhand last put it."""
        return self.at or (self.screen[0] + self.screen[2] // 2, self.screen[1] + self.screen[3] // 2)

    def move(self, x, y):
        if self.session is None and threading.current_thread() is threading.main_thread():
            return
        if self.at is None:   # into the corner first, so the distance from there is known
            self._send("NotifyPointerMotion", "dd", -100000.0, -100000.0)
            self.at = self.screen[0], self.screen[1]
        self._send("NotifyPointerMotion", "dd", float(x - self.at[0]), float(y - self.at[1]))
        self.at = x, y

    def button(self, name, down):
        self._send("NotifyPointerButton", "iu", {"right": 0x111, "middle": 0x112}.get(name, 0x110), int(down))

    def click(self, name, times=1):
        for _ in range(times):
            self.button(name, True)
            self.button(name, False)

    def wheel(self, up, right=0):
        for axis, n in ((0, -up), (1, right)):
            if n:
                self._send("NotifyPointerAxisDiscrete", "ui", axis, max(-30, min(30, n)))

    def wait_for_hands(self):
        pass   # there is no talk shortcut to let go of here

    def press(self, combo):
        held = []
        try:
            for k in combo.split("+"):
                held.append(k)
                self._send("NotifyKeyboardKeysym", "iu", keysym(k), 1)
        finally:
            for k in reversed(held):
                self._send("NotifyKeyboardKeysym", "iu", keysym(k), 0)

    def type(self, text):
        for ch in text:
            for down in (1, 0):
                self._send("NotifyKeyboardKeysym", "iu", keysym(ch), down)
