"""Check the playback log written by cc_play_probe.lua against the test filter."""
import glob, os, sys

log, data = sys.argv[1], sys.argv[2]
rows = []
for line in open(log):
    t, m, alive = line.split()
    rows.append((float(t), m == "1", alive == "1"))

def check(name, cond, info=""):
    print(("PASS " if cond else "FAIL ") + "playback: " + name + (f" — {info}" if info else ""))

check("background script running", any(a for _, _, a in rows))
inside = [t for t, _, _ in rows if 10.4 < t < 19.8]
check("skipped 10–20s", not inside, f"{len(inside)} samples inside, e.g. {inside[:3]}")
check("reached past the skip", any(t > 20 for t, _, _ in rows))
check("muted during 25–28s", all(m for t, m, _ in rows if 25.2 < t < 27.8) and any(25.2 < t < 27.8 for t, _, _ in rows))
check("not muted 21–24.5s", not any(m for t, m, _ in rows if 21 < t < 24.5))
check("unmuted after 28s", not any(m for t, m, _ in rows if 28.6 < t < 39))
check("swear word muted from subtitles (~40s)", any(m for t, m, _ in rows if 40 < t < 42))
subs = glob.glob(os.path.join(data, "subs", "*.clean.srt"))
check("masked subtitles written", subs and "this ****?" in open(subs[0]).read(), subs)
