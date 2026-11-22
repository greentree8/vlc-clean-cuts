"""Generate test media: a 60 s tone WAV, a matching .srt, and print its OpenSubtitles hash."""
import math, os, struct, sys, wave

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
wav = os.path.join(out, "Test.Show.S01E02.wav")
with wave.open(wav, "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000)
    w.writeframes(b"".join(struct.pack("<h", int(3000 * math.sin(i * 0.3))) for i in range(8000 * 60)))

def ts(t):
    ms = int(round(t * 1000))
    return "%02d:%02d:%02d,%03d" % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000)

lines = []
for i in range(1, 29):
    start = i * 2.0
    text = "What the hell is this shit?" if start == 40 else "Line number %d" % i
    lines.append("%d\n%s --> %s\n%s\n" % (i, ts(start), ts(start + 1.5), text))
with open(os.path.join(out, "Test.Show.S01E02.srt"), "w") as f:
    f.write("\n".join(lines))

size = os.path.getsize(wav)
h = size
with open(wav, "rb") as f:
    for pos in (0, size - 65536):
        f.seek(pos)
        data = f.read(65536)
        for (q,) in struct.iter_unpack("<Q", data):
            h = (h + q) & 0xFFFFFFFFFFFFFFFF
print("%016x" % h)
