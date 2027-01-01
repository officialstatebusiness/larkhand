"""Turns a sentence into a plan of commands. Pure logic: reads shared/commands.json and touches nothing else."""
from . import helpers
from .wording import Utterance, closeness, load, number, simplify

KEEPS_AND = {"type.text", "web.search", "find.text", "folder.create", "win.switchTitle", "my.teach", "ai.ask", "say"}
DICTATING = {"type", "write", "dictate", "enter", "search", "google", "look"}
LEADING = [p.split() for p in (
    "hey", "ok", "okay", "um", "uh", "so", "please", "can you", "could you", "would you", "will you", "i want you to",
    "i'd like you to", "i need you to", "go ahead and", "just", "now", "kindly")]
TRAILING = [p.split() for p in ("please", "for me", "thanks", "thank you", "now", "right now", "okay", "ok")]
HELLOS = {"hey", "hi", "ok", "okay", "hello", "yo"}
_SAME = {"okay": ("ok",), "ok": ("okay",), "volume": ("volumes",), "window": ("windows",), "tab": ("tabs",),
         "folder": ("folders",), "turn": ("turned",), "web": ("website",), "site": ("sight", "cite"),
         "two": ("2", "to", "too")}


# Phrases ------------------------------------------------------------------------------------------------------
# An atom is a fixed word, or a tuple (slot name, is it a number).

def _tokens(text):
    out, word = [], ""
    for ch in text:
        if ch in "()[]|{} ":
            if word:
                out.append(word)
                word = ""
            if ch != " ":
                out.append(ch)
        else:
            word += ch
    return out + ([word] if word else [])


def unroll(pattern):
    """Every way of saying one phrase, as flat lists of atoms."""
    toks, pos = _tokens(pattern), 0

    def choice(end):
        nonlocal pos
        options = []
        while True:
            options += run()
            if pos < len(toks) and toks[pos] == "|":
                pos += 1
                continue
            break
        if end:
            if pos >= len(toks) or toks[pos] != end:
                raise ValueError("Unclosed bracket in phrase: " + pattern)
            pos += 1
        return options

    def run():
        nonlocal pos
        seqs = [[]]
        while pos < len(toks) and toks[pos] not in ")]|":
            t = toks[pos]
            pos += 1
            if t == "(":
                parts = choice(")")
            elif t == "[":
                parts = choice("]") + [[]]
            elif t == "{":
                name, _, kind = toks[pos].partition(":")
                pos += 2
                parts = [[(name, kind == "number")]]
            else:
                parts = [[t]]
            seqs = [a + b for a in seqs for b in parts]
        return seqs

    out = choice(None)
    if pos != len(toks):
        raise ValueError("Stray bracket in phrase: " + pattern)
    return [s for s in out if s]


class Phrase:
    def __init__(self, pattern):
        self.sequences = unroll(pattern)
        self.fixed = [sum(isinstance(a, str) for a in s) for s in self.sequences]

    def match(self, keys):
        """The reading with the most fixed words, as ({slot: (from, to)}, fixed words), or None."""
        best, top, have = None, -1, set(keys)
        for seq, fixed in zip(self.sequences, self.fixed):
            if fixed <= top or len(seq) > len(keys):
                continue
            if any(isinstance(a, str) and a not in have and a not in _SAME for a in seq):
                continue
            slots = {}
            if _walk(seq, 0, keys, 0, slots):
                best, top = slots, fixed
        return None if best is None else (best, top)


def _walk(atoms, a, keys, w, slots):
    if a == len(atoms):
        return w == len(keys)
    atom = atoms[a]
    if isinstance(atom, str):
        if w >= len(keys) or not (keys[w] == atom or keys[w] in _SAME.get(atom, ())):
            return False
        return _walk(atoms, a + 1, keys, w + 1, slots)
    name, is_number = atom
    for end in range(w + 1, len(keys) - (len(atoms) - a - 1) + 1):
        if is_number and number(keys[w:end]) is None:
            continue
        before = slots.get(name)
        slots[name] = (w, end)
        if _walk(atoms, a + 1, keys, end, slots):
            return True
        if before is None:
            del slots[name]
        else:
            slots[name] = before
    return False


# Commands -----------------------------------------------------------------------------------------------------

class Command:
    def __init__(self, d):
        self.id, self.group, self.summary = d["id"], d["group"], d["summary"]
        self.risk = {"harmless": 0, "changes": 1, "risky": 2}[d.get("risk", "harmless")]
        self.priority, self.say = d.get("priority", 0), d["say"]
        self.phrases = [Phrase(p) for p in self.say]
        self.keys, self._keys_on, self.accepts = d.get("keys"), d.get("keysOn", {}), d.get("accepts")
        self.unavailable = d.get("unavailable", {})
        self.examples = d.get("examples") or [
            " ".join(a if isinstance(a, str) else "\u2026" for a in self.phrases[0].sequences[-1])]

    def keys_on(self, system):
        """The shortcut this command presses, which differs a little between systems."""
        return self._keys_on.get(system, self.keys)


class Invocation:
    def __init__(self, command, utterance, slots, fixed):
        self.command, self.utterance, self.slots, self.fixed = command, utterance, slots, fixed

    def text(self, name):
        s = self.slots.get(name)
        return self.utterance.original(*s) if s else None

    def keys(self, name):
        s = self.slots.get(name)
        return self.utterance.keys[s[0]:s[1]] if s else []

    def number(self, name):
        return number(self.keys(name)) if name in self.slots else None

    def line(self):
        if not self.slots:
            return self.command.id
        return "%s(%s)" % (self.command.id, ", ".join("%s=%s" % (n, self.text(n)) for n in sorted(self.slots)))


class Plan:
    """steps to run, or what wasn't understood (with the nearest example), or nothing at all."""

    def __init__(self, steps=None, heard=None, suggestion=None):
        self.steps, self.heard, self.suggestion = steps or [], heard, suggestion

    @property
    def understood(self):
        return bool(self.steps)

    def line(self):
        if self.steps:
            return " \u2192 ".join(s.line() for s in self.steps)
        return "?" if self.heard is not None else "nothing"

    def describe(self, system):
        """What --plan prints: the plan in one line, then each step in words. Does nothing."""
        lines = [self.line()]
        if self.heard is not None:
            lines.append("I don't know how to \u201c%s\u201d yet.%s" % (
                self.heard, " Try \u201c%s\u201d." % self.suggestion if self.suggestion else ""))
        for i, s in enumerate(self.steps, 1):
            words = ", ".join("%s: %s" % (n, s.text(n)) for n in sorted(s.slots))
            no = s.command.unavailable.get(system)
            lines.append("%d. %s%s%s" % (i, s.command.summary, " (%s)" % words if words else "",
                                         " - not available: " + no if no else " - asks first" if s.command.risk >= 2 else ""))
        return "\n".join(lines)


class WakeWord:
    def __init__(self, name="larkhand", sensitivity=0.55, require_hey=False, threshold=None):
        self.name, self.require_hey = name, require_hey
        self.key = self._key(name)
        self.threshold = 0.95 - sensitivity * 0.25 if threshold is None else threshold

    @staticmethod
    def _key(s):
        t = s.lower()
        for a, b in (("ph", "f"), ("ch", "k"), ("ck", "k"), ("c", "k"), ("q", "k"), ("y", "i"), ("z", "s")):
            t = t.replace(a, b)
        out = ""
        for ch in t:
            if ch.isalpha() and out[-1:] != ch:
                out += ch
        return out[:-1] if len(out) > 3 and out.endswith("e") else out

    def is_name(self, word):
        return closeness(self._key(word), self.key) >= self.threshold

    def _length(self, keys, i):
        if i + 1 < len(keys) and len(keys[i]) >= 3 and len(keys[i + 1]) >= 3 and len(keys[i]) <= 6 \
                and self.is_name(keys[i] + keys[i + 1]):
            return 2
        return 1 if i < len(keys) and self.is_name(keys[i]) else 0

    def locate(self, keys):
        """Where the command starts after the name, or None when the name wasn't said."""
        for i in range(len(keys)):
            n = self._length(keys, i)
            if n and (not self.require_hey or (i and keys[i - 1] in HELLOS)):
                return i + n
        return None

    def strip(self, u):
        start = 1 if u.keys and u.keys[0] in HELLOS else 0
        n = self._length(u.keys, start)
        return u.slice(start + n if n else 0, len(u.keys))


def trim(u):
    lo, hi = 0, len(u.keys)
    again = True
    while again:
        again = False
        for f in LEADING:
            if u.keys[lo:lo + len(f)] == f and lo + len(f) <= hi:
                lo, again = lo + len(f), True
                break
    again = not (lo < hi and u.keys[lo] in ("type", "write", "dictate"))
    while again:
        again = False
        for f in TRAILING:
            if hi - len(f) >= lo and u.keys[hi - len(f):hi] == f:
                hi, again = hi - len(f), True
                break
    return u.slice(lo, hi)


class Interpreter:
    def __init__(self, wake=None, app_known=None, my_commands=None, system="linux"):
        self.commands = [Command(c) for c in load("commands.json")["commands"]]
        self.by_id = {c.id: c for c in self.commands}
        self.wake = wake or WakeWord()
        self.app_known = app_known or (lambda name: False)
        self.my_commands = my_commands if my_commands is not None else {}
        self.system = system

    def _accepted(self, c, u, slots):
        def keys(n):
            s = slots.get(n)
            return u.keys[s[0]:s[1]] if s else []
        if c.accepts == "installedApp":
            return bool(self.app_known(u.original(*slots["app"])))
        if c.accepts == "duration":
            return helpers.seconds(keys("d")) is not None
        if c.accepts == "calculation":
            k = helpers.calc_keys(keys("expr"), u.keys[0])
            return len(k) > 1 and helpers.calculate(k) is not None
        if c.accepts == "units":
            return helpers.conversion(keys("what"), keys("target")) is not None
        return True

    def best(self, u):
        if not u.keys:
            return None
        win = None
        for c in self.commands:
            for p in c.phrases:
                m = p.match(u.keys)
                if m is None or not self._accepted(c, u, m[0]):
                    continue
                if win is None or m[1] > win.fixed or (m[1] == win.fixed and c.priority > win.command.priority):
                    win = Invocation(c, u, m[0], m[1])
        return win

    def understand(self, text):
        u = trim(self.wake.strip(Utterance(text)))
        if not u.keys:
            return Plan()
        teach = u.keys[:2] == ["when", "i"] and len(u.keys) > 2
        if not teach:
            action = self.my_commands.get(" ".join(u.keys))
            if action:
                u = trim(Utterance(action))
        else:
            b = self.best(u)
            if b and b.command.id == "my.teach":
                return Plan([b])
        steps = []
        for part in self._split_then(u):
            part = trim(part)
            if not part.keys:
                continue
            found = self._with_and(part)
            if not found:
                return Plan(heard=part.original(0, len(part.keys)), suggestion=self.suggest(part.keys))
            steps += found
        return Plan(steps)

    def _dictation_end(self, u, start):
        for i in range(start + 1, len(u.keys)):
            skip = 1 if u.keys[i] == "then" else 2 if u.keys[i:i + 2] == ["and", "then"] else 0
            if skip and i + skip < len(u.keys) and self.best(Utterance(" ".join(u.keys[i + skip:]))):
                return i, i + skip
        return None

    def _split_then(self, u):
        parts, start, i, n = [], 0, 0, len(u.keys)
        while i < n:
            if i == start and u.keys[i] in DICTATING:
                end = self._dictation_end(u, i + 1)
                if not end:
                    break
                parts.append(u.slice(start, end[0]))
                start = i = end[1]
                continue
            skip = 1 if u.keys[i] == "then" else 2 if u.keys[i:i + 2] in (["and", "then"], ["after", "that"]) else 0
            if skip and i > start:
                parts.append(u.slice(start, i))
                start = i = i + skip
                continue
            i += 1
        if start < n:
            parts.append(u.slice(start, n))
        return parts

    def _with_and(self, u):
        whole = self.best(u)
        if whole and (whole.command.id in KEEPS_AND or not any("and" in whole.keys(s) for s in whole.slots)):
            return [whole]
        return self._split_and(u) or ([whole] if whole else None)

    def _split_and(self, u):
        for i in range(1, len(u.keys) - 1):
            if u.keys[i] != "and":
                continue
            left = self.best(trim(u.slice(0, i)))
            if left:
                right = self._with_and(trim(u.slice(i + 1, len(u.keys))))
                if right:
                    return [left] + right
        return None

    def suggest(self, keys):
        heard, best, top = " ".join(keys), None, 0.5
        for c in self.commands:
            if self.system in c.unavailable:
                continue
            for e in c.examples:
                score = closeness(heard, simplify(e))
                if score > top:
                    best, top = e, score
        return best

    def add_my_command(self, trigger, action):
        """Saves "when I say X, do Y". Returns a problem in plain words, or None when saved."""
        t = " ".join(trim(Utterance(trigger)).keys)
        a = action.strip()
        if not t or not a:
            return "Say what the command is called and what it should do."
        if t == " ".join(trim(Utterance(a)).keys):
            return "A command can't run itself."
        kept, self.my_commands = self.my_commands, {}
        try:
            known = self.understand(a).understood
        finally:
            self.my_commands = kept
        if not known:
            return "I don't understand \u201c%s\u201d, so I can't save it." % a
        self.my_commands[t] = a
        return None

    def remove_my_command(self, trigger):
        return self.my_commands.pop(" ".join(trim(Utterance(trigger)).keys), None) is not None
