"""Synthesises assets/sounds/*.wav. Run from the repo root: python tool/sounds.py

Every sound is synthesised: nothing sampled, nothing to license. Warm rather
than clinical: a mallet voice (marimba/kalimba) or two slightly detuned
oscillators instead of bare sines, soft attacks, a low-pass to take the edge
off the panel's small speaker, and a little room. Keep them short and
distinct; the speaker is small and mono. The list at the bottom is the one
lib/audio/sounds.dart and the README carry.
"""
import math, os, random, wave, struct

SR = 22050

# partials as (multiple, amplitude)
MELLOW = [(1, 1.0), (2, 0.2), (3, 0.06)]
BELL = [(1, 1.0), (2.0, 0.32), (3.01, 0.1), (4.2, 0.04)]
REED = [(1, 1.0), (2, 0.35), (3, 0.22), (4, 0.1), (5, 0.06)]  # the urgent ones, rounder than a square


def tone(freq, dur, amp=0.5, partials=MELLOW, attack=0.015, decay=None, glide=None,
         am=None, detune=0.0018):
    """Two voices a hair apart (the chorus is the warmth), an envelope."""
    n = int(SR * dur)
    out = []
    ph1 = ph2 = 0.0
    for i in range(n):
        t = i / SR
        f = freq if glide is None else freq * (glide / freq) ** (t / dur)
        ph1 += 2 * math.pi * f * (1 - detune) / SR
        ph2 += 2 * math.pi * f * (1 + detune) / SR
        env = min(1.0, t / attack) if attack else 1.0
        if decay:
            env *= math.exp(-t / decay)
        env *= min(1.0, (dur - t) / 0.03)
        if am:
            env *= 0.6 + 0.4 * math.sin(2 * math.pi * am * t)
        v = sum(a * (math.sin(m * ph1) + math.sin(m * ph2)) * 0.5 for m, a in partials)
        out.append(amp * env * v)
    return out


def mallet(freq, dur=0.9, amp=0.6, decay=0.35):
    """A soft marimba-ish strike: the fundamental rings, the overtones that
    make it a mallet die fast, so the attack is round instead of a click."""
    n = int(SR * dur)
    out = []
    for i in range(n):
        t = i / SR
        env = min(1.0, t / 0.004) * min(1.0, (dur - t) / 0.03)
        v = (math.sin(2 * math.pi * freq * t) * math.exp(-t / decay)
             + 0.28 * math.sin(2 * math.pi * freq * 3.98 * t) * math.exp(-t / (decay / 6))
             + 0.07 * math.sin(2 * math.pi * freq * 9.9 * t) * math.exp(-t / (decay / 14))
             + 0.12 * math.sin(2 * math.pi * freq * 2 * t) * math.exp(-t / (decay / 2)))
        out.append(amp * env * v)
    return out


def thud(dur=0.12, amp=0.9):
    n = int(SR * dur)
    out = []
    ph = 0.0
    for i in range(n):
        t = i / SR
        f = 160 * math.exp(-t * 25) + 55
        ph += 2 * math.pi * f / SR
        env = math.exp(-t * 28)
        out.append(amp * env * (math.sin(ph) + 0.3 * (random.random() * 2 - 1) * math.exp(-t * 80)))
    return out


def silence(dur):
    return [0.0] * int(SR * dur)


def seq(*parts):
    out = []
    for p in parts:
        out.extend(p)
    return out


def overlay(base, part, at):
    out = list(base)
    start = int(SR * at)
    need = start + len(part) - len(out)
    if need > 0:
        out.extend([0.0] * need)
    for i, v in enumerate(part):
        out[start + i] += v
    return out


def notes(freqs, dur, gap=0.0, **kw):
    return seq(*[seq(tone(f, dur, **kw), silence(gap)) for f in freqs])


def strikes(freqs, step, ring=0.9, **kw):
    """Mallet notes [step] apart, each left to ring under the next."""
    out = []
    for k, f in enumerate(freqs):
        out = overlay(out, mallet(f, ring, **kw), k * step)
    return out


def lowpass(samples, cutoff):
    a = math.exp(-2 * math.pi * cutoff / SR)
    y = 0.0
    out = []
    for v in samples:
        y = (1 - a) * v + a * y
        out.append(y)
    return out


def room(samples, mix=0.16, tail=0.6):
    """A small room: four feedback combs and an allpass (Schroeder), enough
    for a sound to sit somewhere instead of in the speaker cone."""
    out = list(samples) + [0.0] * int(SR * tail)
    wet = [0.0] * len(out)
    for ms, g in [(29.7, 0.74), (37.1, 0.72), (41.1, 0.7), (43.7, 0.68)]:
        d = int(SR * ms / 1000)
        buf = [0.0] * d
        k = 0
        for i, v in enumerate(out):
            y = buf[k]
            buf[k] = v + y * g
            k = (k + 1) % d
            wet[i] += y * 0.25
    d = int(SR * 0.005)
    buf = [0.0] * d
    k = 0
    for i, v in enumerate(wet):
        b = buf[k]
        y = -0.5 * v + b
        buf[k] = v + 0.5 * y
        k = (k + 1) % d
        wet[i] = y
    mixed = [dry * (1 - mix) + w * mix for dry, w in zip(out, wet)]
    # trim the silent end of the tail
    end = len(mixed)
    peak = max(abs(v) for v in mixed) or 1.0
    while end > len(samples) and abs(mixed[end - 1]) < peak * 0.002:
        end -= 1
    return mixed[:end]


def warm(samples, cutoff=3200, mix=0.16):
    return room(lowpass(samples, cutoff), mix=mix)


def write(name, samples, peak=0.9):
    m = max(abs(v) for v in samples) or 1.0
    data = b"".join(struct.pack("<h", int(max(-1, min(1, v / m * peak)) * 32767)) for v in samples)
    with wave.open(os.path.join("assets", "sounds", name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data)


G4, A4, B4, C5, D5, E5, F5, G5, A5, C6 = 392.0, 440.0, 493.88, 523.25, 587.33, 659.25, 698.46, 783.99, 880.0, 1046.5

random.seed(1)
SOUNDS = {
    # name: (description, samples)
    "doorbell": ("ding-dong", warm(overlay(tone(E5, 1.6, partials=BELL, attack=0.006, decay=0.55), tone(C5, 1.9, partials=BELL, attack=0.006, decay=0.75), 0.45), 3600, 0.2)),
    "chime": ("one bell", warm(tone(G5, 2.0, partials=BELL, attack=0.006, decay=0.9), 3600, 0.2)),
    "notify": ("two soft notes, a plain notification", warm(strikes([E5, A5], 0.14, ring=0.9), 2800)),
    "pop": ("a click, for a button", lowpass(mallet(880, 0.08, decay=0.03), 3000)),
    "alert": ("three beeps", warm(notes([880] * 3, 0.13, gap=0.09, partials=REED, attack=0.008, amp=0.6), 3800, 0.1)),
    "warning": ("two falling tones, twice: a door left open, a leak", warm(seq(notes([660, 440], 0.28, gap=0.04, partials=REED), silence(0.3), notes([660, 440], 0.28, gap=0.04, partials=REED)), 3400, 0.1)),
    "alarm": ("a siren, three seconds: smoke, intrusion", lowpass(seq(*[tone(f, 0.25, partials=REED, attack=0.02) for f in [740, 990] * 6]), 4200)),
    "armed": ("three rising notes", warm(strikes([C5, E5, G5], 0.12, ring=0.6))),
    "disarmed": ("three falling notes", warm(strikes([G5, E5, C5], 0.12, ring=0.6))),
    "success": ("a rising arpeggio: something completed", warm(overlay(strikes([C5, E5, G5], 0.1, ring=0.5), tone(C6, 1.0, partials=BELL, attack=0.006, decay=0.4, amp=0.45), 0.3), 3600, 0.2)),
    "error": ("two soft falling notes: something failed", warm(strikes([E5, 554.37], 0.17, ring=0.7, decay=0.28), 2800)),
    "knock": ("three knocks on wood", room(seq(thud(), silence(0.16), thud(), silence(0.16), thud(), silence(0.3)), mix=0.12)),
    "ring": ("a phone ringing", warm(seq(*[seq(strikes([E5, G5, E5, G5, E5, G5], 0.07, ring=0.25), silence(0.25)) for _ in range(2)], silence(0.5), *[seq(strikes([E5, G5, E5, G5, E5, G5], 0.07, ring=0.25), silence(0.25)) for _ in range(2)]), 3600, 0.1)),
    "timer": ("a kitchen timer", warm(seq(tone(1250, 1.0, partials=BELL, am=14, attack=0.01), silence(0.25), tone(1250, 1.0, partials=BELL, am=14, attack=0.01)), 3600, 0.1)),
    "laundry": ("a little tune: the washer is done", warm(seq(strikes([C5, E5, G5, E5], 0.17, ring=0.4), tone(C6, 1.0, partials=BELL, attack=0.006, decay=0.4, amp=0.5)), 3600, 0.2)),
    "door_open": ("a short slide up", warm(tone(420, 0.18, glide=660, attack=0.02), 3000, 0.1)),
    "door_close": ("a short slide down", warm(tone(660, 0.18, glide=420, attack=0.02), 3000, 0.1)),
    "battery": ("two quiet low notes", warm(strikes([A4, A4], 0.2, ring=0.4, decay=0.15), 2600, 0.1)),
    "morning": ("a gentle rising phrase", warm(overlay(strikes([C5, D5, E5], 0.3, ring=0.8), overlay(tone(G5, 1.4, decay=0.6, attack=0.04), tone(C6, 1.4, decay=0.6, amp=0.35, attack=0.04), 0.0), 0.9), 3400, 0.22)),
    "goodnight": ("a slow falling phrase, quiet", warm(strikes([G5, E5, C5], 0.55, ring=1.2, decay=0.5), 2600, 0.24)),
    # the voice assistant's own: short, friendly, out of the way of speech
    "listen": ("a warm rising pling: listening", warm(strikes([D5, A5], 0.09, ring=0.55, decay=0.22), 3600, 0.18)),
    "heard": ("one soft low note: got it", warm(mallet(G4, 0.45, amp=0.5, decay=0.15), 2600, 0.14)),
    "oops": ("a gentle falling pair: that did not work", warm(strikes([D5, A4], 0.16, ring=0.6, decay=0.25), 2600, 0.16)),
}

QUIET = ("battery", "goodnight", "pop", "heard")

if __name__ == "__main__":
    os.makedirs(os.path.join("assets", "sounds"), exist_ok=True)
    for name, (desc, samples) in SOUNDS.items():
        write(name, samples, peak=0.6 if name in QUIET else 0.9)
        print(f"{name:11} {len(samples)/SR:4.1f}s  {desc}")
    # the Dart list and the README table are generated from the same dict
    with open(os.path.join("lib", "audio", "sounds.dart"), "w", newline="\n") as f:
        f.write("// Generated by tool/sounds.py - edit that, not this.\n\n")
        f.write("/// The built-in sounds, `sound:<name>` in an announcement.\n")
        f.write("const Map<String, String> kSounds = {\n")
        for name, (desc, _) in SOUNDS.items():
            f.write(f"  '{name}': '{desc}',\n")
        f.write("};\n")
