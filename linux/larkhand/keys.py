"""Key names and their standard numbers (keysyms), used by X11 and by the Wayland portal alike."""
KEYSYMS = {"enter": 0xFF0D, "space": 0x20, "escape": 0xFF1B, "up": 0xFF52, "down": 0xFF54, "left": 0xFF51, "right": 0xFF53,
           "pageup": 0xFF55, "pagedown": 0xFF56, "backspace": 0xFF08, "delete": 0xFFFF, "insert": 0xFF63, "tab": 0xFF09,
           "home": 0xFF50, "end": 0xFF57, "ctrl": 0xFFE3, "alt": 0xFFE9, "shift": 0xFFE1, "win": 0xFFEB, "\n": 0xFF0D, "\t": 0xFF09}
KEYSYMS.update(("f%d" % i, 0xFFBD + i) for i in range(1, 13))


def keysym(key):
    """A named key, or any one character."""
    if key in KEYSYMS:
        return KEYSYMS[key]
    if len(key) != 1:
        raise ValueError("no key called %r" % key)
    n = ord(key)
    return n if 0x20 <= n <= 0x7E or 0xA0 <= n <= 0xFF else 0x1000000 | n
