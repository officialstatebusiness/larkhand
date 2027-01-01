"""Everything Larkhand remembers. Kept in one readable file on this computer; what you say is never written down."""
import json
import os

LEVELS = ("standard", "careful", "everything")
DEFAULTS = {
    "confirm": "standard", "search": "https://duckduckgo.com/?q=", "place": "", "online": False, "fahrenheit": True,
    "clock24": False, "punctuation": True, "speak": True, "alwaysListening": False, "requireHey": False, "sensitivity": 0.55,
    "practice": False, "drag": False, "raiseToStart": False, "headPointer": False, "dwellClick": False, "holdClick": False,
    "tiltScroll": False, "mouthClick": False, "edgeScroll": False, "reach": 0.6, "gestures": {}, "shortcuts": {}}


def path():
    return os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "larkhand", "settings.json")


def data_folder():
    return os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "larkhand")


def checked(raw):
    """Keeps only known settings of the right kind; anything odd goes back to its usual value."""
    s = json.loads(json.dumps(DEFAULTS))
    for k, usual in DEFAULTS.items():
        v = raw.get(k) if isinstance(raw, dict) else None
        if isinstance(usual, float) and isinstance(v, (int, float)) and not isinstance(v, bool):
            s[k] = float(v)
        elif type(v) is type(usual):
            s[k] = {a: b for a, b in v.items() if isinstance(b, str)} if isinstance(v, dict) else v
    if s["confirm"] not in LEVELS:
        s["confirm"] = "standard"
    s["sensitivity"] = min(1.0, max(0.0, s["sensitivity"]))
    s["reach"] = min(1.0, max(0.3, s["reach"]))
    return s


def load(where):
    try:
        with open(where, encoding="utf-8") as f:
            return checked(json.load(f))
    except (OSError, ValueError):
        return checked({})


def save(settings, where):
    os.makedirs(os.path.dirname(where), mode=0o700, exist_ok=True)
    with open(where + ".new", "w", encoding="utf-8") as f:
        json.dump(settings, f, indent=2, ensure_ascii=False)
    os.replace(where + ".new", where)
