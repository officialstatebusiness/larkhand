"""What to do with words that were heard. Pure logic: the microphone is somewhere else."""
from .helpers import well_known_folder
from .safety import yes_or_no
from .wording import Utterance, simplify


def worth(interpreter, text):
    """How much sense a guess makes: 0 when it isn't understood."""
    plan = interpreter.understand(text)
    if not plan.steps:
        return 0.0
    total = 2.0
    for s in plan.steps:
        if "app" in s.slots:
            total += 2 if interpreter.app_known(s.text("app")) else -1
        if "folder" in s.slots and well_known_folder(s.text("folder")):
            total += 1
    return total


def pick(interpreter, guesses):
    """The guess that makes the most sense; the first one wins ties."""
    best, top = (guesses[0] if guesses else ""), -1e9
    for i, g in enumerate(guesses):
        score = worth(interpreter, g) + (0.5 if i == 0 else 0)
        if score > top:
            best, top = g, score
    return best


def heard(interpreter, guesses, listening, question):
    """"run WORDS", "yes", "no", "awake" (only the name was said) or None.

    listening: the talk key is held, or the name was just said. Otherwise only words after the name count.
    While a question is open only a plain yes or no counts, and only from the first guess."""
    guesses = [g.strip() for g in guesses if simplify(g)]
    if not guesses:
        return None
    if question:
        u = interpreter.wake.strip(Utterance(guesses[0]))
        answer = yes_or_no(" ".join(u.keys))
        return None if answer is None else "yes" if answer else "no"
    if listening:
        return "run " + pick(interpreter, guesses)
    after, named = [], False
    for g in guesses:
        u = Utterance(g)
        at = interpreter.wake.locate(u.keys)
        if at is None:
            continue
        rest = u.original(at, len(u.keys))
        named = named or not rest
        if rest and interpreter.understand(rest).steps:
            after.append(rest)
    return "run " + pick(interpreter, after) if after else "awake" if named else None
