"""The window's side of listening: starts and stops the listening program, and passes on what it heard."""
import json
import os
import subprocess
import sys

from . import listen
from .runner import Problem


class Ear:
    """modes: "off", "open", "named" (only after the name), "answer" (only yes or no)."""

    def __init__(self, heard, partial, trouble):
        self.heard, self.partial, self.trouble = heard, partial, trouble
        self.now, self.p, self.watch = "off", None, None

    def want(self, mode):
        if mode == self.now:
            return
        if mode != "off" and self.p is None:
            problem = listen.missing()
            if problem:
                self.now = "off"
                raise Problem(problem)
            self._start()
        was, self.now = self.now, mode
        if (mode == "off") != (was == "off"):
            self._tell("off" if mode == "off" else "on")

    def end(self):
        if self.now != "off":
            self._tell("end")

    def _start(self):
        from gi.repository import GLib
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.p = subprocess.Popen([sys.executable, "-m", "larkhand.listen"], cwd=here, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        os.set_blocking(self.p.stdout.fileno(), False)
        self.rest = b""
        self.watch = GLib.io_add_watch(self.p.stdout.fileno(), GLib.PRIORITY_DEFAULT, GLib.IOCondition.IN | GLib.IOCondition.HUP, self._read, self.p)

    def _tell(self, order):
        try:
            if self.p is not None:
                self.p.stdin.write((order + "\n").encode())
                self.p.stdin.flush()
        except OSError:
            pass   # it has just left; _read notices

    def _read(self, _fd, _why, p):
        if p is not self.p:
            return False
        data = p.stdout.read()
        if data is None:
            return True
        if not data:   # it left: after a quiet while, or because something is wrong
            was, self.watch = self.now, None
            self.close()
            if was != "off":
                self.trouble("Listening stopped.")
            return False
        *lines, self.rest = (self.rest + data).split(b"\n")
        for line in lines:
            said = json.loads(line)
            if self.now == "off" and "problem" not in said:
                continue
            if "heard" in said:
                self.heard(said["heard"])
            elif "partial" in said:
                self.partial(said["partial"])
            else:
                self.now = "off"
                self.trouble(said["problem"])
        return True

    def close(self):
        from gi.repository import GLib
        p, self.p, self.now = self.p, None, "off"
        if self.watch:
            GLib.source_remove(self.watch)
            self.watch = None
        if p is not None:
            try:
                p.stdin.close()   # its cue to stop recording and leave
            except OSError:
                pass
            try:
                p.wait(2)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
            p.stdout.close()


class Voice:
    """Speaks through the desktop's speech service, when there is one."""

    def __init__(self):
        self.p = None

    def say(self, words):
        self.hush()
        try:
            self.p = subprocess.Popen(["spd-say", "--wait", "--", words], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError:
            self.p = None   # the words are in the window anyway

    @property
    def speaking(self):
        return self.p is not None and self.p.poll() is None

    def hush(self):
        if self.speaking:
            self.p.terminate()
            self.p.wait()
            try:
                subprocess.Popen(["spd-say", "--cancel"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).wait(2)
            except (OSError, subprocess.TimeoutExpired):
                pass
        self.p = None
