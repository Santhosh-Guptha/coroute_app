"""Original procedural track (numpy only). 110 BPM, A minor, kick/clap/hats/bass/pad/arp + whooshes at cuts.
usage: python audio.py <cuts.txt> <out.wav>
"""
import sys, wave
import numpy as np

SR = 48000; BPM = 110; BEAT = 60 / BPM
rng = np.random.default_rng(7)

lines = open(sys.argv[1]).read().split()
TOTAL = float(lines[0]); CUTS = [float(x) for x in lines[1:]]
END_START = CUTS[-1]
N = int((TOTAL + 0.05) * SR)
L = np.zeros(N); R = np.zeros(N)

def add(buf, sig, t, gain=1.0):
    i = int(t * SR)
    if i >= N: return
    j = min(N, i + len(sig)); buf[i:j] += sig[:j - i] * gain

def addst(sig, t, g=1.0, pan=0.0):
    add(L, sig, t, g * (1 - max(0, pan))); add(R, sig, t, g * (1 + min(0, pan)))

def env(n, a, d):
    e = np.ones(n); ai = int(a * SR)
    if ai: e[:ai] = np.linspace(0, 1, ai)
    e[ai:] = np.exp(-np.arange(n - ai) / (d * SR))
    return e

def lowpass(x, cutoff):
    """FFT brick-ish lowpass with soft rolloff"""
    X = np.fft.rfft(x); f = np.fft.rfftfreq(len(x), 1 / SR)
    X *= 1 / (1 + (f / cutoff) ** 4)
    return np.fft.irfft(X, len(x))

def highpass(x, cutoff):
    X = np.fft.rfft(x); f = np.fft.rfftfreq(len(x), 1 / SR)
    X *= 1 / (1 + (cutoff / np.maximum(f, 1)) ** 4)
    return np.fft.irfft(X, len(x))

def note(m): return 440 * 2 ** ((m - 69) / 12)

# --- instruments
def kick():
    n = int(0.42 * SR); t = np.arange(n) / SR
    f = 46 + 90 * np.exp(-t / 0.035)
    ph = 2 * np.pi * np.cumsum(f) / SR
    return np.sin(ph) * np.exp(-t / 0.16) + 0.25 * np.sin(ph * 2) * np.exp(-t / 0.02)

def clap():
    n = int(0.25 * SR)
    x = highpass(rng.standard_normal(n), 900); x = lowpass(x, 5000)
    e = np.zeros(n)
    for k in range(3): e += env(n, 0.0005, 0.012) * (np.arange(n) >= int(k * 0.009 * SR))
    e = np.roll(e, 0) + env(n, 0.001, 0.08) * 0.8
    return x * e * 0.35

def hat(open_=False):
    n = int((0.18 if open_ else 0.05) * SR)
    x = highpass(rng.standard_normal(n), 7000)
    return x * env(n, 0.0005, 0.06 if open_ else 0.012) * 0.25

def bass(m, dur):
    n = int(dur * SR); t = np.arange(n) / SR; f = note(m)
    saw = 2 * ((t * f) % 1) - 1
    sub = np.sin(2 * np.pi * f * t)
    x = lowpass(0.5 * saw + 0.8 * sub, 420)
    e = env(n, 0.004, dur * 0.6); e[-int(0.01 * SR):] *= np.linspace(1, 0, int(0.01 * SR))
    return x * e

def pad(ms, dur):
    n = int(dur * SR); t = np.arange(n) / SR
    x = np.zeros(n)
    for m in ms:
        for dt in (-0.08, 0.08):
            f = note(m) * 2 ** (dt / 12)
            x += 2 * np.abs(2 * ((t * f) % 1) - 1) - 1  # triangle
    x = lowpass(x / (len(ms) * 2), 1800)
    a = int(0.25 * SR); r = int(0.3 * SR)
    e = np.ones(n); e[:a] = np.linspace(0, 1, a); e[-r:] = np.linspace(1, 0, r)
    return x * e

def pluck(m, dur=0.22):
    n = int(dur * SR); t = np.arange(n) / SR; f = note(m)
    x = (2 * ((t * f) % 1) - 1) * 0.6 + np.sin(2 * np.pi * f * t)
    return lowpass(x, 2600) * env(n, 0.002, 0.07)

def whoosh(dur=0.7, rising=True):
    n = int(dur * SR)
    x = rng.standard_normal(n)
    # sweep: blend of lowpassed versions
    lo = lowpass(x, 600); mid = lowpass(x, 2200); hi = highpass(lowpass(x, 7000), 1500)
    p = np.linspace(0, 1, n)
    y = lo * (1 - p) + mid * np.sin(np.pi * p) + hi * p if rising else lo * p + mid * np.sin(np.pi * p) + hi * (1 - p)
    e = np.sin(np.pi * p) ** 2
    return y * e * 0.22

# --- arrangement: Am - F - C - G (one chord per bar)
prog = [(57, [57, 60, 64]), (53, [53, 57, 60]), (48, [48, 52, 55]), (55, [55, 59, 62])]
bar = 4 * BEAT
K, C, H, Ho = kick(), clap(), hat(), hat(True)
nbars = int(TOTAL / bar) + 2
arp_pat = [0, 2, 1, 2, 0, 2, 1, 3]
for b in range(nbars):
    t0 = b * bar
    if t0 > TOTAL: break
    root, chord = prog[b % 4]
    intro = t0 < 2 * BEAT * 1.0 and False
    full = t0 >= CUTS[0] - 0.01 or b >= 1
    addst(pad([m + 12 for m in chord], bar + 0.3), t0, 0.16)
    for k in range(4):
        tb = t0 + k * BEAT
        addst(K, tb, 0.9 if full or k % 2 == 0 else 0.6)
        if k in (1, 3) and b >= 1: addst(C, tb, 0.8)
        addst(H, tb + BEAT / 2, 0.7, pan=0.3)
        if b >= 1: addst(H, tb + BEAT * 0.75, 0.35, pan=-0.3)
        # bass: 8ths, root with octave pop
        for e8 in range(2):
            m = root - 12 + (12 if (k == 3 and e8 == 1) else 0)
            addst(bass(m, BEAT / 2 * 0.9), tb + e8 * BEAT / 2, 0.55)
    if b % 2 == 1: addst(Ho, t0 + 3.5 * BEAT, 0.5, pan=0.2)
    # arp from bar 2
    if b >= 2:
        notes = chord + [chord[0] + 12]
        for s in range(8):
            addst(pluck(notes[arp_pat[s]] + 12), t0 + s * BEAT / 2, 0.14, pan=(-0.35 if s % 2 else 0.35))

# whooshes on cuts
for i, ct in enumerate(CUTS):
    w = whoosh(0.62, rising=(i % 2 == 0))
    addst(w, ct - 0.33, 1.0, pan=(0.25 if i % 2 else -0.25))
# end card: a soft rising swell into it, then a sustained chord
addst(whoosh(1.0, True), END_START - 0.8, 0.9)

mix = np.stack([L, R], 1)
# master: gentle sidechain-ish duck on beats
t = np.arange(N) / SR
duck = 1 - 0.18 * np.exp(-((t % BEAT) / 0.09))
mix *= duck[:, None]
# fade in 0.15 s, fade out last 1.6 s
fi = int(0.15 * SR); mix[:fi] *= np.linspace(0, 1, fi)[:, None]
fo = int(1.6 * SR); mix[-fo:] *= np.linspace(1, 0, fo)[:, None] ** 1.5
mix = np.tanh(mix * 1.1)
mix /= np.max(np.abs(mix)) / 0.89
pcm = (mix * 32767).astype(np.int16)
with wave.open(sys.argv[2], "wb") as wf:
    wf.setnchannels(2); wf.setsampwidth(2); wf.setframerate(SR); wf.writeframes(pcm.tobytes())
print("wav", sys.argv[2], N / SR)
