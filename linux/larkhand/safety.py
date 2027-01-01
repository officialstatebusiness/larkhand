"""What must be asked first, and what is never done. No setting reaches the rules marked ALWAYS."""
import re

from .helpers import is_messaging, risky_label
from .wording import WORDS, simplify

LEVELS = ("standard", "careful", "everything")


def level_asks(level, risk):
    """Risky things (2) are ALWAYS asked about; the level only adds more questions."""
    return risk >= 2 or (risk == 1 and level in ("careful", "everything")) or level == "everything"


def is_terminal(app):
    s = simplify(app)
    words = set(re.split(r"[\s.]+", s)) | {s}
    return any(a in words for a in WORDS["terminalApps"])


def _writes(mods, key):
    """This key would put something into a box."""
    return (not set(mods) - {"shift"} and (len(key) == 1 or key == "space")) or (key == "v" and "ctrl" in mods) or \
        (key == "insert" and "shift" in mods)


def key_rule(mods, key, app, focus, label):
    """ALWAYS. Returns ("ok" | "ask" | "refuse", words). focus is password, text, other or unknown."""
    if focus == "password" and _writes(mods, key):
        return "refuse", "I never type into password boxes."
    if focus == "unknown" and _writes(mods, key):
        return "ask", "I can't tell what kind of box this is. If it isn't for a password, shall I do that here?"
    if key == "delete" and "shift" in mods:
        return "refuse", "That can delete for good, so I don't press it."
    if key in ("delete", "backspace") and focus != "text":
        return "ask", "Press %s? It may delete something." % key
    if key == "d" and "ctrl" in mods and focus != "text":
        return "ask", "Press ctrl D? It may delete something."
    if key == "f4" and "alt" in mods:
        return "ask", "Press alt F4? It closes what is in front."
    if key == "enter" and is_messaging(app):
        return "ask", "Press Return? It may send your message."
    if key in ("enter", "space") and focus != "text" and risky_label(label):
        return "ask", "Press \u201c%s\u201d?" % label
    return "ok", ""


def type_rule(text, app, focus):
    """ALWAYS. What to do before typing this text."""
    if focus == "password":
        return "refuse", "I never type into password boxes."
    if "\n" in text and is_messaging(app):
        return "ask", "This has a new line in it, which may send your message. Type it?"
    if "\n" in text and is_terminal(app):
        return "ask", "This has a new line in it, which runs it as a command. Type it?"
    if focus == "unknown":
        return "ask", "I can't tell what kind of box this is. If it isn't for a password, shall I type here?"
    return "ok", ""


def yes_or_no(heard):
    """True, False, or None when it was neither."""
    s = simplify(heard)
    return True if s in WORDS["yes"] else False if s in WORDS["no"] else None
