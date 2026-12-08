"""Reference forward kinematics for the parkour stick figure.

Reads tools/poses.json (exported from tools/preview.html) and turns each
frame's joint angles into joint positions. This is the same maths as
solve() in preview.html, and it is the starting point for exporting
endpoint byte tables for the Apple IIe.

Units: "square units" where 1 unit = 1 screen row. The preview converts x
to double hi-res pixels with x_dhr = x * XS, XS = 1 / PIXEL_ASPECT ~ 2.19.

Angle convention: 0 = straight down, positive = toward the direction he
faces (+x). Limb angles are absolute (world) angles, not relative to the
parent bone. Torso direction is 180 - lean.

Usage:
    python3 tools/skeleton.py              # summary of every animation
    python3 tools/skeleton.py run 0        # joint positions for one frame
"""
import json
import math
import sys
from pathlib import Path

PIXEL_ASPECT = (4 / 560) / (3 / 192)  # DHR pixel width / height ~ 0.457
XS = 1 / PIXEL_ASPECT                 # stretch x by ~2.19 to look right in DHR

DATA = json.loads((Path(__file__).parent / "poses.json").read_text())
B = DATA["bones"]
LIMBS = ("thigh", "shin", "uarm", "farm")
BONES = [("hip", "shoulder"), ("shoulder", "neck")] + [
    pair for s in ("n", "f") for pair in (
        ("hip", s + "_knee"), (s + "_knee", s + "_foot"),
        ("shoulder", s + "_elbow"), (s + "_elbow", s + "_hand"))
]


def step(x, y, angle, length):
    a = math.radians(angle)
    return x + math.sin(a) * length, y + math.cos(a) * length


def solve(p, S=40):
    """Joint positions for pose p, placed exactly as the preview places them."""
    p = dict(p)
    if p.get("face", 1) < 0:  # facing left: negate lean and every limb angle
        p["lean"] = -p["lean"]
        for s in ("n_", "f_"):
            for k in LIMBS:
                p[s + k] = -p[s + k]
    arm = p.get("arm", 1)
    hx, hy = S / 2, S / 2 + p.get("hip_y", 0)
    j = {"hip": (hx, hy)}
    j["shoulder"] = step(hx, hy, 180 - p["lean"], B["torso"])
    j["neck"] = step(*j["shoulder"], 180 - p["lean"], B["neck"] * p.get("neckK", 1))
    j["head"] = step(*j["neck"], 180 - p["lean"], B["headR"])
    for s in ("n", "f"):
        j[s + "_knee"] = step(hx, hy, p[s + "_thigh"], B["thigh"])
        j[s + "_foot"] = step(*j[s + "_knee"], p[s + "_shin"], B["shin"] * p.get(s + "_shinK", 1))
        j[s + "_elbow"] = step(*j["shoulder"], p[s + "_uarm"], B["uarm"] * arm)
        j[s + "_hand"] = step(*j[s + "_elbow"], p[s + "_farm"], B["farm"] * arm)

    # Placement: pin a joint (anchor), or rest the lowest foot / lowest point on the floor.
    dx = p.get("dx", 0)
    if p.get("anchor"):
        ax, ay = j[p["anchor"]]
        dx, dy = p["ax"] - ax, p["ay"] - ay
    else:
        ground = p.get("floor", S / 2 + B["thigh"] + B["shin"])
        if p.get("lowest"):
            low = max(v[1] + (1.8 if k == "head" else 0) for k, v in j.items())
        else:
            low = max(j["n_foot"][1], j["f_foot"][1])
        dy = ground - low - p.get("air", 0)
    if "cx" in p:  # centre the whole body horizontally (used by the roll)
        dx = p["cx"] - sum(v[0] for v in j.values()) / len(j)
    return {k: (x + dx, y + dy) for k, (x, y) in j.items()}


def to_dhr(pt):
    """Square units -> DHR pixel coords, with x=20 at the preview's centre column 44."""
    return ((pt[0] - 20) * XS + 44, pt[1])


if __name__ == "__main__":
    anims = DATA["animations"]
    if len(sys.argv) == 3:
        f = anims[sys.argv[1]]["frames"][int(sys.argv[2])]
        print(f["name"])
        for k, v in solve(f).items():
            dx, dy = to_dhr(v)
            print(f"  {k:9s} units ({v[0]:6.2f},{v[1]:6.2f})  dhr ({dx:6.1f},{dy:5.1f})")
    else:
        total = 0
        for name, a in anims.items():
            n = len(a["frames"])
            total += n
            print(f"{name:8s} {n:2d} frames: " + ", ".join(f["name"] for f in a["frames"]))
        print(f"total {total} frames")
