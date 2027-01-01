"""Does things on this computer. Called from Larkhand's worker, never from the window's own thread."""
import json
import os
import re
import select
import shutil
import subprocess
import sys
import threading
import time

from . import helpers, safety
from .runner import Problem
from .wording import WORDS, best_name, simplify

NICKNAMES = WORDS["nicknames"]["linux"]
SETTINGS_APPS = ("org.gnome.Settings", "gnome-control-center", "systemsettings", "org.kde.systemsettings", "cinnamon-settings",
                 "xfce-settings-manager", "matecc", "lxqt-config", "io.elementary.settings", "com.system76.CosmicSettings", "budgie-control-center")
FOLDERS = {"desktop": "DESKTOP", "documents": "DOCUMENTS", "downloads": "DOWNLOAD", "pictures": "PICTURES", "music": "MUSIC", "videos": "VIDEOS"}
NO_WINDOWS = "This desktop (Wayland) doesn't let apps move other apps' windows. It works when you sign in with an X11 session."


def run(*command, **options):
    """A system command's words, or None when it isn't there or said no. Never goes through a shell."""
    try:
        r = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=options.get("wait", 10),
                           env=dict(os.environ, LC_ALL="C"))
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


# Parts that only read text, so they can be tested anywhere ------------------------------------------------------

def read_volume(said):
    """"Volume: 0.45 [MUTED]" from one tool, "... / 45% / ..." from the other."""
    m = re.search(r"Volume:\s*([0-9.]+)\s*(\[MUTED\])?\s*$", said or "")
    if m:
        return int(float(m.group(1)) * 100 + 0.5), bool(m.group(2))
    m = re.search(r"/\s*([0-9]+)%", said or "")
    return (int(m.group(1)), False) if m else None


def user_folders(text, home):
    """The person's own folder names, from the desktop's standard list."""
    out = {k: os.path.join(home, k.capitalize()) for k in FOLDERS}
    for key, value in re.findall(r'(?m)^\s*XDG_([A-Z]+)_DIR="((?:[^"\\]|\\.)*)"', text or ""):
        name = next((k for k, v in FOLDERS.items() if v == key), None)
        if name:
            out[name] = re.sub(r"\\(.)", r"\1", value).replace("$HOME", home)
    out["home"] = home
    return out


def battery(root="/sys/class/power_supply"):
    def read(folder, name):
        try:
            with open(os.path.join(root, folder, name), encoding="utf-8") as f:
                return f.read().strip()
        except OSError:
            return ""
    for b in sorted(os.listdir(root)) if os.path.isdir(root) else []:
        level = read(b, "capacity")
        if read(b, "type") != "Battery" or read(b, "scope") == "Device" or not level.isdigit():   # a mouse has a battery too
            continue
        status, now = read(b, "status"), "The battery is at %s percent" % level
        if status == "Charging":
            return now + " and charging."
        if status != "Discharging":
            return now + ", plugged in."
        for left, rate in (("energy_now", "power_now"), ("charge_now", "current_now")):
            a, r = read(b, left), read(b, rate).lstrip("-")
            if a.isdigit() and r.isdigit() and int(r) > 0:
                return now + ", with about %s left." % helpers.spoken_time(max(1, round(int(a) / int(r) * 60)) * 60)
        return now + "."
    return "This computer has no battery."


def copied_files(text):
    """Paths from what a file manager put on the clipboard. Only files on this computer."""
    from urllib.parse import unquote, urlsplit
    out = []
    for line in (text or "").replace("\0", "").splitlines():
        u = urlsplit(line.strip())
        if u.scheme == "file" and u.netloc in ("", "localhost") and u.path not in ("", "/"):
            out.append(unquote(u.path))
    return out


def search(spoken, roots, folders, wait=4.0, most=20000, deep=5):
    """Looks by name in your own folders, a few levels deep and for a few seconds at most. Newest wins a tie."""
    until, found = time.monotonic() + wait, {}
    for root in dict.fromkeys(r for r in roots if os.path.isdir(r)):
        start = root.rstrip(os.sep).count(os.sep)
        for here, inner, files in os.walk(root):
            inner[:] = [d for d in inner if not d.startswith(".")]
            for n in inner if folders else files:
                if n.startswith("."):
                    continue
                full = os.path.join(here, n)
                try:
                    when = os.path.getmtime(full)
                except OSError:
                    continue
                for name in {n} if folders else {n, os.path.splitext(n)[0]}:
                    if name not in found or found[name][0] < when:
                        found[name] = when, full
            if here.count(os.sep) - start >= deep:
                inner[:] = []
            if time.monotonic() > until or len(found) > most:
                break
    best = best_name(spoken, list(found))
    return found[best][1] if best else None


def newest(folder):
    try:
        files = [e for e in os.scandir(folder) if e.is_file() and not e.name.startswith(".") and not e.name.endswith((".crdownload", ".part", ".tmp"))]
        return max(files, key=lambda e: e.stat().st_mtime).path if files else ""
    except OSError:
        return ""


class Access:
    """Talks to the helper in access.py, starting it when needed."""

    def __init__(self):
        self.p, self.lock = None, threading.Lock()

    def ask(self, *request):
        with self.lock:
            if self.p is None or self.p.poll() is not None:
                if request[0] == "press":
                    raise Problem("That took too long, so I left it alone. Please say it again.")
                self.close()
                here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
                self.p = subprocess.Popen([sys.executable, "-m", "larkhand.access", str(os.getpid())], cwd=here,
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            try:
                self.p.stdin.write((json.dumps(request) + "\n").encode())
                self.p.stdin.flush()
                line = self.p.stdout.readline() if select.select([self.p.stdout], [], [], 15)[0] else b""
            except OSError:
                line = b""
            if not line:
                self.close()
                raise Problem("That app isn't answering.")
        answer = json.loads(line)
        if "no" in answer:
            raise Problem(answer["no"])
        return answer["ok"]

    def close(self):
        if self.p is not None:
            if self.p.poll() is None:
                self.p.kill()
            self.p.wait()
            self.p.stdin.close()
            self.p.stdout.close()
            self.p = None


class Computer:
    def __init__(self, screen, wayland, main, step_aside=lambda: None):
        """screen: X11 or Portal. main(f) runs f on the window's thread and returns its answer.
        step_aside() gets Larkhand's own window out of the way where it can't bring another one forward."""
        self.screen, self.wayland, self.main, self.step_aside = screen, wayland, main, step_aside
        self.access = Access()
        self.gate, self.installed, self.looked = threading.Lock(), None, 0
        self.minimised = 0
        threading.Thread(target=self.apps, daemon=True).start()

    def close(self):
        self.access.close()

    def do(self, verb, *a):
        from gi.repository import GLib
        try:
            f = getattr(self, "_" + verb.replace(".", "_"), None)
            if f is None:
                raise Problem("I can't do that here yet.")
            return f(*a) or ""
        except (OSError, GLib.Error) as e:
            raise Problem("The computer couldn't do that (%s)." % (getattr(e, "message", None) or getattr(e, "strerror", None) or e))

    # The window in use ------------------------------------------------------------------------------------------

    def _target(self, need=True):
        """The window you were using: the front one, or the one behind Larkhand's own."""
        w = self.screen.active()
        if self.screen.theirs(w) and w in self.screen.windows():
            return w
        w = next((x for x in self.screen.windows() if not self.screen.has(x, "HIDDEN")), 0)
        if not w and need:
            raise Problem("No other window is open.")
        return w

    def _bring(self):
        """Puts that window in front and says its title, so the accessibility side looks at the same one."""
        if self.wayland:
            self.step_aside()
            for _ in range(20):
                if self.access.ask("front", "")[0]:
                    break
                time.sleep(0.05)
            return ""
        return self.screen.title(self.screen.bring(self._target()))

    def _focus(self):
        title = self._bring()
        try:
            kind, label = self.access.ask("focus", title)
        except Problem:
            kind, label = "unknown", ""
        return "%s\t%s" % (kind, label)

    def _front(self):
        if self.wayland:
            return "\t".join(self.access.ask("front", ""))
        w = self._target(False)
        return "%s\t%s" % (self._name(w), self.screen.title(w)) if w else "\t"

    # Apps -------------------------------------------------------------------------------------------------------

    def apps(self):
        """Every app in the apps menu, by name. Looked up once, then refreshed in the background now and then."""
        with self.gate:
            if self.installed is None:
                self.installed, self.looked = self._look(), time.monotonic()
            elif time.monotonic() - self.looked > 600:
                self.looked = time.monotonic()

                def again():
                    self.installed = self._look() or self.installed
                threading.Thread(target=again, daemon=True).start()
            return self.installed

    @staticmethod
    def _look():
        from gi.repository import Gio
        out = {}
        for info in Gio.AppInfo.get_all():
            if info.should_show():
                out.setdefault(info.get_display_name(), info)
        return out

    def names(self):
        return list(self.apps()) + list(NICKNAMES)

    def knows(self, app):
        return bool(self._app_find(app))

    def _app_find(self, spoken):
        return spoken if simplify(spoken) in NICKNAMES else best_name(spoken, list(self.apps()))

    def _usual(self, how):
        """The app this desktop uses for a job."""
        from gi.repository import Gio
        kind = {"@files": "inode/directory", "@text": "text/plain", "@browser": "x-scheme-handler/https", "@mail": "x-scheme-handler/mailto"}.get(how)
        if kind:
            found = Gio.AppInfo.get_default_for_type(kind, False)
        elif how == "@settings":
            by_id = {(i.get_id() or "").replace(".desktop", ""): i for i in self.apps().values()}
            found = next((by_id[n] for n in SETTINGS_APPS if n in by_id), None)
        else:
            found = next((i for i in self.apps().values() if "TerminalEmulator" in (getattr(i, "get_categories", str)() or "")), None)
        if found is None:
            raise Problem("I can't tell which app this desktop uses for that.")
        return found

    def _app_open(self, name):
        nick = NICKNAMES.get(simplify(name))
        info = self._usual(nick) if nick else self.apps().get(name)
        if info is None:
            raise Problem("I couldn't find an app called \u201c%s\u201d." % name)
        info.launch([], None)

    @staticmethod
    def _keys_of(info):
        whole = (info.get_id() or "").replace(".desktop", "").lower()
        return {k.lower() for k in (whole, whole.split(".")[-1], getattr(info, "get_startup_wm_class", str)() or "",
                                    os.path.basename(info.get_executable() or "")) if k}

    def _name(self, w):
        """An app's name as the apps menu shows it. A messaging app stays recognisable even when that name hides it."""
        kind = self.screen.kind(w)
        name = next((n for n, i in self.apps().items() if kind.lower() in self._keys_of(i)), None) if kind else None
        return kind if not name or helpers.is_messaging(kind) and not helpers.is_messaging(name) else name

    def _running(self):
        """(name, window or None) for everything open, the front one first."""
        if self.wayland:
            return [(app, None) for app, _ in self.access.ask("list")]
        return [(self._name(w), w) for w in self.screen.windows()]

    def _which(self, spoken):
        """The name of an open app, or "" when it isn't open."""
        if not spoken:
            return self._front().split("\t")[0]
        names = list(dict.fromkeys(n for n, _ in self._running() if n))
        nick = NICKNAMES.get(simplify(spoken))
        if nick:
            try:
                usual = self._usual(nick)
                hit = next((n for n in names if n == usual.get_display_name() or n.lower() in self._keys_of(usual)), None)
                if hit:
                    return hit
            except Problem:
                pass
        return best_name(spoken, names) or ""

    def _of(self, name):
        if self.wayland:
            raise Problem(NO_WINDOWS)
        return [w for n, w in self._running() if n == name]

    def _app_list(self):
        return "\n".join(dict.fromkeys(n for n, _ in self._running() if n))

    def _app_switch(self, spoken):
        name = self._which(spoken)
        if name and self.wayland:
            return ""   # opening it again brings it forward there
        if name:
            self.screen.bring(self._of(name)[0])
        return name

    def _app_hide(self, spoken):
        name = self._which(spoken)
        for w in self._of(name) if name else ():
            self.screen.minimize(w)
        return name

    def _app_hideOthers(self):
        keep = self._which("")
        if self.wayland:
            raise Problem(NO_WINDOWS)
        for n, w in self._running():
            if n != keep:
                self.screen.minimize(w)

    def _app_running(self, spoken):
        return self._which(spoken)

    def _app_quit(self, name):
        for w in self._of(name):
            self.screen.close_window(w)

    def _app_force(self, name):
        for w in self._of(name):
            self.screen.force(w)

    # Windows ----------------------------------------------------------------------------------------------------

    def _win(self, what, kind=None):
        s = self.screen
        if self.wayland:
            raise Problem(NO_WINDOWS)
        if what == "restore":
            hidden = [x for x in s.windows() if s.has(x, "HIDDEN")]
            s.bring(self.minimised if self.minimised in hidden else hidden[0] if hidden else self._target())
            return
        w = self._target()
        if what == "minimize":
            self.minimised = w
            s.minimize(w)
        elif what == "maximize":
            s.state(w, True, "MAXIMIZED_VERT", "MAXIMIZED_HORZ")
        elif what == "close":
            s.close_window(w)
        elif what in ("fullscreenOn", "fullscreenOff"):
            s.state(w, what == "fullscreenOn", "FULLSCREEN")
        elif what == "place":
            self._place(w, kind)
        elif what == "sideBySide":
            other = next((x for x in s.windows() if x != w and not s.has(x, "HIDDEN")), None)
            if not other:
                raise Problem("Only one window is open.")
            area = self._area(w)
            self._place(w, "left", area)
            self._place(other, "right", area)
        elif what == "nextDisplay":
            areas, now = self.main(_work_areas), s.seen(w)
            if len(areas) < 2:
                raise Problem("There is only one screen.")
            x, y, width, height = areas[(areas.index(self._area(w)) + 1) % len(areas)]
            big = s.has(w, "MAXIMIZED_VERT", "MAXIMIZED_HORZ")
            s.move_window(w, (x + max(0, width - now[2]) // 2, y + max(0, height - now[3]) // 2, min(width, now[2]), min(height, now[3])))
            if big:
                s.state(w, True, "MAXIMIZED_VERT", "MAXIMIZED_HORZ")
        elif what in ("next", "previous"):
            same = sorted(self._of(self._name(w)))
            if len(same) < 2:
                raise Problem("This app has only one window.")
            s.bring(same[(same.index(w) + (1 if what == "next" else -1)) % len(same)])
        else:
            raise Problem("I can't do that here yet.")

    def _area(self, w):
        """The usable part of the screen this window is mostly on."""
        x, y, width, height = self.screen.seen(w)

        def shared(a):
            return max(0, min(x + width, a[0] + a[2]) - max(x, a[0])) * max(0, min(y + height, a[1] + a[3]) - max(y, a[1]))
        return max(self.main(_work_areas), key=shared)

    def _place(self, w, kind, area=None):
        if kind == "fill":
            self.screen.state(w, True, "MAXIMIZED_VERT", "MAXIMIZED_HORZ")
        else:
            self.screen.move_window(w, helpers.place(kind, area or self._area(w), self.screen.seen(w)))

    def _win_title(self, spoken):
        if self.wayland:
            raise Problem(NO_WINDOWS)
        every = self.screen.windows()
        at = helpers.pick(spoken, 1, [self.screen.title(w) for w in every])
        return "" if at is None else self.screen.title(self.screen.bring(every[at]))

    # Sound, screen, power ---------------------------------------------------------------------------------------

    def _vol_get(self):
        now = read_volume(run("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"))
        if now is None:
            now = read_volume(run("pactl", "get-sink-volume", "@DEFAULT_SINK@"))
            if now:
                now = now[0], "yes" in (run("pactl", "get-sink-mute", "@DEFAULT_SINK@") or "")
        if now is None:
            raise Problem("I can't reach this computer's sound.")
        return "muted" if now[1] else str(now[0])

    def _vol_set(self, n):
        self._sound("set-volume", "%s%%" % n, "set-sink-volume")
        if int(n) > 0:
            self._vol_unmute()

    def _sound(self, new, value, old):
        if run("wpctl", new, "@DEFAULT_AUDIO_SINK@", value) is None and run("pactl", old, "@DEFAULT_SINK@", value) is None:
            raise Problem("I can't reach this computer's sound.")

    def _vol_mute(self):
        self._sound("set-mute", "1", "set-sink-mute")

    def _vol_unmute(self):
        self._sound("set-mute", "0", "set-sink-mute")

    @staticmethod
    def _light():
        """(name, now, most) of the built-in screen's light."""
        root = "/sys/class/backlight"
        for name in sorted(os.listdir(root)) if os.path.isdir(root) else []:
            with open(os.path.join(root, name, "brightness"), encoding="utf-8") as a, open(os.path.join(root, name, "max_brightness"), encoding="utf-8") as b:
                return name, int(a.read()), max(1, int(b.read()))
        raise Problem("This screen doesn't let apps change its brightness.")

    def _bright_get(self):
        _, now, most = self._light()
        return str(int(now / most * 100 + 0.5))

    def _bright_set(self, n):
        name, _, most = self._light()
        level = max(1, int(int(n) / 100 * most + 0.5))   # never all the way to black
        _call("system", "org.freedesktop.login1", "/org/freedesktop/login1/session/auto", "org.freedesktop.login1.Session", "SetBrightness", "(ssu)", "backlight", name, level)

    def _media(self, what):
        start, path, player = "org.mpris.MediaPlayer2.", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player"
        names = [n for n in _call("session", "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames")[0] if n.startswith(start)]

        def playing(n):
            try:
                return _call("session", n, path, "org.freedesktop.DBus.Properties", "Get", "(ss)", player, "PlaybackStatus")[0] == "Playing"
            except Problem:
                return False
        if not names:
            raise Problem("No app that plays music or video is open.")
        _call("session", sorted(names, key=lambda n: not playing(n))[0], path, player, {"next": "Next", "previous": "Previous"}.get(what, "PlayPause"))

    def _battery(self):
        return battery()

    def _screenshot(self):
        from gi.repository import GLib
        folder = os.path.join(self._folders()["pictures"], "Screenshots")
        os.makedirs(folder, exist_ok=True)
        name = helpers.free_name(time.strftime("Screenshot %Y-%m-%d %H.%M.%S"), lambda n: os.path.exists(os.path.join(folder, n + ".png")))
        to = os.path.join(folder, name + ".png")
        if self.wayland:
            from .portal import request
            got = request("org.freedesktop.portal.Screenshot", "Screenshot", "(sa{sv})", ("",), {"interactive": GLib.Variant("b", False)})
            taken = copied_files((got or {}).get("uri"))
            if not taken:
                raise Problem("The desktop didn't give permission for a picture of the screen.")
            if os.path.realpath(taken[0]).startswith(os.path.realpath(self._folders()["pictures"]) + os.sep):
                return "Saved a picture of the screen in your Pictures folder."
            shutil.copyfile(taken[0], to)
        else:
            self.main(lambda: _picture(to))
        return "Saved a picture of the screen in Pictures, Screenshots."

    def _dark(self, way):
        place, key = "org.gnome.desktop.interface", "color-scheme"
        now = None if "KDE" in os.environ.get("XDG_CURRENT_DESKTOP", "").upper() else run("gsettings", "get", place, key)
        if now is None:
            raise Problem("This desktop has no dark mode switch that apps can use.")
        dark = way == "on" or way == "toggle" and "dark" not in now
        if run("gsettings", "set", place, key, "prefer-dark" if dark else "default") is None:
            raise Problem("This desktop didn't change its dark mode.")

    def _power(self, what):
        if what == "lock":
            if run("loginctl", "lock-session") is None:
                raise Problem("This desktop didn't lock.")
        elif what == "sleep":
            if run("systemctl", "suspend") is None:
                raise Problem("This computer didn't go to sleep.")
        else:
            # The desktop's own way first: it lets apps with unsaved work speak up.
            for name, path, face, calls in (
                    ("org.gnome.SessionManager", "/org/gnome/SessionManager", "org.gnome.SessionManager",
                     {"logout": ("Logout", "(u)", 0), "restart": ("Reboot",), "shutdown": ("Shutdown",)}),
                    ("org.xfce.SessionManager", "/org/xfce/SessionManager", "org.xfce.Session.Manager",
                     {"logout": ("Logout", "(bb)", False, True), "restart": ("Restart", "(b)", True), "shutdown": ("Shutdown", "(b)", True)}),
                    ("org.kde.LogoutPrompt", "/LogoutPrompt", "org.kde.LogoutPrompt",
                     {"logout": ("promptLogout",), "restart": ("promptReboot",), "shutdown": ("promptShutDown",)})):
                try:
                    _call("session", name, path, face, *calls[what])
                    return
                except Problem:
                    continue
            if what == "logout" or run("systemctl", "reboot" if what == "restart" else "poweroff") is None:
                raise Problem("This desktop didn't let me do that. Please use its own menu.")

    # Files ------------------------------------------------------------------------------------------------------

    @staticmethod
    def _folders():
        home = os.path.expanduser("~")
        try:
            with open(os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(home, ".config"), "user-dirs.dirs"), encoding="utf-8") as f:
                text = f.read()
        except OSError:
            text = ""
        return user_folders(text, home)

    def _own(self):
        return [p for k, p in self._folders().items() if k != "home" and p.rstrip("/") != os.path.expanduser("~")]

    def _known(self, name):
        path = self._folders().get(name)
        if not path or not os.path.isdir(path):
            raise Problem("I couldn't find that folder.")
        return path

    def _folder_find(self, known, spoken):
        return self._known(known) if known else search(spoken, self._own(), True)

    def _folder_open(self, name):
        self._path_open(self._known(name))

    def _folder_create(self, where, name):
        place = self._known(where)
        name = helpers.free_name(name, lambda n: os.path.lexists(os.path.join(place, n)))
        os.mkdir(os.path.join(place, name))
        return name

    def _files_selected(self):
        """Asks the file manager to copy, then reads which files it copied: there is no other standard way to know."""
        title = self._bring()
        front = self._front().split("\t")[0]
        usual = self._usual("@files")
        if front != usual.get_display_name() and front.lower() not in self._keys_of(usual):
            raise Problem("Select the files in your file manager first.")
        if self.access.ask("focus", title)[0] in ("password", "text"):
            raise Problem("Select the files first, not words.")
        before, mark = self.main(lambda: _clipboard().wait_for_text()), "larkhand %d" % time.monotonic_ns()
        self.main(lambda: _clipboard().set_text(mark, -1))
        self.screen.wait_for_hands()
        self.screen.press("ctrl+c")
        files = []
        for _ in range(10):
            time.sleep(0.1)
            files = copied_files(self.main(_copied))
            if files:
                break
        self.main(lambda: _clipboard().set_text(before or "", -1))
        return "\n".join(files)

    def _files_trash(self, *paths):
        from gi.repository import Gio
        for p in paths:
            Gio.File.new_for_path(p).trash(None)   # says no where there is no Trash; never deletes instead
        return "1 item" if len(paths) == 1 else "%d items" % len(paths)

    def _file_latest(self):
        return newest(self._known("downloads"))

    def _file_find(self, name):
        return search(name, self._own(), False)

    @staticmethod
    def _path_open(path):
        from gi.repository import Gio
        Gio.AppInfo.launch_default_for_uri(Gio.File.new_for_path(path).get_uri(), None)

    def _path_show(self, path):
        from gi.repository import Gio
        try:
            _call("session", "org.freedesktop.FileManager1", "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1", "ShowItems", "(ass)", [Gio.File.new_for_path(path).get_uri()], "")
        except Problem:
            self._path_open(os.path.dirname(path))

    # Typing, keys, clicking -------------------------------------------------------------------------------------

    def _here(self):
        return "" if self.wayland else self.screen.active()

    def _type(self, text):
        # Checked again here, right before typing: the box may have changed since the first look.
        title, window = self._bring(), self._here()
        self.screen.wait_for_hands()
        for i in range(0, len(text), 40):
            if self._here() != window:
                raise Problem("Another window came to the front, so I stopped typing.")
            if self._kind(title) == "password":
                raise Problem("I never type into password boxes.")
            self.screen.type(text[i:i + 40])
            time.sleep(0.015)

    def _kind(self, title):
        try:
            return self.access.ask("focus", title)[0]
        except Problem:
            return "unknown"

    def _keys(self, combo):
        title = self._bring()
        self.screen.wait_for_hands()
        *mods, key = combo.split("+")
        what, why = safety.key_rule(mods, key, "", self._kind(title), "")
        if what == "refuse":
            raise Problem(why)
        self.screen.press(combo)

    def _find(self, target, nth):
        title = self._bring()
        for i in range(4):
            hit = self.access.ask("find", title, target, int(nth))
            if hit:
                return "%d\t%s" % tuple(hit)
            if i < 3:
                time.sleep(0.5)   # a page that is still loading gets a moment

    def _menu_find(self, item, menu):
        hit = self.access.ask("menu", self._bring(), item, menu)
        return "%d\t%s" % tuple(hit) if hit else ""

    def _press(self, ref):
        spot = self.access.ask("press", int(ref))
        if spot:
            if self.wayland:
                raise Problem("That can't be pressed by name on this desktop.")   # screen positions aren't shared there
            self._bring()
            self.screen.wait_for_hands()
            self.screen.move(*spot)
            self.screen.click("left")

    def _pointer(self):
        if self.wayland:
            raise Problem("This desktop (Wayland) doesn't say what is under the pointer.")
        return self.access.ask("point", self._bring(), *self.screen.mouse())

    def _click(self, kind):
        self.screen.wait_for_hands()
        self.screen.click("right" if kind == "right" else "left", 2 if kind == "double" else 1)

    def _scroll(self, way, n):
        self.screen.wheel(int(n) if way == "up" else -int(n))

    def _url(self, url):
        from gi.repository import Gio
        if not re.match(r"https?://[^/\s]+", url):
            raise Problem("That isn't a web address.")
        Gio.AppInfo.launch_default_for_uri(url, None)

    def _selection(self):
        return self.access.ask("selection", self._bring())

    def _page(self):
        return self.access.ask("page", self._bring())

    def _window_text(self):
        return self.access.ask("words", self._bring())

    def _controls(self):
        return "\n".join(self.access.ask("names", self._bring()))

    def _clipboard(self):
        return self.main(lambda: _clipboard().wait_for_text())

    def _clipboard_clear(self):
        self.main(lambda: _clipboard().set_text("", -1))


def _call(which, name, path, face, method, kinds=None, *values):
    """One question to another part of the desktop over D-Bus."""
    from gi.repository import Gio, GLib
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM if which == "system" else Gio.BusType.SESSION, None)
    try:
        answer = bus.call_sync(name, path, face, method, GLib.Variant(kinds, values) if kinds else None, None, Gio.DBusCallFlags.NONE, 5000, None)
    except GLib.Error as e:
        raise Problem("The desktop couldn't do that (%s)." % e.message.split(": ")[-1].rstrip("."))
    return answer.unpack()


# These four run on the window's own thread.

def _clipboard():
    from gi.repository import Gdk, Gtk
    return Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)


def _copied():
    from gi.repository import Gdk
    for kind in ("x-special/gnome-copied-files", "text/uri-list"):
        got = _clipboard().wait_for_contents(Gdk.Atom.intern(kind, False))
        if got and got.get_data():
            return got.get_data().decode("utf-8", "replace")
    return ""


def _work_areas():
    from gi.repository import Gdk
    d, out = Gdk.Display.get_default(), []
    for i in range(d.get_n_monitors()):
        m = d.get_monitor(i)
        r, k = m.get_workarea(), m.get_scale_factor()
        out.append((r.x * k, r.y * k, r.width * k, r.height * k))
    return out


def _picture(to):
    from gi.repository import Gdk
    root = Gdk.get_default_root_window()
    shot = Gdk.pixbuf_get_from_window(root, 0, 0, root.get_width(), root.get_height())
    if shot is None:
        raise Problem("I couldn't take a picture of this screen.")
    shot.savev(to, "png", [], [])
