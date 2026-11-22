#!/usr/bin/env python3
"""Validate every filter in filters/ and (re)build index.json.

  python3 tools/build_index.py           # validate + write index.json
  python3 tools/build_index.py --check   # validate only (used for pull requests)
"""
import json, os, sys
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ACTIONS = {"skip", "mute"}
CATEGORIES = {"language", "sexual", "nudity", "violence", "drugs", "other"}


def validate(path, f):
    errs = []
    if f.get("format") != "cleancuts":
        errs.append('"format" must be "cleancuts"')
    if not isinstance(f.get("title"), str) or not f["title"].strip():
        errs.append('"title" is required')
    if "local" in f:
        errs.append('remove the "local" section (it is per-viewer; use "Export to share")')
    events = f.get("events")
    if not isinstance(events, list) or not events:
        errs.append('"events" must be a non-empty list')
        events = []
    for i, e in enumerate(events):
        where = f"events[{i}]"
        if e.get("action") not in ACTIONS:
            errs.append(f'{where}: action must be one of {sorted(ACTIONS)}')
        if e.get("category", "other") not in CATEGORIES:
            errs.append(f'{where}: category must be one of {sorted(CATEGORIES)}')
        s, t = e.get("start"), e.get("end")
        if not isinstance(s, (int, float)) or not isinstance(t, (int, float)) or s < 0 or t <= s:
            errs.append(f"{where}: needs numeric start < end")
    cues = (f.get("sync") or {}).get("cues")
    if cues is not None and not all(isinstance(c, (int, float)) for c in cues):
        errs.append('"sync.cues" must be a list of numbers')
    return errs


def main():
    check_only = "--check" in sys.argv
    entries, problems = [], 0
    for dirpath, _, files in os.walk(os.path.join(ROOT, "filters")):
        for name in sorted(files):
            if not name.endswith(".json"):
                continue
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
            try:
                f = json.load(open(full, encoding="utf-8"))
            except Exception as ex:
                print(f"{rel}: invalid JSON: {ex}")
                problems += 1
                continue
            errs = validate(rel, f)
            for e in errs:
                print(f"{rel}: {e}")
            problems += len(errs)
            if errs:
                continue
            ev = f["events"]
            media = f.get("media") or {}
            entries.append({
                "path": rel,
                "title": f["title"].strip(),
                "season": f.get("season"),
                "episode": f.get("episode"),
                "year": f.get("year"),
                "author": f.get("author") or "",
                "duration": media.get("duration"),
                "oshash": media.get("oshash"),
                "skips": sum(1 for e in ev if e["action"] == "skip"),
                "mutes": sum(1 for e in ev if e["action"] == "mute"),
                "categories": sorted({e.get("category", "other") for e in ev}),
                "auto_align": bool((f.get("sync") or {}).get("cues")),
            })
    entries.sort(key=lambda e: (e["title"].lower(), e["season"] or 0, e["episode"] or 0, e["path"]))
    print(f"{len(entries)} valid filter(s), {problems} problem(s).")
    if problems:
        sys.exit(1)
    if not check_only:
        index = {"generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "filters": entries}
        old = None
        try:
            old = json.load(open(os.path.join(ROOT, "index.json")))
        except Exception:
            pass
        if old and old.get("filters") == entries:
            print("index.json already up to date.")
            return
        with open(os.path.join(ROOT, "index.json"), "w", encoding="utf-8") as out:
            json.dump(index, out, indent=1, ensure_ascii=False)
            out.write("\n")
        print("Wrote index.json")


if __name__ == "__main__":
    main()
