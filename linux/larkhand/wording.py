"""Small text helpers: tidying words, spoken numbers, and how alike two names look or sound. No screen access."""
import json
import os
import re


def shared_folder():
    here = os.path.dirname(os.path.abspath(__file__))
    for p in (os.path.join(here, "..", "shared"), os.path.join(here, "..", "..", "shared")):
        if os.path.isfile(os.path.join(p, "commands.json")):
            return os.path.normpath(p)
    raise RuntimeError("Larkhand's shared folder is missing. Please install it again.")


def load(name):
    with open(os.path.join(shared_folder(), name), encoding="utf-8") as f:
        return json.load(f)


WORDS = load("words.json")


def simplify(s):
    out = []
    for ch in s.lower().replace("\u2019", "'").replace("\u2026", " "):
        out.append(ch if ch.isalnum() or ch in "'.%&+" else " ")
    return " ".join(w for w in (t.strip(".'") for t in "".join(out).split(" ")) if w)


def edit_distance(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        diagonal, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            above = row[j]
            row[j] = min(above + 1, row[j - 1] + 1, diagonal + (x != y))
            diagonal = above
    return row[len(b)]


def closeness(a, b):
    longest = max(len(a), len(b))
    return 1.0 if longest == 0 else 1 - edit_distance(a, b) / longest


_SOUNDS = [("ph", "f"), ("gh", ""), ("ck", "k"), ("ch", "k"), ("th", "t"), ("dg", "j"), ("x", "ks"),
           ("c", "k"), ("q", "k"), ("z", "s"), ("y", "i")]


def sound_key(s):
    t = "".join(c for c in s.lower() if c.isalnum())
    for a, b in _SOUNDS:
        t = t.replace(a, b)
    if len(t) > 3 and t.endswith("e"):
        t = t[:-1]
    out = ""
    for ch in t:
        c = "a" if ch in "aeiou" else ch
        if out[-1:] != c:
            out += c
    return out


def skeleton(key):
    out = ""
    for i, ch in enumerate(key):
        if ch == "a" or (i > 1 and ch in "whi"):
            continue
        if out[-1:] != ch:
            out += ch
    return out


def sounds_like(a, b):
    x, y = sound_key(a), sound_key(b)
    if len(x) < 3 or len(y) < 3:
        return 1.0 if x == y else 0.0
    if x[0] != y[0]:
        return 0.0
    sx, sy = skeleton(x), skeleton(y)
    bones = 0.0
    if len(sx) >= 3 and len(sy) >= 3:
        bones = 1.0 if sx == sy else closeness(sx, sy) * 0.9
    return max(closeness(x, y), bones)


def fit(spoken, name):
    """How well a spoken name fits an installed or on-screen name, 0 to 1."""
    s, n = simplify(spoken), simplify(name)
    if not s or not n:
        return 0.0
    if s == n:
        return 1.0
    cs, cn = s.replace(" ", ""), n.replace(" ", "")
    if cs == cn:
        return 0.97
    sw, nw = s.split(" "), n.split(" ")
    best = 0.0
    if n.startswith(s + " ") or (len(s) >= 3 and n.startswith(s)):
        best = max(best, 0.86 - 0.02 * max(0, len(nw) - len(sw)))
    if s.startswith(n + " "):
        best = max(best, 0.7)
    shared = set(sw) & set(nw)
    if len(shared) == len(sw):
        best = max(best, 0.82 - 0.03 * (len(nw) - len(shared)))
    elif shared:
        best = max(best, 0.7 * len(shared) / len(set(sw) | set(nw)))
    return max(best, 0.78 * closeness(cs, cn))


def name_score(spoken, name):
    """Spelling fit or sound-alike fit, whichever is better."""
    sounds = sounds_like(spoken, name)
    needed = 0.9 if len(sound_key(name)) <= 6 else 0.84
    return max(fit(spoken, name), sounds * 0.95 if sounds >= needed else 0.0)


def best_name(spoken, names):
    """The installed name that fits what was said, or None when nothing is close enough."""
    s = simplify(spoken)
    if s.endswith(" app"):
        s = s[:-4]
    if s.startswith("the "):
        s = s[4:]
    best, top = None, 0.0
    for n in names:
        score = name_score(s, n)
        if score > top:
            best, top = n, score
    return best if top >= 0.72 else None


class Utterance:
    """A sentence split into words that remembers the original spelling."""

    def __init__(self, text, words=None):
        self.text = text
        if words is None:
            words = []
            for m in re.finditer(r"\S+", text):
                key = simplify(m.group()).replace(" ", "")
                if key:
                    words.append((key, m.start(), m.end()))
        self.words = words
        self.keys = [w[0] for w in words]

    def original(self, lo, hi):
        if lo >= hi or lo < 0 or hi > len(self.words):
            return ""
        return self.text[self.words[lo][1]:self.words[hi - 1][2]].strip(" ,;:!?")

    def slice(self, lo, hi):
        return Utterance(self.text, self.words[lo:hi])


_SMALL = {w: i for i, w in enumerate(
    "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen "
    "seventeen eighteen nineteen".split())}
_SMALL.update({"oh": 0, "a": 1, "an": 1, "won": 1, "to": 2, "too": 2, "for": 4, "ate": 8})
_TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
         "eighty": 80, "ninety": 90}
_WHOLE = {"half": 50, "halfway": 50, "max": 100, "maximum": 100, "full": 100, "all": 100, "quarter": 25,
          "minimum": 0, "nothing": 0, "none": 0}
_NOISE = {"and", "percent", "per", "cent", "%", "the", "way", "of", "it", "level"}
_LENIENT = {"a", "an", "won", "to", "too", "for", "ate"}
_LIMIT = 10 ** 15
ORDINALS = {"first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4, "fifth": 5,
            "5th": 5, "sixth": 6, "6th": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "last": -1}


def whole_number(w):
    """Plain digits only, with an optional sign, and not absurdly long."""
    return int(w) if re.fullmatch(r"[+-]?[0-9]{1,15}", w) else None


def number(keys):
    words = []
    for k in keys:
        if k.endswith("%"):
            k = k[:-1]
        words += [p for p in k.split("-") if p]
    words = [w for w in words if w not in _NOISE]
    if not words:
        return None
    if len(words) == 1:
        n = whole_number(words[0])
        if n is not None:
            return n
        if words[0] in _WHOLE:
            return _WHOLE[words[0]]
    if all(w in _LENIENT for w in words):
        return None
    total = current = 0
    for w in words:
        n = whole_number(w)
        if n is not None:
            current += n
        elif w in _SMALL:
            current += _SMALL[w]
        elif w in _TENS:
            current += _TENS[w]
        elif w == "hundred":
            current = max(current, 1) * 100
        elif w == "thousand":
            total, current = total + max(current, 1) * 1000, 0
        else:
            return None
        if total + current > _LIMIT:
            return None
    return total + current
