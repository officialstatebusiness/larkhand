"""Listening with a speech engine the person has added themselves. Linux has none built in, and Larkhand brings none along.

It runs as a small separate program: it records through the sound system, understands on this computer only, keeps nothing,
and leaves two minutes after the microphone was last needed.
Told "on", "off" or "end" (the talk key was let go), it answers one line of JSON at a time."""
import importlib.util
import json
import os
import queue
import shutil
import subprocess
import sys
import threading
import time

from .settings import data_folder

RATE = 16000
RECORDERS = (["parec", "--raw", "--format=s16le", "--rate=%d" % RATE, "--channels=1", "--latency-msec=60"],
             ["pw-record", "--format=s16", "--rate=%d" % RATE, "--channels=1", "-"],
             ["arecord", "-q", "-t", "raw", "-f", "S16_LE", "-r", str(RATE), "-c", "1"])
QUIET = 120


def places():
    folder = os.path.join(data_folder(), "speech")
    return os.path.join(folder, "python"), os.path.join(folder, "model")


def missing():
    """What is still needed before Larkhand can listen, or None."""
    engine, model = places()
    if engine not in sys.path and os.path.isdir(engine):
        sys.path.append(engine)
    if importlib.util.find_spec("vosk") is None:
        return "Listening needs a speech engine that you add yourself; the guide shows how. Typing works without it."
    if not os.path.isdir(os.path.join(model, "am")) and not os.path.isfile(os.path.join(model, "final.mdl")):
        return "The speech engine is here, but its language files are not; the guide shows where they go."
    if recorder() is None:
        return "No program that can record sound is installed; the guide names some."
    return None


def recorder():
    return next((c for c in RECORDERS if shutil.which(c[0])), None)


def guesses(result):
    """The words from the engine's answer, best first."""
    r = json.loads(result)
    every = [a.get("text", "") for a in r["alternatives"]] if "alternatives" in r else [r.get("text", "")]
    return list(dict.fromkeys(g.strip() for g in every if g.strip()))


class Session:
    """Turns sound and orders into lines. The engine and the clock come from outside, so this can be tested with pretend ones."""

    def __init__(self, engine, say, clock=time.monotonic):
        self.engine, self.say, self.clock = engine, say, clock
        self.ending, self.last = None, ""

    def sound(self, data):
        if self.engine.AcceptWaveform(data):
            self._send(self.engine.Result())
        else:
            part = json.loads(self.engine.PartialResult()).get("partial", "")
            if part and part != self.last:
                self.say({"partial": part})
            self.last = part
        if self.ending is not None and self.clock() >= self.ending:
            self.finish()

    def end(self):
        self.ending = self.clock() + 0.4   # the last word may still be on its way

    def finish(self):
        self.ending, self.last = None, ""
        self._send(self.engine.FinalResult())

    def reset(self):
        self.ending, self.last = None, ""
        self.engine.Reset()

    def _send(self, result):
        self.last = ""
        g = guesses(result)
        if g:
            self.say({"heard": g})


def main():
    inbox, recording = queue.Queue(), None

    def orders():
        for line in sys.stdin:
            inbox.put(line.strip())
        inbox.put("quit")

    def record(p):
        for data in iter(lambda: p.stdout.read(RATE // 5), b""):   # a tenth of a second at a time
            inbox.put((p, data))
        inbox.put((p, None))

    def say(what):
        print(json.dumps(what), flush=True)

    threading.Thread(target=orders, daemon=True).start()
    session, quiet_since = None, time.monotonic()
    while True:
        try:
            item = inbox.get(timeout=None if recording else max(0.1, QUIET - (time.monotonic() - quiet_since)))
        except queue.Empty:
            break
        if item == "quit":
            break
        if item == "on" and recording is None:
            # The microphone first, the engine after: what is said while it loads waits in line.
            command = recorder()
            problem = missing()
            if problem:
                say({"problem": problem})
                break
            recording = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            threading.Thread(target=record, args=(recording,), daemon=True).start()
            if session is None:
                import vosk
                vosk.SetLogLevel(-1)
                engine = vosk.KaldiRecognizer(vosk.Model(places()[1]), RATE)
                engine.SetMaxAlternatives(5)
                session = Session(engine, say)
        elif item == "off" and recording is not None:
            p, recording = recording, None
            p.terminate()
            p.wait()
            session.reset()
            quiet_since = time.monotonic()
        elif item == "end" and recording is not None:
            session.end()
        elif isinstance(item, tuple) and item[0] is recording:
            if item[1] is None:
                recording.wait()
                recording = None
                say({"problem": "The microphone stopped. Check that it is connected and not in use."})
                break
            session.sound(item[1])
    if recording is not None:
        recording.terminate()
        recording.wait()


if __name__ == "__main__":
    main()
