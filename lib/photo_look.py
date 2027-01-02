"""Look at photos and say which way up they are. Started by lib/photos.sh.

Usage: photo_look.py MODEL THUMB_DIR < photo paths separated by NUL

Prints one line per photo, "INDEX<TAB>VERDICT": ok, right, down or left (the turn it
needs), unsure, or error. Photos that need a turn or are unsure also get a small copy,
THUMB_DIR/INDEX.jpg; it is shown turned when a turn is suggested. Photos are only read.
"""
import os
import subprocess
import sys
from collections import deque
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import onnxruntime

TURNS = ("ok", "right", "down", "left")       # the model's four answers, in its order
DEGREES = {"right": 90, "down": 180, "left": 270}
LOOKS = 4                                     # one for each way a photo can be held
CLEAR = 0.8                                   # a clear look
MEAN = np.array([0.485, 0.456, 0.406], "f4")
STD = np.array([0.229, 0.224, 0.225], "f4")
# several photos are read at once, and the model needs the processor too
ONE_THREAD = {**os.environ, "OMP_NUM_THREADS": "1", "MAGICK_THREAD_LIMIT": "1"}


def decide(looks):
    """What to say about a photo after the looks so far.

    looks holds 1 to LOOKS pairs (turn, confidence): turn is one of TURNS, confidence
    runs from 0 to 1 (this model rarely goes above 0.93). Each look shows the model the
    photo held another way; its answer is already converted back, so a model that
    really sees which way is up says the same turn every time.

    Return one of TURNS, "unsure", or None to look again. A look takes about a second.
    None is not possible after the last look.
    """
    # A missed photo only stays sideways, but a wrong turn spoils a good one: leaving a
    # photo alone takes one clear look, turning it takes every look clearly saying the
    # same. A weak look means another copy of the photo could get another answer.
    turn, confidence = looks[0]
    if any(other != turn for other, _ in looks):
        return "unsure"
    if turn == "ok" and confidence >= CLEAR:
        return "ok"
    if turn != "ok" and looks[-1][1] < CLEAR:
        return "unsure"
    return turn if len(looks) == LOOKS else None


def convert(data, *args):
    return subprocess.run(["convert", *args], input=data, capture_output=True, check=True, env=ONE_THREAD).stdout


def load(path):
    """The photo as the model wants it (416x416), and a small copy to show."""
    with open(path, "rb") as f:
        data = f.read()
    small = convert(data, "-define", "jpeg:size=900x900", "jpeg:-", "-strip",
                    "-resize", "900x900>", "-quality", "90", "jpeg:-")
    raw = convert(small, "jpeg:-", "-resize", "416x416!", "-colorspace", "sRGB",
                  "-type", "TrueColor", "-depth", "8", "rgb:-")
    return np.frombuffer(raw, "u1").reshape(416, 416, 3), small


def look(session, name, pixels, k):
    """Show the model the photo turned k quarters to the left."""
    x = np.rot90(pixels, k)[16:400, 16:400] / np.float32(255)
    x = ((x - MEAN) / STD).astype("f4").transpose(2, 0, 1)[None]
    z = session.run(None, {name: x})[0][0]
    p = np.exp(z - z.max())
    p /= p.sum()
    best = int(p.argmax())
    return TURNS[(best - k) % 4], float(p[best])


def main():
    model, thumbs = sys.argv[1:3]
    paths = [os.fsdecode(p) for p in sys.stdin.buffer.read().split(b"\0") if p]
    onnxruntime.set_default_logger_severity(3)
    options = onnxruntime.SessionOptions()
    # threads beyond the real cores make it slower
    options.intra_op_num_threads = max(1, (os.cpu_count() or 2) // 2)
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    session = onnxruntime.InferenceSession(model, options, providers=["CPUExecutionProvider"])
    name = session.get_inputs()[0].name

    # Read a few photos ahead while the model works: network drives are slow
    with ThreadPoolExecutor(4) as pool:
        ahead, todo = deque(), iter(enumerate(paths))
        while True:
            while len(ahead) < 6:
                item = next(todo, None)
                if item is None:
                    break
                ahead.append((item[0], pool.submit(load, item[1])))
            if not ahead:
                break
            index, job = ahead.popleft()
            try:
                pixels, small = job.result()
                looks, verdict = [], None
                while verdict is None and len(looks) < LOOKS:
                    looks.append(look(session, name, pixels, len(looks)))
                    verdict = decide(looks)
                verdict = verdict or "unsure"
                if verdict != "ok":
                    turn = ["-rotate", str(DEGREES[verdict])] if verdict in DEGREES else []
                    small = convert(small, "jpeg:-", *turn, "-resize", "320x320", "jpeg:-")
                    with open(os.path.join(thumbs, f"{index}.jpg"), "wb") as f:
                        f.write(small)
            except (OSError, ValueError, subprocess.CalledProcessError):
                verdict = "error"
            print(index, verdict, sep="\t", flush=True)


if __name__ == "__main__":
    main()
