"""Write the runner's animation frames as ca65 byte tables.

Uses the reference kinematics in skeleton.py. Each frame is one 32 byte
record (offsets are the FRAME_* constants written to the output):

    0  joint x offsets, signed DHR pixels from the root   (JOINT_COUNT bytes)
   11  joint y offsets, signed rows from the root         (JOINT_COUNT bytes)
   22  dx, dy to the next frame, signed 12.4              (2 bytes each)
   26  duration in ticks
   27  bounding box: left, right, top, bottom offsets     (inclusive)
   31  flags (FLAG_*)

The root is the point the game moves around: x at the hip; y on the floor
the pose stands on (pinned poses: where the feet would be standing straight).

dx/dy: when a hand or foot stays put between two frames, the step is the
difference of its ROUNDED offsets, so it doesn't slide even by a pixel.

Usage (from build.bat):
    python3 exportPoses.py > poseData.asm
"""
import math

from skeleton import B, DATA, XS, solve

# The neck joint isn't exported: the neck line runs from shoulder to head centre
JOINTS = ("hip", "shoulder", "head",
          "n_knee", "n_foot", "n_elbow", "n_hand",
          "f_knee", "f_foot", "f_elbow", "f_hand")
CONTACTS = ("n_foot", "f_foot", "n_hand", "f_hand")
DEFAULT_FLOOR = 30
LEG = B["thigh"] + B["shin"]
HEAD_HALF_WIDTH = 3     # head is 7 pixels wide...
HEAD_ABOVE = 1          # ...and 4 rows: 1 above the head joint, 2 below
HEAD_BELOW = 2
MAX_WIDTH = 71          # always fits in eraseBox's 6 bytes (14 pixels each)
FLAG_DITHER = 0x80      # far limbs dithered (side view)
FLAG_EXIT = 0x40        # can be interrupted (not set on any frame yet)


def rnd(v):
    """Round half up, like Math.round in preview.html."""
    return math.floor(v + 0.5)


def add_travel(anim):
    """Work out trav and stride for a cycle on foot, like computeTravel in
    preview.html: the planted foot stays put, other steps are the average.
    (poses.json has them for the run but not the walk.)"""
    frames = anim["frames"]
    joints = [solve(f) for f in frames]

    def planted(k):
        if frames[k].get("air", 0) > 0:
            return None
        return "n_foot" if joints[k]["n_foot"][1] >= joints[k]["f_foot"][1] else "f_foot"

    steps = []
    for k in range(len(frames)):
        m = (k + 1) % len(frames)
        foot = planted(k)
        steps.append(joints[k][foot][0] - joints[m][foot][0]
                     if foot and foot == planted(m) else None)
    known = [d for d in steps if d is not None]
    average = sum(known) / len(known)
    t = 0
    for f, d in zip(frames, steps):
        f["trav"] = t
        t += average if d is None else d
    anim["stride"] = t


for _anim in DATA["animations"].values():
    if _anim.get("travel") == "feet" and "stride" not in _anim:
        add_travel(_anim)


def bake(anim, frame):
    """World root and joint positions (square units), and rounded offsets."""
    joints = solve(frame)
    trav = frame.get("trav", 0)
    tx, ty = (0, trav) if anim.get("travel") == "up" else (trav, 0)
    root_x = joints["hip"][0]
    if frame.get("anchor"):
        root_y = joints["hip"][1] + LEG
    else:
        root_y = frame.get("floor", DEFAULT_FLOOR)
    offsets = {}
    for name in JOINTS:
        x, y = joints[name]
        oy = y - root_y
        # The head is 4 rows, so its centre is between two rows: round down
        offsets[name] = (rnd((x - root_x) * XS),
                         math.floor(oy) if name == "head" else rnd(oy))
    world = {k: (x + tx, y + ty) for k, (x, y) in joints.items()}
    return (root_x + tx, root_y + ty), world, offsets


def motion(anim, baked):
    """Root motion from each frame to the next, in 1/16 pixels."""
    stride = anim.get("stride")
    sx, sy = (0, stride or 0) if anim.get("travel") == "up" else (stride or 0, 0)

    def exact(root):
        return rnd(root[0] * XS * 16), rnd(root[1] * 16)

    steps = []
    pos = exact(baked[0][0])
    for i, (_, world, offs) in enumerate(baked):
        if i < len(baked) - 1:
            root, next_world, next_offs = baked[i + 1]
        elif stride is None:
            steps.append((0, 0))    # one-shot move: nothing to step to
            break
        else:                       # loop: the first frame again, a stride on
            (x, y), next_world, next_offs = baked[0]
            root = x + sx, y + sy
            next_world = {k: (a + sx, b + sy) for k, (a, b) in next_world.items()}
        for c in CONTACTS:
            if all(abs(next_world[c][a] - world[c][a]) < 1e-6 for a in (0, 1)):
                new = tuple(pos[a] + (offs[c][a] - next_offs[c][a]) * 16 for a in (0, 1))
                break
        else:
            new = exact(root)       # back on track, so rounding can't add up
        steps.append((new[0] - pos[0], new[1] - pos[1]))
        pos = new
    return steps


def bounds(offs):
    hx, hy = offs["head"]
    xs = [x for x, _ in offs.values()] + [hx - HEAD_HALF_WIDTH, hx + HEAD_HALF_WIDTH]
    ys = [y for _, y in offs.values()] + [hy - HEAD_ABOVE, hy + HEAD_BELOW]
    if max(xs) - min(xs) + 1 > MAX_WIDTH:
        raise ValueError(f"pose is {max(xs) - min(xs) + 1} pixels wide")
    return min(xs), max(xs), min(ys), max(ys)


def signed_byte(v, what):
    if not -128 <= v <= 127:
        raise ValueError(f"{what}: {v} doesn't fit in a signed byte")
    return v & 0xFF


def record(name, anim, baked, i):
    frame = anim["frames"][i]
    offs = baked[i][2]
    where = f"{name} frame {i}"
    out = [signed_byte(offs[j][0], where) for j in JOINTS]
    out += [signed_byte(offs[j][1], where) for j in JOINTS]
    for v in motion(anim, baked)[i]:
        out += [v & 0xFF, (v >> 8) & 0xFF]
    out.append(frame.get("hold", 1))
    out += [signed_byte(v, where) for v in bounds(offs)]
    out.append(0 if frame.get("front") else FLAG_DITHER)
    return out


def main():
    n = len(JOINTS)
    print("; Generated by tools/exportPoses.py from tools/poses.json: don't edit\n")
    print(f"JOINT_COUNT     = {n}")
    for i, j in enumerate(JOINTS):
        print(f"JOINT_{j.upper():10s}= {i}")
    print()
    layout = [("X", 0), ("Y", n), ("DX", 2 * n), ("DY", 2 * n + 2), ("HOLD", 2 * n + 4),
              ("LEFT", 2 * n + 5), ("RIGHT", 2 * n + 6), ("TOP", 2 * n + 7),
              ("BOTTOM", 2 * n + 8), ("FLAGS", 2 * n + 9), ("SIZE", 2 * n + 10)]
    for field, offset in layout:
        print(f"FRAME_{field:10s}= {offset}")
    print(f"\nFLAG_DITHER     = ${FLAG_DITHER:02X}")
    print(f"FLAG_EXIT       = ${FLAG_EXIT:02X}")
    for name, anim in DATA["animations"].items():
        baked = [bake(anim, f) for f in anim["frames"]]
        print(f"\n{name.upper()}_FRAMES = {len(baked)}")
        print(f"{name}Frames:")
        for i, f in enumerate(anim["frames"]):
            r = record(name, anim, baked, i)
            assert len(r) == 2 * n + 10
            print(f"    ; {i}: {f['name']}")
            for part in (r[:n], r[n:2 * n], r[2 * n:]):
                print("    .byte   " + ",".join(f"${b:02X}" for b in part))

    # One entry per move. moveLoops: $80 = travelling loop, 0 = one-shot
    moves = DATA["animations"]
    print(f"\nMOVE_COUNT = {len(moves)}")
    for i, name in enumerate(moves):
        print(f"MOVE_{name.upper():8s}= {i}")
    for label, value in (("moveLo", lambda n, a: f"<{n}Frames"),
                         ("moveHi", lambda n, a: f">{n}Frames"),
                         ("moveFrames", lambda n, a: f"{n.upper()}_FRAMES"),
                         ("moveLoops", lambda n, a: "$80" if "stride" in a else "0")):
        print(f"{label}:")
        for name, anim in moves.items():
            print(f"    .byte   {value(name, anim)}")


if __name__ == "__main__":
    main()
