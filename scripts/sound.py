import math, struct, sys, wave
from pathlib import Path

path = Path(sys.argv[1])
path.parent.mkdir(parents=True, exist_ok=True)
rate = 22050
with wave.open(str(path), "wb") as out:
    out.setparams((1, 2, rate, 0, "NONE", "not compressed"))
    samples = bytearray()
    for i in range(int(rate * .45)):
        t = i / rate
        tone = 0
        for start, hz in [(0, 660), (.11, 880)]:
            x = t - start
            if 0 <= x < .28:
                tone += 2400 * math.sin(math.pi*x/.28)**2 * math.sin(2*math.pi*hz*x)
        samples.extend(struct.pack("<h", round(tone)))
    out.writeframes(samples)
