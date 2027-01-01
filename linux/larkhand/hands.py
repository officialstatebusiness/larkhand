"""Hand and head control without a camera or a screen: tracker messages in, pointer actions out. Pure logic.

Actions are short lines: "move X Y", "down", "up", "click left N", "click right 1", "scroll DX DY" (above zero means up or
left), "run WORDS", "listen", "stop WORDS". The app carries them out in order."""
import math

POSES = {"Open_Palm": "Open hand", "Closed_Fist": "Fist", "Victory": "Two fingers", "Thumb_Up": "Thumbs up",
         "Thumb_Down": "Thumbs down", "Pointing_Up": "Pointing"}
_EDGE = {"edgeup": (0, 80), "edgedown": (0, -80), "edgeleft": (80, 0), "edgeright": (-80, 0)}
_PINCHED = {"down": (0, 120), "up": (0, -120), "right": (120, 0), "left": (-120, 0)}


def start_script(s, check=False):
    """What the tracker page is told once it has loaded."""
    def flag(v):
        return "true" if v else "false"
    return "start({reach: %g, face: %s, extras: {clutch: %s, drag: %s, edges: %s, mouth: %s}, eyes: null, check: %s})" % (
        s.get("reach", 0.6), flag(check or s.get("headPointer") or s.get("tiltScroll") or s.get("mouthClick")), flag(s.get("raiseToStart")),
        flag(s.get("drag")), flag(s.get("edgeScroll")), flag(s.get("mouthClick")), flag(check))


class Smoothed:
    """Steady when still, quick when moving."""

    def __init__(self):
        self.last, self.speed, self.at = None, 0.0, 0.0

    def read(self, x, now):
        if self.last is None:
            self.last, self.at = x, now
            return x
        dt = max(now - self.at, 0.001)
        self.at = now

        def share(cutoff):
            r = 2 * math.pi * cutoff * dt
            return r / (r + 1)
        self.speed += share(1.0) * ((x - self.last) / dt - self.speed)
        self.last += share(1.2 + 6 * abs(self.speed)) * (x - self.last)
        return self.last


class HeadPointer:
    def __init__(self):
        self.recentre()

    def recentre(self):
        self.neutral, self.x, self.y = None, Smoothed(), Smoothed()

    def read(self, yaw, pitch, now):
        if self.neutral is None:
            self.neutral = (yaw, pitch)
        x = 0.5 - (yaw - self.neutral[0]) / 0.60
        y = 0.5 + (pitch - self.neutral[1]) / 0.40
        return self.x.read(min(max(x, 0.0), 1.0), now), self.y.read(min(max(y, 0.0), 1.0), now)


class TiltScroll:
    def __init__(self):
        self.neutral = self.since = None

    def read(self, roll, now):
        if self.neutral is None:
            self.neutral = roll
        tilt = roll - self.neutral
        if abs(tilt) <= 0.21:
            self.since = None
            return 0
        if self.since is None:
            self.since = now
        if now - self.since < 0.35:
            return 0
        pixels = int(8 + min((abs(tilt) - 0.21) / 0.25, 1) * 32)
        return -pixels if tilt < 0 else pixels


class HandCore:
    def __init__(self, settings, words, screen=(0, 0, 1920, 1080), double_click=0.5):
        """settings: practice, headPointer, dwellClick, holdClick, tiltScroll. words: what each gesture says."""
        self.settings, self.words, self.screen, self.double_click = settings, words, screen, double_click
        self.head, self.tilt = HeadPointer(), TiltScroll()
        self.paused = self.dragging = self.aiming = self.question = self.talking = False
        self.target, self.pointer, self.posted = None, (0.0, 0.0), []
        self.yield_until = self.heard_at = -1e9
        self.dwell = [(0.0, 0.0), -1e9, True]
        self.last_click = (-1e9, (0.0, 0.0), 0)
        self.seen, self.last = "", ""
        self.out = []

    def _on(self, name):
        return bool(self.settings.get(name))

    def status(self):
        return ("Practice \u00b7 " if self._on("practice") else "") + ("Paused \u00b7 " if self.paused else "") + self.seen + \
            (" \u00b7 last: " + self.last if self.last else "")

    def moving(self):
        """True while the 60-a-second pointer clock is needed. Otherwise it should be off."""
        return self.target is not None or self.dragging

    def let_go(self):
        """Call when stopping for any reason, so a button is never left held."""
        self.out = []
        self._release()
        self.target, self.posted = None, []
        return self.out

    def take(self, m, now, mouse):
        """One message from the tracker page. mouse is where the real pointer is."""
        self.out = out = []
        if m.get("error") is not None:
            self._release()
            self.target = None
            out.append("stop Hand tracking stopped (%s)." % str(m["error"])[:200])
            return out
        if m.get("t") is None:
            return out
        self.heard_at = now
        pose, pinched, aim = m.get("pose") or "", bool(m.get("pinched")), m.get("aim")
        self.aiming = aim is not None
        hand = bool(m.get("hand"))
        self.seen = "No hand" if not hand else "Pinch" if pinched else "Pointing" if self.aiming else POSES.get(pose, "Hand")
        if hand and m.get("armed") is False:
            self.seen = "Hold an open hand still to start"
        acts = m.get("acts") or []
        if "back" in acts:
            self.paused = not self.paused
            if self.paused:
                self._release()
                self.target = None
            self.last = "Fist: paused" if self.paused else "Fist: working again"
            return out
        if self.paused:
            return out
        head, pointing = m.get("head"), self._on("headPointer")
        if aim is not None:
            self._move((aim["x"], aim["y"]), now, mouse)
        elif not pointing:
            if not self.dragging:
                self.target = None
        if self.aiming and not pinched and self._on("holdClick"):
            self._check_dwell(now, 0.9)
        elif not pointing or self.aiming or pinched:
            self.dwell = [(0.0, 0.0), now, True]
        for act in acts:
            self._act(act, pose, pinched, now, mouse)
        if pointing and not self.aiming and not pinched and head:
            self._move(self.head.read(head["yaw"], head["pitch"], now), now, mouse)
            if self._on("dwellClick"):
                self._check_dwell(now, 1.2)
        if self._on("tiltScroll") and not self.aiming and not pinched and head and head.get("roll") is not None:
            dy = self.tilt.read(head["roll"], now)
            if dy:
                self.last = "Head tilt: scroll down" if dy < 0 else "Head tilt: scroll up"
                self._scroll(0, dy, now)
        return out

    def step(self, now, mouse):
        """Called 60 times a second while `moving()`: glides towards the newest place."""
        self.out = out = []
        if self.dragging and now - self.heard_at > 1.5:
            self._release()
        if self.target is None or self.paused:
            return out
        if self.posted and all(math.hypot(mouse[0] - x, mouse[1] - y) > 40 for x, y in self.posted):
            self.yield_until = now + 1.5
            self._release()
            self.target, self.posted = None, []
            return out
        dx, dy = self.target[0] - self.pointer[0], self.target[1] - self.pointer[1]
        gap = math.hypot(dx, dy)
        if gap > 0.7:
            share = 0.45 if gap > 120 else 0.28
            self.pointer = (self.pointer[0] + dx * share, self.pointer[1] + dy * share)
            self._post_move()
        return out

    def _post_move(self):
        self.out.append("move %d %d" % (_round(self.pointer[0]), _round(self.pointer[1])))
        self.posted = (self.posted + [self.pointer])[-8:]

    def _can_act(self, now):
        return not self._on("practice") and now >= self.yield_until

    def _move(self, p, now, mouse):
        if not self._can_act(now):
            self.target = None
            return
        x, y, w, h = self.screen
        fresh = self.target is None
        self.target = (x + min(max(p[0], 0.0), 1.0) * (w - 1), y + min(max(p[1], 0.0), 1.0) * (h - 1))
        if fresh:
            self.pointer = (float(mouse[0]), float(mouse[1]))
            self.posted = [self.pointer]

    def _release(self):
        if self.dragging:
            self.dragging = False
            self.out.append("up")

    def _scroll(self, dx, dy, now):
        if self._can_act(now):
            self.out.append("scroll %d %d" % (dx, dy))

    def _click(self, button, now, mouse):
        if not self._can_act(now):
            return
        self._release()
        self.pointer = (float(mouse[0]), float(mouse[1]))
        self.dwell = [self.pointer, now, True]
        count = 1
        if button == "left":
            at, place, n = self.last_click
            if math.hypot(place[0] - mouse[0], place[1] - mouse[1]) < 30 and now - at < self.double_click:
                count = min(n + 1, 3)
            self.last_click = (now, self.pointer, count)
        self.out.append("click %s %d" % (button, count))

    def _say(self, key, label):
        words = self.words.get(key) or ""
        self.last = label + (": " + words if words else "")
        if words and not self._on("practice"):
            self.out.append("run " + words)

    def _check_dwell(self, now, hold):
        if not self._can_act(now):
            return
        spot = self.target or self.pointer
        place, since, done = self.dwell
        if math.hypot(spot[0] - place[0], spot[1] - place[1]) > (60 if done else 35):
            self.dwell = [spot, now, False]
        elif not done and now - since >= hold:
            self.dwell[2] = True
            self.out.append("click left 1")
            self.last = "Held still: click"

    def _act(self, act, pose, pinched, now, mouse):
        if act == "click" or (act == "mouth" and not self.talking) or (act == "ok" and pose != "Thumb_Up"):
            self.last = "Mouth open: click" if act == "mouth" else "Pinch: click"
            self._click("left", now, mouse)
        elif act == "long":
            self.last = "Long pinch: right click"
            self._click("right", now, mouse)
        elif act in ("swipeleft", "swiperight"):
            if not pinched:
                self._say("swipe." + act[5:], "Swipe " + act[5:])
        elif act in _PINCHED:
            if not pinched:
                self._say("swipe." + act, "Flick " + act)
            else:
                self.last = "Pinch and drag: scrolling"
                self._scroll(*_PINCHED[act], now=now)
        elif act == "pick":
            self.last = "Pinch and move: dragging"
            if self._can_act(now) and not self.dragging:
                self.pointer = (float(mouse[0]), float(mouse[1]))
                self.dragging = True
                self.out.append("down")
        elif act == "drop":
            if self.dragging:
                self.last = "Let go: dropped"
                if self.target:
                    self.pointer = self.target
                    self._post_move()
                self._release()
                self.dwell = [self.pointer, now, True]
        elif act in _EDGE:
            self.last = "Edge: scrolling"
            self._scroll(*_EDGE[act], now=now)
        elif act == "menu":
            self.last = "Two fingers: listening"
            if not self._on("practice"):
                self.out.append("listen")
        elif act in ("ok", "no"):
            yes = act == "ok"
            if self.question and not self._on("practice"):
                self.last = "Thumbs up: yes" if yes else "Thumbs down: no"
                self.out.append("yes" if yes else "no")
            else:
                self._say("thumbUp" if yes else "thumbDown", "Thumbs up" if yes else "Thumbs down")


def _round(v):
    return int(math.floor(v + 0.5))


class Notches:
    """Turns pixels of scrolling into whole wheel clicks, keeping the remainder."""

    def __init__(self, pixels=40):
        self.pixels, self.left = pixels, [0, 0]

    def read(self, dx, dy):
        out = []
        for i, d in enumerate((dx, dy)):
            if d * self.left[i] < 0:
                self.left[i] = 0
            self.left[i] += d
            n = int(self.left[i] / self.pixels)
            self.left[i] -= n * self.pixels
            out.append(n)
        return tuple(out)
