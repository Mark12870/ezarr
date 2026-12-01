#!/usr/bin/env python3
"""Merge overlapping SRT cues so players show them stacked instead of drawn over each other.

Fansubs converted from ASS often have several cues at the same time (dialogue + sign/note).
SRT players draw them all at the same place, on top of each other. This splits the timeline
at every cue boundary and emits one cue per interval with all active texts on separate lines.
Empty cues are dropped, the result is sorted and renumbered. Rewrites the file in place;
does nothing if there are no overlaps.

Bazarr runs it after every subtitle download (custom post-processing, see
subtitle-overlap.md). Files that aren't .srt are skipped.

Usage: srt_fix_overlap.py FILE.srt [FILE.srt ...]
"""
import re
import sys

TIME = re.compile(r"(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)")


def ms(h, m, s, f):
    return ((int(h) * 60 + int(m)) * 60 + int(s)) * 1000 + int(f.ljust(3, "0")[:3])


def fmt(t):
    h, t = divmod(t, 3600000)
    m, t = divmod(t, 60000)
    s, f = divmod(t, 1000)
    return f"{h:02}:{m:02}:{s:02},{f:03}"


def parse(text):
    cues = []
    for block in re.split(r"\n\s*\n", text.replace("\r", "").strip()):
        lines = block.split("\n")
        for i, line in enumerate(lines[:2]):
            m = TIME.search(line)
            if m:
                g = m.groups()
                body = "\n".join(x for x in lines[i + 1:] if x.strip())
                if body:
                    cues.append((ms(*g[:4]), ms(*g[4:]), body))
                break
    return cues


def merge(cues):
    order = {id(c): n for n, c in enumerate(sorted(cues, key=lambda c: c[0]))}
    points = sorted({t for c in cues for t in c[:2]})
    out = []
    for a, b in zip(points, points[1:]):
        active = [c for c in cues if c[0] <= a and c[1] >= b]
        if not active:
            continue
        active.sort(key=lambda c: order[id(c)])
        body = "\n".join(c[2] for c in active)
        if out and out[-1][1] == a and out[-1][2] == body:
            out[-1] = (out[-1][0], b, body)
        else:
            out.append((a, b, body))
    return out


def has_overlap(cues):
    s = sorted(cues)
    return any(y[0] < x[1] for x, y in zip(s, s[1:]))


for path in sys.argv[1:]:
    if not path.lower().endswith(".srt"):
        print(f"skipped (not .srt): {path}")
        continue
    with open(path, encoding="utf-8-sig", errors="replace") as f:
        cues = parse(f.read())
    if not cues or not has_overlap(cues):
        print(f"ok (no overlaps): {path}")
        continue
    merged = merge(cues)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n\n".join(f"{n}\n{fmt(a)} --> {fmt(b)}\n{t}" for n, (a, b, t) in enumerate(merged, 1)) + "\n")
    print(f"fixed: {len(cues)} cues -> {len(merged)} without overlaps: {path}")
