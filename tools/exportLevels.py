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
    .byte   flags                   bit 7: nothing below row LINE_ROW (the bottom
                                    line of text is free)
    .byte   ROOM_BOX, row, first, last          the row it stands on
    .byte   ROOM_FLOOR, row, first, last
    .byte   ROOM_WALL, top, base, first, last
    .byte   ROOM_ROPE, column, top, bottom
    .byte   ROOM_BAR, row, column               a lache bar (bar.asm)

In tutorial, standard and expert rooms (and the title), nothing goes below row
LINE_ROW, so the bottom row of font cells is free for a line of text (the
room's name in a course, PRESS ESC TO END in practice). roomNameLo/Hi point at
each room's name.

A room can have its own text ("text": one or two lines of at most 20
characters, the tutorial's), shown in place of its name. With two lines,
nothing goes below row LINE_ROW - 24 either. roomTextLo/Hi point at each
room's: its lines, each ending with 0, then a 0 (high byte 0: none).

The rooms, their names and their text are in the LEVELS segment, which the
game copies to aux at the start (start2000.cfg); the tables are in main.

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
TOP_ROW = 6             # the highest row a timed room uses: the time bar is
                        # rows 0-2, and the best time's tick 3 and 4
EXIT_HEIGHT = 28        # course.asm
LINE_ROW = 168          # the lowest row a game room uses: the font's bottom row of
                        # cells (from 168) has its glyphs from row 172
RESERVED = {"BAR", "BOX", "FLOOR", "ROPE", "WALL", "HEADER_SIZE", "RAM", "RAM_END",    # room.asm's ROOM_*
            "COUNT", "PLAY"}                                                        # and this file's
LINE_MAX = 20           # line.asm: cells across
FONT_CHARS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,:!?^_<>[]*")
MAX_COURSE_ROOMS = 12   # the room selection and results screens show 12
MAX_NAME = 17           # a course shows "12 NAME" on the bottom line (20 cells)
MAX_TIME = 99           # seconds: the results show "12 99.97*" in 10 cells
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
    text = room.get("text", [])
    if text and not needs_line(room):
        fail("text: only in the game's rooms (tutorial, standard, expert)")
    if len(text) > 2 or any(not line or len(line) > LINE_MAX or set(line) - FONT_CHARS for line in text):
        fail(f"text {text}: one or two lines of 1 to {LINE_MAX} characters the font has")
    if needs_line(room) and lowest_row(room) > text_row(room):
        fail(f"row {lowest_row(room)}: nothing can go below row {text_row(room)} (the bottom "
             + ("lines are" if len(text) > 1 else "line is") + " for text)")
    if room.get("time") and highest_row(room) < TOP_ROW:
        fail(f"row {highest_row(room)}: nothing can go above row {TOP_ROW} (the time bar and its tick)")
    if needs_line(room) and room.get("time", 0) > MAX_TIME:
        fail(f"time: at most {MAX_TIME} seconds")
    if needs_line(room) and room["name"] != "TITLE" and len(room["name"]) > MAX_NAME:
        fail(f"name: at most {MAX_NAME} characters (it's shown on the bottom line)")
    if "time" in room and bar_speed(room["time"]) >= 7 * 256:
        fail("time: too short for the bar (it loses at most a column a game frame)")


def lowest_row(room):
    """The lowest row anything in the room uses."""
    rows = [row for row, _, _ in room.get("floors", [])]
    rows += [base for base, _, _ in room.get("boxes", [])]
    rows += [base for _, base, _, _ in room.get("walls", [])]
    rows += [bottom for _, _, bottom in room.get("ropes", [])]
    rows += [row + 1 for row, _ in room.get("bars", [])]
    rows += [room[k][0] for k in ("plate", "exit") if k in room]
    return max(rows + [room["start"][1]])


def highest_row(room):
    """The highest row anything in the room uses."""
    rows = [row for row, _, _ in room.get("floors", [])]
    rows += [row - BOX_HEIGHT for row, _, _ in room.get("boxes", [])]
    rows += [top for top, _, _, _ in room.get("walls", [])]
    rows += [top for _, top, _ in room.get("ropes", [])]
    rows += [row for row, _ in room.get("bars", [])]
    rows += [room["plate"][0] - 2] if "plate" in room else []
    rows += [room["exit"][0] - EXIT_HEIGHT] if "exit" in room else []
    return min(rows)


def text_row(room):
    """The lowest row a game room can use: the bottom line of text, or two
    lines for a room with two lines of its own text."""
    return LINE_ROW - 24 * max(0, len(room.get("text", [])) - 1)


def needs_line(room):
    """Rooms that must leave the bottom line of text free: the game's."""
    return room.get("course") in ("tutorial", "standard", "expert") or room["name"] == "TITLE"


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
    out.append(0x80 if lowest_row(room) <= LINE_ROW else 0)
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


def crc16(data):
    """CRC-16/CCITT-FALSE."""
    crc = 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021 if crc & 0x8000 else crc << 1) & 0xFFFF
    return crc


def room_id(room):
    """The room's fingerprint for the saved best times: any change to it
    (not its name) starts it afresh."""
    return crc16(encode(room))


def course_id(data, course):
    """A course's, from its rooms' in order (for its best total)."""
    ids = [room_id(r) for r in data["rooms"] if r.get("course") == course]
    return crc16(bytes([COURSES.index(course)]) + b"".join(i.to_bytes(2, "little") for i in ids))


def asm(data):
    rooms = data["rooms"]
    names = [room["name"] for room in rooms]
    for name in names:
        if names.count(name) > 1:
            raise ValueError(f"two rooms called {name!r}")
        if not name or set(name) - set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "):
            raise ValueError(f"room name {name!r}: capitals, digits and spaces only (it's shown in the font)")
        if name.replace(" ", "_") in RESERVED:
            raise ValueError(f"room name {name!r}: ROOM_{name.replace(' ', '_')} already means something in the code")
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
    lines.append(f"COURSE_COUNT    = {len(COURSES)}")
    lines.append("courseLo:")
    lines += [f"    .byte   <{course}Rooms" for course in COURSES]
    lines.append("courseHi:")
    lines += [f"    .byte   >{course}Rooms" for course in COURSES]
    for course in COURSES:
        rooms_in = [str(i) for i, room in enumerate(rooms) if room.get("course") == course]
        if len(rooms_in) > MAX_COURSE_ROOMS:
            raise ValueError(f"course {course}: more than {MAX_COURSE_ROOMS} rooms")
        lines.append(f"{course}Rooms:".ljust(16) + ".byte   " + ",".join(rooms_in + ["$FF"]))
    lines.append("")
    for half, op in (("roomLo", "<"), ("roomHi", ">")):
        lines.append(f"{half}:")
        lines += [f"    .byte   {op}{label(i)}" for i in range(len(rooms))]
    for half, op in (("roomNameLo", "<"), ("roomNameHi", ">")):
        lines.append(f"{half}:")
        lines += [f"    .byte   {op}{label(i)}Name" for i in range(len(rooms))]
    # The names, text and rooms are in aux (LEVELS: copyLevels, auxCopy)
    aux = ["", '.segment "LEVELS"']
    for i, room in enumerate(rooms):
        aux.append(f"{label(i)}Name:".ljust(16) + f'.byte   "{room["name"]}",0')
    # Each room's own text: its lines, each ending with 0, then a 0
    for half, op in (("roomTextLo", "<"), ("roomTextHi", ">")):
        lines.append(f"{half}:")
        lines += [f"    .byte   {op}{label(i)}Text" if room.get("text") else "    .byte   0"
                  for i, room in enumerate(rooms)]
    for i, room in enumerate(rooms):
        if room.get("text"):
            aux.append(f"{label(i)}Text:".ljust(16) + ".byte   "
                       + ",".join(f'"{line}",0' for line in room["text"]) + ",0")
    lines.append("")
    for half, op in (("courseNameLo", "<"), ("courseNameHi", ">")):
        lines.append(f"{half}:")
        lines += [f"    .byte   {op}{course}Name" for course in COURSES]
    for course in COURSES:
        lines.append(f"{course}Name:".ljust(16) + f'.byte   "{course.upper()}",0')
    # Fingerprints, for the best times saved on disk (save.asm)
    ids = [room_id(room) for room in rooms]
    lines.append("roomIdLo:".ljust(16) + ".byte   " + ",".join(f"${i & 0xFF:02X}" for i in ids))
    lines.append("roomIdHi:".ljust(16) + ".byte   " + ",".join(f"${i >> 8:02X}" for i in ids))
    ids = [course_id(data, course) for course in COURSES]
    lines.append("courseIdLo:".ljust(16) + ".byte   " + ",".join(f"${i & 0xFF:02X}" for i in ids))
    lines.append("courseIdHi:".ljust(16) + ".byte   " + ",".join(f"${i >> 8:02X}" for i in ids))
    for i, room in enumerate(rooms):
        data = encode(room)
        aux.append(f"\n{label(i)}:".ljust(17) + f"; {room['name']}")
        for j in range(0, len(data), 16):
            aux.append("    .byte   " + ",".join(f"${b:02X}" for b in data[j:j + 16]))
    return "\n".join(lines + aux + ["", '.segment "CODE"']) + "\n"


def main():
    try:
        sys.stdout.write(asm(load_all()))
    except ValueError as e:
        sys.exit(f"levels.json: {e}")


if __name__ == "__main__":
    main()
