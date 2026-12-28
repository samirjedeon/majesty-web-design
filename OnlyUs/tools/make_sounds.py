#!/usr/bin/env python3
"""Synthesises every sound OnlyUs ships with (no third-party audio).

Run from the OnlyUs folder:  python3 tools/make_sounds.py
Output: Resources/Sounds/*.wav — 16-bit mono PCM, the format iOS accepts
for notification and AlarmKit sounds (each under 30 seconds).
"""
import math, os, struct, wave

RATE = 22050
OUT = os.path.join(os.path.dirname(__file__), "..", "Resources", "Sounds")
N = {"C4": 261.63, "D4": 293.66, "E4": 329.63, "F4": 349.23, "G4": 392.0, "A4": 440.0, "B4": 493.88,
     "C5": 523.25, "D5": 587.33, "E5": 659.25, "F5": 698.46, "G5": 783.99, "A5": 880.0, "B5": 987.77,
     "C6": 1046.5, "E6": 1318.5, "G6": 1568.0, "A3": 220.0, "G3": 196.0, "E3": 164.81, "C3": 130.81}

def tone(buf, start, freq, dur, vol=0.5, attack=0.008, decay=3.0, partials=((1, 1.0), (2, 0.35), (3, 0.12))):
    """Adds one bell-like note (fast attack, exponential decay) into buf."""
    s0 = int(start * RATE)
    for i in range(int(dur * RATE)):
        if s0 + i >= len(buf): break
        t = i / RATE
        env = min(1.0, t / attack) * math.exp(-decay * t)
        buf[s0 + i] += vol * env * sum(a * math.sin(2 * math.pi * freq * h * t) for h, a in partials)

def thump(buf, start, vol=0.9):
    """A soft low heartbeat thud."""
    s0 = int(start * RATE)
    for i in range(int(0.22 * RATE)):
        if s0 + i >= len(buf): break
        t = i / RATE
        f = 70 - 60 * t
        buf[s0 + i] += vol * math.exp(-18 * t) * math.sin(2 * math.pi * f * t)

def write(name, seconds, build):
    buf = [0.0] * int(seconds * RATE)
    build(buf)
    peak = max(1e-9, max(abs(x) for x in buf))
    fade = int(0.03 * RATE)
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        frames = bytearray()
        for i, x in enumerate(buf):
            g = min(1.0, (len(buf) - i) / fade)
            frames += struct.pack("<h", int(max(-1, min(1, x / peak * 0.85 * g)) * 32767))
        w.writeframes(bytes(frames))
    print(f"{name}: {seconds:.1f}s")

def seq(notes, step, **kw):
    def build(buf):
        for i, n in enumerate(notes):
            for part in (n if isinstance(n, tuple) else (n,)):
                if part: tone(buf, i * step, N[part], 1.6, **kw)
    return build

os.makedirs(OUT, exist_ok=True)

# Love buttons — each its own short phrase.
write("love-thinking.wav", 1.8, seq(["E5", "G5", "C6"], 0.14, vol=0.4, decay=4))
write("love-miss.wav", 2.2, seq(["A4", "E5", "C5"], 0.28, vol=0.45, decay=2.2))
write("love-kiss.wav", 1.2, seq(["C6", "G6"], 0.09, vol=0.4, decay=7))
write("love-hug.wav", 2.4, seq([("C4", "E4", "G4"), None, ("C4", "E4", "G4", "C5")], 0.3, vol=0.35, decay=1.6))
write("love-beauty.wav", 2.4, seq(["G5", "E6", "G5", "E6", None, "G5", "E6"], 0.16, vol=0.45, decay=5))
write("love-morning.wav", 2.4, seq(["C5", "E5", "G5", "C6"], 0.2, vol=0.4, decay=2.5))
write("love-night.wav", 2.8, seq(["C6", "G5", "E5", "C5"], 0.32, vol=0.35, decay=1.8))
write("love-attention.wav", 1.8, seq(["A5", "A5", "A5", None, "A5", "A5", "A5"], 0.12, vol=0.45, decay=9))

def heartbeat(buf):
    for b in range(3):
        thump(buf, 0.05 + b * 0.86); thump(buf, 0.05 + b * 0.86 + 0.17, vol=0.6)
write("love-heartbeat.wav", 2.8, heartbeat)

# Alarms — 28 seconds each, looping a phrase that grows more insistent.
def alarm(phrase, step, gap, **kw):
    def build(buf):
        t, loop = 0.0, 0
        while t < len(buf) / RATE - 1.5:
            vol = min(0.6, 0.25 + loop * 0.05)
            for i, n in enumerate(phrase):
                for part in (n if isinstance(n, tuple) else (n,)):
                    if part: tone(buf, t + i * step, N[part], 1.4, vol=vol, **kw)
            t += len(phrase) * step + gap
            loop += 1
    return build

write("alarm-sunrise.wav", 28, alarm(["C5", "E5", "G5", "C6", "G5", "E5"], 0.22, 0.7, decay=3))
write("alarm-chimes.wav", 28, alarm(["E5", "B5", "G5", "E6"], 0.34, 1.0, decay=2))
write("alarm-bells.wav", 28, alarm([("C5", "E5"), ("D5", "F5"), ("E5", "G5"), ("C5", "C6")], 0.26, 0.6, decay=4))

def pulse_alarm(buf):
    t = 0.0
    while t < len(buf) / RATE - 1.2:
        thump(buf, t); thump(buf, t + 0.17, vol=0.6)
        tone(buf, t + 0.02, N["G5"], 0.8, vol=0.18, decay=5); tone(buf, t + 0.19, N["C6"], 0.8, vol=0.14, decay=5)
        t += 0.86
write("alarm-pulse.wav", 28, pulse_alarm)

# The 28-second sound attached to the "wake now" push notification.
write("wake-push.wav", 28, alarm(["G5", "C6", "E6", "C6"], 0.18, 0.45, decay=4))
