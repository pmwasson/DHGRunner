"""Write the runner's animation frames as ca65 byte tables.

Uses the reference kinematics in skeleton.py. Offsets are the POSE_* and
STEP_* constants written to the output.

Poses (27 bytes) are stored once, however many moves use them:

    0  joint x offsets, signed DHR pixels from the root   (JOINT_COUNT bytes)
   11  joint y offsets, signed rows from the root         (JOINT_COUNT bytes)
   22  bounding box: left, right, top, bottom offsets     (inclusive)
   26  flags (FLAG_*)

Each move is a list of steps (6 bytes):

    0  pose number, + STEP_SWAP to swap the near and far limbs
    1  dx, dy to the next step, signed 12.4               (2 bytes each)
    5  bits 0-3: duration in ticks
       bits 4-6: sound to start, SND_* ("sound" in the pose data, 0 = none)
       bit 7:    STEP_EXIT, it can be interrupted ("exit": true)

The root is the point the game moves around: x at the hip; y on the floor
the pose stands on. Pinned poses, and poses in the air ("free", or any "air"
in a one-shot move after its first frame, which starts from the floor), use
where the feet would be standing straight, so the body moves smoothly while
the legs tuck.

dx/dy: when a hand or foot stays put between two frames, the step is the
difference of its ROUNDED offsets, so it doesn't slide even by a pixel.

Usage (from build.bat):
    python3 exportPoses.py > poseData.asm
"""
import math

from skeleton import B, DATA, XS, solve

# The neck joint isn't exported: the neck line runs from shoulder to head center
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
FLAG_DITHER = 0x80      # pose: far limbs dithered (side view)
STEP_SWAP = 0x80        # step: pose with near and far limbs swapped
STEP_EXIT = 0x80        # step: can be interrupted ("exit" in the pose data)
STEP_TICKS = 0x0F       # step: duration
STEP_SOUND = 0x70       # step: sound
# 1.., in sound.asm's order. Steps can only start the first 7
SOUNDS = ("step", "runstep", "skid", "land", "jump", "hand", "rope",
          "open", "slam", "dum1", "dum2", "thud")
MAX_POSES = 85          # setPose works out pose * 3 in a byte

# Names shown at the top of the move viewer, in the font (at most 20 cells)
TITLES = {
    "run": "RUN", "jump": "STANDING JUMP", "vault": "KONG VAULT", "slide": "SLIDE",
    "rope": "ROPE TRAVERSE", "rjump": "RUNNING JUMP", "roll": "LANDING ROLL",
    "wallrun": "WALL RUN", "mantle": "SHORT WALL MANTLE", "turn": "TURNAROUND",
    "idle": "IDLE 1", "idle2": "IDLE 2", "ropeup": "ROPE CLIMB", "walk": "CAREFUL WALK",
    "climb": "LEDGE GRAB AND CLIMB", "letgo": "LET GO", "fall": "FALL", "land": "LAND",
    "stand": "STAND", "stop": "STOP", "pivot": "PIVOT", "rland": "RUNNING LAND", "cheer": "CHEER", "lache": "LACHE", "lower": "LOWER TO HANG",
    "kick": "WALL KICK",
}
TITLE_CELLS = 20


def title_col(name):
    """The cell the move's name starts in, to center it."""
    return (TITLE_CELLS - len(TITLES[name])) // 2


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
    in_air = frame.get("free") or (frame.get("air", 0) > 0 and "stride" not in anim
                                   and frame is not anim["frames"][0])
    if frame.get("anchor") or in_air:
        root_y = joints["hip"][1] + LEG
    else:
        root_y = frame.get("floor", DEFAULT_FLOOR)
    offsets = {}
    for name in JOINTS:
        x, y = joints[name]
        oy = y - root_y
        # The head is 4 rows, so its center is between two rows: round down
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
            # One-shot move: nothing to step to, unless it says how far ("out")
            steps.append((rnd(anim["frames"][i].get("out", 0) * XS * 16), 0))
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


def pose_record(where, frame, offs):
    out = [signed_byte(offs[j][0], where) for j in JOINTS]
    out += [signed_byte(offs[j][1], where) for j in JOINTS]
    out += [signed_byte(v, where) for v in bounds(offs)]
    out.append(0 if frame.get("front") else FLAG_DITHER)
    return tuple(out)


def swap_sides(offs):
    other = {"n_": "f_", "f_": "n_"}
    return {j: offs[other.get(j[:2], j[:2]) + j[2:]] for j in JOINTS}


def build():
    """All the moves as (poses, steps): poses maps record -> list of uses,
    steps maps move -> list of 6 byte records."""
    poses, numbers, steps = {}, {}, {}
    for name, anim in DATA["animations"].items():
        baked = [bake(anim, f) for f in anim["frames"]]
        steps[name] = []
        for i, (frame, move) in enumerate(zip(anim["frames"], motion(anim, baked))):
            where = f"{name} {i}"
            record = pose_record(where, frame, baked[i][2])
            swapped = pose_record(where, frame, swap_sides(baked[i][2]))
            flag = 0
            if record not in numbers and swapped in numbers:
                record, flag = swapped, STEP_SWAP
            number = numbers.setdefault(record, len(numbers))
            poses.setdefault(record, []).append(where + (" swapped" if flag else ""))
            hold = frame.get("hold", 1)
            assert 0 < hold <= STEP_TICKS, f"{where}: hold {hold}"
            sound = SOUNDS.index(frame["sound"]) + 1 if "sound" in frame else 0
            assert sound <= STEP_SOUND >> 4, f"{where}: steps can't start {frame['sound']}"
            out = [number | flag]
            for v in move:
                out += [v & 0xFF, (v >> 8) & 0xFF]
            steps[name].append(out + [hold | sound << 4 | (STEP_EXIT if frame.get("exit") else 0)])
    if len(poses) > MAX_POSES:
        raise ValueError(f"{len(poses)} poses, setPose can only handle {MAX_POSES}")
    return poses, steps


def main():
    n = len(JOINTS)
    print("; Generated by tools/exportPoses.py from tools/poses.json: don't edit\n")
    print(f"JOINT_COUNT     = {n}")
    for i, j in enumerate(JOINTS):
        print(f"JOINT_{j.upper():10s}= {i}")
    print()
    for field, offset in (("X", 0), ("Y", n), ("LEFT", 2 * n), ("RIGHT", 2 * n + 1),
                          ("TOP", 2 * n + 2), ("BOTTOM", 2 * n + 3),
                          ("FLAGS", 2 * n + 4), ("SIZE", 2 * n + 5)):
        print(f"POSE_{field:11s}= {offset}")
    print(f"\nFLAG_DITHER     = ${FLAG_DITHER:02X}\n")
    for field, offset in (("POSE", 0), ("DX", 1), ("DY", 3), ("HOLD", 5), ("SIZE", 6)):
        print(f"STEP_{field:11s}= {offset}")
    print(f"\nSTEP_SWAP       = ${STEP_SWAP:02X}     ; in STEP_POSE")
    print(f"STEP_EXIT       = ${STEP_EXIT:02X}     ; in STEP_HOLD")
    print(f"STEP_SOUND      = ${STEP_SOUND:02X}     ; in STEP_HOLD")
    print(f"STEP_TICKS      = ${STEP_TICKS:02X}     ; in STEP_HOLD\n")
    for i, name in enumerate(SOUNDS):
        print(f"SND_{name.upper():12s}= {i + 1}")
    print(f"SOUND_COUNT     = {len(SOUNDS)}")

    def data(values):
        print("    .byte   " + ",".join(f"${b:02X}" for b in values))

    poses, steps = build()
    print(f"\nPOSE_COUNT      = {len(poses)}")
    print("poses:")
    for i, (record, uses) in enumerate(poses.items()):
        print(f"    ; {i}: " + ", ".join(uses))
        for part in (record[:n], record[n:2 * n], record[2 * n:]):
            data(part)
    for name, records in steps.items():
        print(f"\n{name}Steps:")
        for frame, record in zip(DATA["animations"][name]["frames"], records):
            data(record)
            print(f"    ; {frame['name']}")

    # One entry per move. moveLoops: $80 = traveling loop, 0 = one-shot
    moves = DATA["animations"]
    print(f"\nMOVE_COUNT = {len(moves)}")
    for i, name in enumerate(moves):
        print(f"MOVE_{name.upper():8s}= {i}")
    # The wall kick's Plant: how far forward his foot is from his hips (pixels), so
    # the game can put it on the wall
    foot_x = bake(moves["kick"], moves["kick"]["frames"][0])[2]["n_foot"][0]
    print(f"KICK_FOOT_X = {foot_x}             ; pixels: the Plant's foot from his hips")
    assert set(TITLES) == set(moves), set(TITLES) ^ set(moves)
    for title in TITLES.values():
        assert len(title) <= TITLE_CELLS and set(title) <= set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .:!?"), title
    for label, value in (("moveLo", lambda n, a: f"<{n}Steps"),
                         ("moveHi", lambda n, a: f">{n}Steps"),
                         ("moveSteps", lambda n, a: len(a["frames"])),
                         ("moveLoops", lambda n, a: "$80" if "stride" in a else "0"),
                         ("moveTitleLo", lambda n, a: f"<{n}Title"),
                         ("moveTitleHi", lambda n, a: f">{n}Title"),
                         ("moveTitleCol", lambda n, a: title_col(n))):
        print(f"{label}:")
        for name, anim in moves.items():
            print(f"    .byte   {value(name, anim)}")
    print("; Names for the viewer")
    for name in moves:
        print(f'{name}Title:'.ljust(16) + f'.byte   "{TITLES[name]}",0')


if __name__ == "__main__":
    main()
