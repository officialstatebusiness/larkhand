"""The command line. Printing a plan needs nothing but Python; the window needs GTK."""

VERSION = "1.0.0"
HELP = """Larkhand
  (nothing)           open the window
  --listen            start listening for a few seconds (for a shortcut of your own)
  --off               turn everything off
  --plan "sentence"   print what a sentence would do, and do nothing
  --check FILE        try the parts that need a desktop and write the results to FILE
  --version"""


def main(args):
    if args[:1] == ["--version"]:
        print("Larkhand " + VERSION)
        return 0
    if args[:1] == ["--plan"] and len(args) > 1:
        from .understanding import Interpreter
        plan = Interpreter(system="linux").understand(" ".join(args[1:]))
        print(plan.describe("linux"))
        return 0 if plan.heard is None else 1
    if args not in ([], ["--listen"], ["--off"]) and not (len(args) == 2 and args[0] == "--check"):
        print(HELP)
        return 0 if args == ["--help"] else 2
    try:
        if args[:1] == ["--check"]:
            from .check import run
            return run(args[1])
        from .front import run
    except (ImportError, ValueError) as e:
        print("Larkhand's window needs GTK 3 for Python, which is missing here (%s). The guide says how to add it." % e)
        return 1
    return run(args)
