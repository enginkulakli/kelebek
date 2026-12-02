"""Generate short original notification sounds, with matched RMS and peak headroom."""
import math
import random
import struct
import sys
import wave
from pathlib import Path

directory = Path(sys.argv[1]).parent
directory.mkdir(parents=True, exist_ok=True)
rate = 22050
for name in ("kelebek", "kanat", "ruzgar", "zil"):
    samples = []
    rng = random.Random(33)
    noise = 0
    for i in range(round(rate * .48)):
        t = i / rate
        if name in ("kanat", "ruzgar"):
            noise = .86 * noise + .14 * rng.uniform(-1, 1)
            pulse = (.25 + .75 * math.sin(2*math.pi*5*t)**2) if name=="kanat" else 1
            value = noise * pulse * math.sin(math.pi*t/.48)**2
        else:
            tones = [(0,660),(.11,880)] if name=="kelebek" else [(0,784),(.09,1175)]
            value = sum(math.sin(math.pi*(t-start)/.31)**2 * math.sin(2*math.pi*hz*(t-start))
                        for start,hz in tones if 0<t-start<.31)
        samples.append(value)
    gain = min(.83/max(map(abs,samples)), .16/math.sqrt(sum(x*x for x in samples)/len(samples)))
    with wave.open(str(directory/(name+".wav")), "wb") as out:
        out.setparams((1,2,rate,0,"NONE","not compressed"))
        out.writeframes(b"".join(struct.pack("<h",round(v*gain*32767)) for v in samples))
