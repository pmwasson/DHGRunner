"""Writes build/levelData.asm from tools/levels.json: every room, compact, for
loadRoom in room.asm. Checks the rules a room must keep (see CLAUDE.md).

    python3 tools/exportLevels.py > build/levelData.asm

A room is a header, then its elements, then 0:

    .word   start x * 16            12.4
    .byte   start row, facing       the floor line he starts on; 0 right, $FF left
    .byte   plate row, column       row 0: none
    .byte   exit row, column        row 0: none
    .word   time limit              game frames (30 a second)
    .word   bar speed               1/256 pixels the bar loses a game frame
    .byte   ROOM_BOX, row, first, last          the row it stands on
    .byte   ROOM_FLOOR, row, first, last
    .byte   ROOM_WALL, top, base, first, last
    .byte   ROOM_ROPE, column, top, bottom
    .byte   ROOM_BAR, row, column               a lache bar (bar.asm)

Rooms belong to a course ("course": test, tutorial, standard or expert; the
viewer's has none), played in the order they're in the file. courseLo/Hi
point at each course's list of room numbers, ending with $FF.

Boxes come first, then floors, then walls (so he stands on a floor along a
wall's top, not the wall), then ropes, then bars.
"""
import json
import sys
from pathlib import Path

LEVELS = Path(__file__).with_name("levels.json")

ROOM_FLOOR, ROOM_BOX, ROOM_WALL, ROOM_ROPE, ROOM_BAR = 1, 2, 3, 4, 5
MAX_BARS = 8            # bar.asm (MAX_LBARS)
BAR_MIN_ROW = 34        # a late release takes his head about 29 rows above a bar,
                        # and he mustn't reach the time bar (rows 0-2)
MAX_FLOORS = 32         # room.asm: floors, boxes and walls together
MAX_ROPES = 8           # rope.asm
BOX_HEIGHT = 6          # room.asm
COLUMNS = 80
BAR_PIXELS = COLUMNS * 7
EXIT_COLUMNS = 3        # course.asm
FRAMES = 30             # game frames a second
COURSES = ("test", "tutorial", "standard", "expert")    # in levels.json order. test is
                                                        # for development, not the game


def load_all():
    return json.loads(LEVELS.read_text(encoding="utf-8"))


def load():
    return load_all()["rooms"]


def play_room(data):
    """Index of the room the game plays ("play" in levels.json, until there are
    menus): by default the first room in a course."""
    rooms = data["rooms"]
    if "play" in data:
        names = [room["name"] for room in rooms]
        if data["play"] not in names:
            raise ValueError(f"play: no room called {data['play']!r}")
        return names.index(data["play"])
    return next(i for i, room in enumerate(rooms) if room.get("course"))


def check(room):
    """Raise ValueError if the room breaks a rule."""
    name = room["name"]

    def fail(what):
        raise ValueError(f"{name}: {what}")

    floors, boxes = room.get("floors", []), room.get("boxes", [])
    walls, ropes = room.get("walls", []), room.get("ropes", [])
    for kind, items, rows in (("floor", floors, (0,)), ("box", boxes, (0,)),
                              ("wall", walls, (0, 1)), ("rope", ropes, (1, 2))):
        for item in items:
            cols = item[-2:] if kind != "rope" else item[:1]
            if not all(0 <= c < COLUMNS for c in cols) or cols[0] > cols[-1]:
                fail(f"{kind} {item}: columns")
            if not all(0 < item[r] < 192 for r in rows):
                fail(f"{kind} {item}: rows")
    for floor in floors:
        if floor[2] == floor[1]:
            fail(f"floor {floor}: at least 2 columns wide (one column would look like a bar)")
    for box in boxes:
        if box[2] != box[1] + 1:
            fail(f"box {box}: must be 2 columns wide (the vault is drawn for it)")
        if box[0] - BOX_HEIGHT < 1:
            fail(f"box {box}: off the top")
    for top, base, first, last in walls:
        if base - top <= BOX_HEIGHT:
            fail(f"wall {[top, base, first, last]}: taller than a box, or it's a box")
        for row, left, right in floors:
            if top < row < base and (left <= first <= right or left <= last <= right):
                fail(f"floor {[row, left, right]} crosses the side of wall {[top, base, first, last]}")
    for column, top, bottom in ropes:
        if top >= bottom:
            fail(f"rope {[column, top, bottom]}: top below bottom")
    if len(floors) + len(boxes) + len(walls) > MAX_FLOORS:
        fail(f"more than {MAX_FLOORS} floors, boxes and walls")
    if len(ropes) > MAX_ROPES:
        fail(f"more than {MAX_ROPES} ropes")
    bars = room.get("bars", [])
    for bar in bars:
        if not 0 <= bar[1] < COLUMNS:
            fail(f"bar {bar}: column")
        if not BAR_MIN_ROW <= bar[0] < 191:
            fail(f"bar {bar}: row (from {BAR_MIN_ROW}: a late release would reach the time bar)")
    if len(bars) > MAX_BARS:
        fail(f"more than {MAX_BARS} bars")
    if not floors:
        fail("no floors")
    bottom = max(row for row, _, _ in floors)
    if not any(row == bottom and left == 0 and right == COLUMNS - 1 for row, left, right in floors):
        fail("the bottom floor must go right across")
    x, row, face = room["start"]
    if face not in (1, -1) or not any(r == row and left * 7 <= x < (right + 1) * 7
                                      for r, left, right in floors):
        fail(f"start {room['start']}: not on a floor")
    if "exit" in room and room["exit"][1] + EXIT_COLUMNS > COLUMNS:
        fail("exit: off the side")
    if "plate" in room and room["plate"][1] + 2 > COLUMNS:
        fail("plate: off the side")
    if ("plate" in room) != ("exit" in room) or ("plate" in room) != ("time" in room):
        fail("a course room needs a plate, an exit and a time")
    if room.get("course", "test") not in COURSES:
        fail(f"course {room['course']!r}: not one of {', '.join(COURSES)}")
    if "time" in room and bar_speed(room["time"]) >= 7 * 256:
        fail("time: too short for the bar (it loses at most a column a game frame)")


def bar_speed(seconds):
    return BAR_PIXELS * 256 // (seconds * FRAMES)


def encode(room):
    """The room's bytes."""
    check(room)
    word = lambda v: [v & 0xFF, v >> 8]
    x, row, face = room["start"]
    seconds = room.get("time", 0)
    out = word(x * 16) + [row, 0 if face > 0 else 0xFF]
    out += list(room.get("plate", (0, 0))) + list(room.get("exit", (0, 0)))
    out += word(seconds * FRAMES) + word(bar_speed(seconds) if seconds else 0)
    for kind, key in ((ROOM_BOX, "boxes"), (ROOM_FLOOR, "floors"), (ROOM_WALL, "walls"),
                      (ROOM_ROPE, "ropes"), (ROOM_BAR, "bars")):
        for item in room.get(key, []):
            out += [kind] + list(item)
    out.append(0)
    if len(out) > 256:
        raise ValueError(f"{room['name']}: {len(out)} bytes, more than loadRoom can read (256)")
    return out


def label(i):
    return f"room{i}"


def asm(data):
    rooms = data["rooms"]
    names = [room["name"] for room in rooms]
    for name in names:
        if names.count(name) > 1:
            raise ValueError(f"two rooms called {name!r}")
        if not name or set(name) - set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "):
            raise ValueError(f"room name {name!r}: capitals, digits and spaces only (it's shown in the font)")
    if names[0] != "VIEWER":
        raise ValueError("the first room must be the viewer's")
    if "TITLE" not in names or rooms[names.index("TITLE")].get("course"):
        raise ValueError("there must be a room called TITLE, not in a course (the title screen)")
    lines = ["; Generated by tools/exportLevels.py from tools/levels.json: don't edit", "",
             f"ROOM_COUNT      = {len(rooms)}",
             f"ROOM_PLAY       = {play_room(data)}     ; the room the game plays"]
    for i, room in enumerate(rooms):
        lines.append(f"ROOM_{room['name'].replace(' ', '_'):10s}= {i}")
    lines.append("")
    # Each course's rooms, in order, ending with $FF (an empty course is just $FF)
    lines.append("")
    for i, course in enumerate(COURSES):
        lines.append(f"COURSE_{course.upper():9s}= {i}")
    lines.append("courseLo:")
    lines += [f"    .byte   <{course}Rooms" for course in COURSES]
    lines.append("courseHi:")
    lines += [f"    .byte   >{course}Rooms" for course in COURSES]
    for course in COURSES:
        rooms_in = [str(i) for i, room in enumerate(rooms) if room.get("course") == course]
        lines.append(f"{course}Rooms:".ljust(16) + ".byte   " + ",".join(rooms_in + ["$FF"]))
    lines.append("")
    for half, op in (("roomLo", "<"), ("roomHi", ">")):
        lines.append(f"{half}:")
        lines += [f"    .byte   {op}{label(i)}" for i in range(len(rooms))]
    for i, room in enumerate(rooms):
        data = encode(room)
        lines.append(f"\n{label(i)}:".ljust(17) + f"; {room['name']}")
        for j in range(0, len(data), 16):
            lines.append("    .byte   " + ",".join(f"${b:02X}" for b in data[j:j + 16]))
    return "\n".join(lines) + "\n"


def main():
    try:
        sys.stdout.write(asm(load_all()))
    except ValueError as e:
        sys.exit(f"levels.json: {e}")


if __name__ == "__main__":
    main()
