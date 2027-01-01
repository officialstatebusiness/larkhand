"""Spoken amounts, arithmetic, units, lengths of time, keys, addresses, folder names. Pure logic."""
import math
import re

from .wording import ORDINALS, WORDS, name_score, number, simplify, whole_number


def amount(keys):
    words = [k for k in keys if k]
    if not words:
        return None
    if len(words) == 1 and re.fullmatch(r"[+-]?([0-9]{1,15}(\.[0-9]*)?|\.[0-9]+)", words[0]):
        return float(words[0])
    if words in (["a", "half"], ["half"]):
        return 0.5
    if words in (["a", "dozen"], ["dozen"]):
        return 12.0
    if words[-3:] == ["and", "a", "half"] and words.index("and") == len(words) - 3:
        whole = amount(words[:-3])
        if whole is not None:
            return whole + 0.5
    if "point" in words:
        at = words.index("point")
        whole = amount(words[:at])
        if whole is None:
            if at:
                return None
            whole = 0
        digits = ""
        for w in words[at + 1:]:
            n = number([w])
            if n is not None and 0 <= n < 10:
                digits += str(n)
            elif whole_number(w) is not None:
                digits += w
            else:
                return None
        try:
            return float("%d.%s" % (int(whole), digits))
        except ValueError:
            return None
    n = number(words)
    return None if n is None else float(n)


def split_amount(keys):
    """"5.5 miles" becomes (5.5, ["miles"]); the longest number at the start wins."""
    for cut in range(len(keys) - 1, 0, -1):
        n = amount(keys[:cut])
        if n is not None:
            return n, keys[cut:]
    m = re.match(r"[0-9.]+", keys[0]) if keys else None
    if m:
        try:
            n = float(m.group())
        except ValueError:
            return None
        unit = keys[0][m.end():]
        return n, ([unit] if unit else []) + keys[1:]
    return None


def show(x):
    if math.isnan(x) or math.isinf(x):
        return "not a number"
    if abs(x - round(x)) < 1e-9 and abs(x) < 1e15:
        return format(int(round(x)), ",")
    if abs(x) >= 1:
        return format(round(x, 2), ",.2f").rstrip("0").rstrip(".")
    s = "%.3g" % x
    return format(float(s), ".12f").rstrip("0").rstrip(".") if "e" in s else s


# Arithmetic ---------------------------------------------------------------------------------------------------

_SIMPLE = {"plus": "+", "+": "+", "add": "+", "added": "+", "minus": "-", "-": "-", "less": "-", "subtract": "-",
           "times": "*", "x": "*", "\u00d7": "*", "*": "*", "multiplied": "*", "divided": "/", "over": "/", "/": "/",
           "\u00f7": "/"}
_FOLLOW = {"plus": "to", "+": "to", "add": "to", "added": "to", "times": "by", "x": "by", "*": "by", "multiplied": "by",
           "\u00d7": "by", "divided": "by", "over": "by", "/": "by", "\u00f7": "by"}
_SKIP = {"what", "what's", "is", "equals", "equal", "the", "calculate", "compute", "how", "much", "?"}


def _tokens(k):
    out, words, i = [], [], 0

    def flush():
        if not words:
            return True
        n = amount(words)
        words.clear()
        if n is None:
            return False
        out.append(n)
        return True

    while i < len(k):
        w, nxt = k[i], k[i + 1] if i + 1 < len(k) else ""
        op, skip = None, 1
        if w in _SIMPLE:
            op = _SIMPLE[w]
            skip = 2 if _FOLLOW.get(w) == nxt and nxt else 1
        elif w in ("percent", "%"):
            if nxt != "of":
                if not flush():
                    return None
                out += [0.01, "*"]
                i += 1
                continue
            op, skip = "%", 2
        elif w in ("squared", "cubed"):
            if not flush():
                return None
            out += ["^", 2.0 if w == "squared" else 3.0]
            i += 1
            continue
        elif w == "power" or (w == "to" and nxt == "the"):
            op, j = "^", i + 1
            while j < len(k) and k[j] in ("the", "power", "of"):
                j += 1
            skip = j - i
        elif w == "square" and nxt == "root":
            op, skip = "sqrt", 3 if i + 2 < len(k) and k[i + 2] == "of" else 2
        elif w == "root":
            op, skip = "sqrt", 2 if nxt == "of" else 1
        elif w == "negative":
            op = "neg"
        elif w in _SKIP:
            i += 1
            continue
        if op:
            if not flush():
                return None
            out.append(op)
            i += skip
        else:
            words.append(w)
            i += 1
    if not flush():
        return None
    return out if any(isinstance(t, float) for t in out) else None


def calculate(keys):
    t = _tokens(list(keys))
    if t is None or len(t) > 400:
        return None
    pos = [0]

    def peek():
        return t[pos[0]] if pos[0] < len(t) else None

    def primary():
        tok = peek()
        if tok is None:
            return None
        pos[0] += 1
        if isinstance(tok, float):
            return tok
        if tok in ("sqrt", "neg", "-"):
            v = primary()
            if v is None:
                return None
            return -v if tok != "sqrt" else (math.sqrt(v) if v >= 0 else math.nan)
        return None

    def power():
        v = primary()
        while v is not None and peek() == "^":
            pos[0] += 1
            e = primary()
            if e is None:
                return None
            try:
                v = v ** e
                v = math.nan if isinstance(v, complex) else float(v)
            except (OverflowError, ZeroDivisionError):
                v = math.nan
        return v

    def product():
        v = power()
        while v is not None and peek() in ("*", "/", "%"):
            c = peek()
            pos[0] += 1
            r = power()
            if r is None:
                return None
            v = v * r if c == "*" else (v / 100 * r if c == "%" else (v / r if r else math.nan))
        return v

    def total():
        v = product()
        while v is not None and peek() in ("+", "-"):
            c = peek()
            pos[0] += 1
            r = product()
            if r is None:
                return None
            v = v + r if c == "+" else v - r
        return v

    v = total()
    return v if v is not None and pos[0] == len(t) else None


def calc_keys(keys, first):
    return (["square", "root", "of"] if first == "square" else []) + list(keys)


# Units and time -----------------------------------------------------------------------------------------------

def unit(words):
    w = [x for x in words if x not in ("degree", "degrees", "a", "an", "the")]
    if w[:1] == ["per"]:
        w = w[1:]
    return WORDS["units"].get(" ".join(w))


def unit_name(words):
    return " ".join(w for w in words if w not in ("degree", "degrees"))


def convert(n, a, b):
    if a[0] != b[0]:
        return None
    return (n * a[1] + a[2] - b[2]) / b[1]


def conversion(what, target):
    """(amount, from unit, to unit, from words), or None when the words aren't two units of the same kind."""
    parts = split_amount(what)
    if parts is None and what and what[0] in ("a", "an", "one"):
        parts = (1.0, what[1:])
    if parts is None:
        return None
    a, b = unit(parts[1]), unit(target)
    return (parts[0], a, b, parts[1]) if a and b and a[0] == b[0] else None


_TIME = {"second": 1, "seconds": 1, "sec": 1, "secs": 1, "minute": 60, "minutes": 60, "min": 60, "mins": 60,
         "hour": 3600, "hours": 3600, "hr": 3600, "hrs": 3600}


def seconds(keys):
    k = [w for w in keys if w not in ("and", "for", "the")]
    if k in (["half", "an", "hour"], ["half", "hour"]):
        return 1800.0
    if k in (["quarter", "of", "an", "hour"], ["quarter", "hour"], ["a", "quarter", "of", "an", "hour"]):
        return 900.0
    last = next((3600 if w.startswith("hour") else 60 for w in reversed(k) if w.startswith(("hour", "min"))), None)
    total, pending, saw = 0.0, [], False
    for w in k:
        if w in _TIME:
            n = amount(pending) if pending else 1
            if n is None:
                return None
            total, pending, saw = total + n * _TIME[w], [], True
        elif w == "half" and saw and not pending and last:
            total += 0.5 * last
        elif w in ("a", "an") and not pending:
            continue
        else:
            pending.append(w)
    return total if saw and total > 0 and not pending else None


def spoken_time(secs):
    s = int(round(secs))
    h, m, x = s // 3600, s % 3600 // 60, s % 60
    parts = []
    for n, word in ((h, "hour"), (m, "minute"), (x if h == 0 else 0, "second")):
        if n > 0:
            parts.append("%d %s%s" % (n, word, "" if n == 1 else "s"))
    return " and ".join(parts) or "0 seconds"


# Keys, dictation, addresses, folders --------------------------------------------------------------------------

def key_combo(spoken):
    """"command shift t" becomes (["ctrl", "shift"], "t"). None when it isn't a key name."""
    words = [w for w in simplify(spoken).replace("+", " ").split() if w not in ("key", "the", "button", "plus", "and")]
    mods = []
    while words and words[0] in WORDS["modifiers"] and not (len(words) == 1 and words[0] in ("windows", "super", "start")):
        m = WORDS["modifiers"][words.pop(0)]
        if m not in mods:
            mods.append(m)
    rest = " ".join(words)
    if not rest:
        return None
    if rest in ("windows", "super", "start"):
        return mods, "win"
    if rest in WORDS["namedKeys"]:
        return mods, WORDS["namedKeys"][rest]
    if len(rest) == 1 and rest.isascii() and rest.isalnum():
        return mods, rest
    if rest in WORDS["letterNames"]:
        return mods, WORDS["letterNames"][rest]
    return None


def punctuate(s):
    for word, mark in WORDS["dictationMarks"]:
        s = re.sub(r"\s*\b%s\b" % word, lambda _: mark, s, flags=re.I)
    out, capital = [], False
    for ch in s:
        if capital and ch.isalpha():
            out.append(ch.upper())
            capital = False
            continue
        if ch in ".?!\n":
            capital = True
        elif not ch.isspace() and ch not in ",:;'\"-\u2013\u201c\u201d()&@":
            capital = False
        out.append(ch)
    return "".join(out).replace("\n ", "\n")


def looks_like_address(s):
    s = s.lower()
    return " dot " in s or s.endswith(" dot com") or \
        re.fullmatch(r"[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/.*)?", s) is not None


def address(spoken):
    s = spoken.lower()
    for word, mark in ((" dot ", "."), (" slash ", "/"), (" colon ", ":"), (" dash ", "-"), (" hyphen ", "-")):
        s = s.replace(word, mark)
    s = s.replace("dot com", ".com").strip(" .,!?")
    for p in ("the website ", "website ", "the site ", "site ", "the page "):
        if s.startswith(p):
            s = s[len(p):]
    s = s.replace(" ", "")
    if not s:
        return None
    if "." not in s:
        s += ".com"
    if not s.startswith(("http://", "https://")):
        s = "https://" + s
    m = re.match(r"https?://([^/:?#]+)(:[0-9]{1,5})?(?=[/?#]|$)", s)
    host = m.group(1) if m else ""
    return s if re.fullmatch(r"[a-z0-9-]+(\.[a-z0-9-]+)+", host) and not re.search(r"[\s\"<>\\^`{|}]", s) else None


def host(url):
    return re.sub(r"^https?://", "", url).split("/")[0].split("?")[0].split("#")[0].split(":")[0]


_PROGRAMS = (".exe", ".com", ".bat", ".cmd", ".ps1", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".msi", ".msp", ".scr", ".pif",
             ".hta", ".cpl", ".reg", ".lnk", ".jar", ".msix", ".appx", ".appinstaller", ".application", ".appref-ms", ".url",
             ".chm", ".sh", ".run", ".bin", ".desktop", ".appimage", ".py", ".pl", ".deb", ".rpm", ".flatpakref", ".iso", ".inf")


def runs_as_program(name):
    """Opening this runs something, instead of showing it, so it is always asked about."""
    return name.lower().rstrip(". ").endswith(_PROGRAMS)


def percent(s):
    """Safe to put in a web address."""
    return "".join(chr(b) if chr(b) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~" else "%%%02X" % b
                   for b in s.encode("utf-8"))


def well_known_folder(spoken):
    return WORDS["folders"].get(simplify(spoken).replace("my ", "").replace(" folder", ""))


_RESERVED = {"con", "prn", "aux", "nul"} | {"%s%d" % (p, i) for p in ("com", "lpt") for i in range(1, 10)}


def clean_name(s):
    """A safe folder name: no slashes, nothing either system refuses, first letter capital."""
    s = "".join(c for c in s if c not in ':/\\<>"|?*' and ord(c) >= 32).strip(" .\t\n")[:120].strip(" .")
    if s.split(".")[0].lower() in _RESERVED:
        s += " folder"
    return s[:1].upper() + s[1:]


def placement(spoken):
    s = simplify(spoken).replace(" of the screen", "").replace(" side", "").replace("the ", "")
    return WORDS["placements"].get(s)


def place(kind, area, now):
    """Target (x, y, width, height) inside the usable screen area; y grows downward."""
    x, y, w, h = area
    hw, hh = w // 2, h // 2
    if kind == "fill":
        return x, y, w, h
    if kind == "center":
        cw, ch = min(now[2], w), min(now[3], h)
        return x + (w - cw) // 2, y + (h - ch) // 2, cw, ch
    left = kind in ("left", "topLeft", "bottomLeft")
    wide = kind in ("top", "bottom")
    tall = kind in ("left", "right")
    low = kind in ("bottom", "bottomLeft", "bottomRight")
    return (x if left or wide else x + hw, y + hh if low else y, w if wide else hw, h if tall else hh)


_RISKY = [" %s " % w for w in WORDS["riskyWords"]]


def risky_label(label):
    s = " %s " % simplify(label)
    return any(w in s for w in _RISKY)


def is_messaging(app):
    """Return usually sends in these apps. Matches whole words of the program's name."""
    s = simplify(app)
    if s.endswith(".exe"):
        s = s[:-4]
    words = set(re.split(r"[\s.]+", s)) | {s}
    return any(a in words or simplify(a) == s for a in WORDS["messagingApps"])


def click_target(text):
    """"the second Edit button" becomes ("edit", 2)."""
    words, nth = simplify(text).split(), None
    if words[:1] == ["the"]:
        words = words[1:]
    if len(words) > 1 and words[0] in ORDINALS:
        nth = ORDINALS[words.pop(0)]
    for tail in ("button", "link", "tab", "checkbox", "item", "field", "box", "icon"):
        if len(words) > 1 and words[-1] == tail:
            words.pop()
    return " ".join(words), nth


def pick(target, nth, labels):
    """Which on-screen name was meant: labels are in reading order. nth 0 means the best, -1 the last. None when none fits."""
    scores = [name_score(target, n) if n else 0.0 for n in labels]
    top = max(scores, default=0.0)
    if top < 0.72:
        return None
    close = [i for i, s in enumerate(scores) if s >= top - 0.03]
    if not nth:
        return scores.index(top)
    return close[-1] if nth < 0 else close[nth - 1] if nth <= len(close) else None


def free_name(wanted, taken):
    """Never writes over anything: "Taxes", then "Taxes 2"."""
    if not taken(wanted):
        return wanted
    return next(n for n in ("%s %d" % (wanted, i) for i in range(2, 100000)) if not taken(n))
