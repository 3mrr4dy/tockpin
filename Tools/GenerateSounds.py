#!/usr/bin/env python3
"""Create Tockpin's original pack using synthesis only; no recorded inputs."""
from array import array
from math import exp, pi, sin
from pathlib import Path
import random, sys, wave

RATE = 32000
TAU = 2 * pi
root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)

def wave_file(name, seconds, signal, channels=1, loop=False):
    count = int(seconds * RATE)
    samples = array('h')
    for i in range(count):
        t = i / RATE
        envelope = min(1., t / .006, ((count - 1 - i) / RATE) / .006) if loop else 1.
        frame = signal(t)
        if channels == 1:
            frame = (frame,)
        for value in frame:
            samples.append(round(max(-1, min(1, value * envelope)) * 32767))
    if sys.byteorder != 'little':
        samples.byteswap()
    with wave.open(str(root / (name + '.wav')), 'wb') as f:
        f.setnchannels(channels)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(samples.tobytes())

def tone(t, hz, amp, decay, attack=.004):
    if t < 0:
        return 0.
    return amp * min(1, t / attack) * exp(-t / decay) * (sin(TAU * hz * t) + .12 * sin(TAU * hz * 2 * t))

rng = random.Random(16223)
def detent(t):
    return (tone(t, 671, .24, .010, .0008) + tone(t, 1186, .12, .005, .0005)
            + (rng.random() - .5) * .12 * min(1, t / .0008) * exp(-t / .0027))

wave_file('detent', .070, detent)
wave_file('release', .24, lambda t: tone(t, 491, .19, .035) + tone(t, 761, .07, .018))
wave_file('reminder', 1.1, lambda t: sum(tone(t-d, f, .22, .16) for d,f in [(0,523.25),(.17,659.25),(.35,783.99)]))
wave_file('notification', 1.25, lambda t: sum(tone(t-d, f, .20, .21) for d,f in [(0,440),(.26,587.33),(.54,880)]))
wave_file('task', .75, lambda t: sum(tone(t-d, f, .19, .12) for d,f in [(0,392),(.095,523.25),(.19,659.25),(.29,783.99)]))
wave_file('focus-binaural', 8, lambda t: (.22*sin(TAU*164*t)+.05*sin(TAU*328*t),.22*sin(TAU*171*t)+.05*sin(TAU*342*t)), channels=2, loop=True)
wave_file('focus-heartbeat', 8, lambda t: tone(t%1, 71, .29, .077, .018)+tone(t%1-.16, 55, .20, .063, .015), loop=True)
wave_file('focus-ticking', 8, lambda t: tone(t%1, 890, .17, .015, .001)+tone(t%1, 481, .09, .022, .002), loop=True)
def relax(t):
    return sum((.075+.028*sin(TAU*(n+1)*t/16+phase))*sin(TAU*f*t+phase)
               for n,(f,phase) in enumerate([(110,0),(165,1.2),(220,2.1),(275,.5),(330,2.9)]))
wave_file('focus-relax', 16, relax, loop=True)
