"""Test the game in a simulated Apple IIe (sim6502.py), without a disk image.

Exports the poses and assembles src/game.asm into build/test.*, then checks:

  draw    every step of every move, facing both ways, at all 14 alignments:
          pixels against a reference, a clean erase, and the cycles used
  viewer  every move in the move viewer (in place, moving, facing left),
          and letting go of the rope
  play    walking, running, turning, stopping, idling and jumping, with the
          joystick and then with the keyboard, on one long floor
  room    the test room: edges, the pit, the way up, boxes, ropes, walls, long drops, and random play
  course  the plate, timer, exit and Space, and running the whole course
  reach   the jumps and the lache against the level editor's model
  title   the title screen, its demo, and starting the game

Usage, from anywhere:
    python3 tools/testRunner.py                 # everything (about 2 minutes)
    python3 tools/testRunner.py draw play       # only some of it
    python3 tools/testRunner.py play --png DIR  # also save pictures
"""
import argparse
import json
import random
import re
import struct
import subprocess
import sys
import zlib
from pathlib import Path

sys.dont_write_bytecode = True
import exportLevels as el
import exportPoses as ep
from sim6502 import FRAME, VISIBLE, BadOpcode, Machine

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
MOVES = ep.DATA["animations"]
NAMES = list(MOVES)
BOX_HEIGHT = 6
ROOMS = el.load()
TEST_ROOM = [room["name"] for room in ROOMS].index("TEST ROOM")     # its index in levels.json
PLATE_ROW, PLATE_X = ROOMS[TEST_ROOM]["plate"][0], ROOMS[TEST_ROOM]["plate"][1] * 7
EXIT_ROW, EXIT_X = ROOMS[TEST_ROOM]["exit"][0], ROOMS[TEST_ROOM]["exit"][1] * 7
EXIT_HEIGHT = 28                                        # course.asm
COURSE_FRAMES = ROOMS[TEST_ROOM]["time"] * 30
START = (ROOMS[TEST_ROOM]["start"][0], ROOMS[TEST_ROOM]["start"][1] - 1)
# The room in use, unpacked by loadRoom (room.asm)
MAX_FLOORS, ROOM_RAM = 32, 0x0800
FLOOR_ROW, FLOOR_FIRST, FLOOR_LAST, FLOOR_BASE = (ROOM_RAM + (MAX_FLOORS + 1 + MAX_FLOORS * (k - 1) if k else 0)
                                                  for k in range(4))
ROPES = ROOM_RAM + MAX_FLOORS + 1 + MAX_FLOORS * 13
MAX_ROPES, ROPE_SIZE, LBAR_SIZE = 8, 9, 6
LBARS = ROPES + (MAX_ROPES + 1) * ROPE_SIZE             # bar.asm's records
# Where things change: checked by test_course, ignored by the others
CHANGING = ({(x, y) for x in range(560) for y in range(3)} |
            {(x, y) for x in range(PLATE_X, PLATE_X + 14) for y in (PLATE_ROW - 2, PLATE_ROW - 1)} |
            {(x, y) for x in range(EXIT_X, EXIT_X + 21)
             for y in range(EXIT_ROW - EXIT_HEIGHT, EXIT_ROW)})
POSE_TICKS, RUN_TICKS = 4, 3
KEY_LEFT, KEY_TAB, KEY_DOWN, KEY_UP, KEY_RIGHT, KEY_ESC, KEY_SPACE, KEY_F = (
    0x88, 0x89, 0x8A, 0x8B, 0x95, 0x9B, 0xA0, 0xC6)


def assemble():
    """Returns the program and a dictionary of its labels."""
    BUILD.mkdir(exist_ok=True)
    poses = subprocess.run([sys.executable, "-B", ROOT / "tools/exportPoses.py"],
                           check=True, capture_output=True).stdout
    (BUILD / "poseData.asm").write_bytes(poses)
    font = subprocess.run([sys.executable, "-B", ROOT / "tools/font.py", "--asm"],
                          check=True, capture_output=True).stdout
    (BUILD / "fontData.asm").write_bytes(font)
    levels = subprocess.run([sys.executable, "-B", ROOT / "tools/exportLevels.py"],
                            check=True, capture_output=True).stdout
    (BUILD / "levelData.asm").write_bytes(levels)
    subprocess.run(["cl65", "-g", "--asm-include-dir", "../src", "--asm-include-dir", ".",
                    "-t", "apple2", "-u", "__EXEHDR__", "../src/game.asm", "apple2.lib",
                    "-o", "test.apple2", "-C", "../src/start2000.cfg", "-Ln", "test.lbl"],
                   check=True, cwd=BUILD)
    labels = {}
    for line in (BUILD / "test.lbl").read_text().splitlines():
        _, address, name = line.split()
        labels.setdefault(name[1:], int(address, 16))
    return (BUILD / "test.apple2").read_bytes()[0x3A:], labels     # skip the header


def save_png(path, pixels, width, height, x_scale=2, y_scale=4):
    rows = b"".join(
        (b"\0" + b"".join((b"\xff" if (x, y) in pixels else b"\0") * x_scale
                          for x in range(width))) * y_scale for y in range(height))

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data)))
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n" +
        chunk(b"IHDR", struct.pack(">IIBBBBB", width * x_scale, height * y_scale, 8, 0, 0, 0, 0)) +
        chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


# ---------------------------------------------------------------------------
# Reference drawing
# ---------------------------------------------------------------------------

def line(a, b, dither):
    """preview.html's Bresenham, always drawn downward. Dither is every other
    pixel along the line."""
    (x, y), (x1, y1) = (a, b) if a[1] <= b[1] else (b, a)
    dx, dy = abs(x1 - x), y - y1
    step = 1 if x < x1 else -1
    e = dx + dy
    out = set()
    on = True
    while True:
        if on:
            out.add((x, y))
        on = not (on and dither)
        if (x, y) == (x1, y1):
            return out
        e2 = 2 * e
        if e2 >= dy:
            e += dy
            x += step
        if e2 <= dx:
            e += dx
            y += 1


def figure(offsets, front, x, y, left):
    """Pixels of a frame with its root at x, y. Uses the frame's own joints,
    not the exported pose, so sharing and swapping poses are tested too."""
    j = {k: (x - ox if left else x + ox, y + oy) for k, (ox, oy) in offsets.items()}
    out = line(j["hip"], j["shoulder"], False) | line(j["shoulder"], j["head"], False)
    for s in "nf":
        dither = s == "f" and not front
        for a, b in (("hip", s + "_knee"), (s + "_knee", s + "_foot"),
                     ("shoulder", s + "_elbow"), (s + "_elbow", s + "_hand")):
            out |= line(j[a], j[b], dither)
    hx, hy = j["head"]
    for row, half in ((-1, 2), (0, 3), (1, 3), (2, 2)):
        out |= {(hx + i, hy + row) for i in range(-half, half + 1)}
    return out


def test_draw(program, labels):
    m = boot(program, labels)
    m.io(0xC000, True)                  # CLR80COL
    m.call(labels["copyToAux"])
    # Scenery to put back: at random, some of it behind him
    rng = random.Random(1)
    scenery = [bytes(rng.choice((0, 0, 0, 0x7F, rng.randrange(128))) for _ in range(0x2000))
               for _ in range(2)]
    m.main[0x2000:0x4000], m.aux[0x2000:0x4000] = scenery
    m.call(labels["saveBackground"])
    assert [m.aux[0x8000:0xA000], m.aux[0xA000:0xC000]] == scenery and m.rd == m.wr == 0
    behind = m.pixels(1)
    count = total = case = 0
    worst = (0,)
    run = []
    for move, (name, anim) in enumerate(MOVES.items()):
        for step, frame in enumerate(anim["frames"]):
            offsets = ep.bake(anim, frame)[2]
            m.main[labels["moveIndex"]] = move
            m.main[labels["stepIndex"]] = step
            m.call(labels["setPose"])
            ticks = RUN_TICKS if name in ("run", "rland") else POSE_TICKS
            assert m.main[labels["poseTimer"]] == ticks * frame.get("hold", 1)
            for t in range(28):
                left, page = t >= 14, 1 + t % 2
                x = 60 + 14 * (case * 37 % 30) + t % 14
                y = 70 + (case * 29 + t * 31) % 110
                case += 1
                for bank, picture in zip((m.main, m.aux), scenery):
                    bank[0x2000:0x6000] = picture * 2
                m.main[labels["facing"]] = 0xFF if left else 0
                m.main[labels["drawPage"]] = 0x20 * (page - 1)
                m.set_word(labels["runnerX"], x * 16 + case % 16)
                m.set_word(labels["runnerY"], y * 16)
                where = f"{name} {step} at {x},{y} facing {'left' if left else 'right'}"

                cycles = [m.call(labels["prepareFrame"]), m.call(labels["drawRunner"])]
                assert m.rd == m.wr == 0, f"{where}: didn't return in main"
                got, want = m.pixels(page), behind | figure(offsets, frame.get("front"), x, y, left)
                assert got == want, f"{where}: {len(got - want)} extra, {len(want - got)} missing"
                other = slice(0x2000 * (3 - page), 0x2000 * (4 - page))
                assert [m.main[other], m.aux[other]] == scenery, f"{where}: drew on the other page"
                cycles.append(m.call(labels["loadBox"]) + m.call(labels["restoreBox"]))
                assert m.rd == m.wr == 0, f"{where}: restoreBox didn't return in main"
                assert m.main[0x2000:0x6000] == scenery[0] * 2 and \
                    m.aux[0x2000:0x6000] == scenery[1] * 2, f"{where}: not all erased"

                count += 1
                total += sum(cycles)
                worst = max(worst, (sum(cycles), f"{name} {step}", cycles))
                if name == "run":
                    run.append(cycles)
    print(f"draw: {count} drawings match")
    average = [sum(c) // len(run) for c in zip(*run)]
    print(f"  run: {sum(average)} cycles (set up, draw, erase: {average}), "
          f"{100 * sum(average) // FRAME}% of 1/60 s")
    print(f"  all moves: average {total // count}, worst {worst[0]} ({worst[1]})")


def test_font(program, labels, png):
    """Text in every style at both sizes, against font.py's draw()."""
    import font
    m = boot(program, labels)
    m.io(0xC000, True)                  # CLR80COL
    m.call(labels["copyToAux"])
    styles = {"normal": 0, "thin": 0x40, "dotted": 0x20, "thin dotted": 0x60}
    chars = "".join(c for c in font.GLYPHS if c != " ")
    cases = []                          # (text, col, row, double)
    for i in range(0, len(chars), 20):
        cases.append((chars[i:i + 20], 0, i // 20 * 2 + 1, False))
    for i in range(0, len(chars), 10):
        cases.append((chars[i:i + 10], 0, i // 10 % 4, True))
    cases.append(("HI 9", 16, 7, False))            # the bottom right cell
    count = cycles = 0
    for page in (1, 2):
        for name, style in styles.items():
            for text, col, row, double in cases:
                m.main[0x2000:0x6000] = m.aux[0x2000:0x6000] = bytes(0x4000)
                m.main[labels["drawPage"]] = 0x20 * (page - 1)
                m.main[labels["textCol"]] = col
                m.main[labels["textRow"]] = row
                m.main[labels["textStyle"]] = style | (0x80 if double else 0)
                string = 0x1F00                 # (free memory)
                m.main[string:string + len(text) + 1] = text.encode() + b"\0"
                m.a, m.x = string & 0xFF, string >> 8
                cycles += m.call(labels["drawText"])
                count += len(text)
                where = f"{text!r} {name}{' double' if double else ''} page {page}"
                assert m.rd == m.wr == 0, f"{where}: didn't return in main"
                got = m.pixels(page)
                want = {p for p in font.draw(text, col, row, double, thin=style & 0x40,
                                             dots=2 if style & 0x20 else 0)
                        if p[0] < 560 and p[1] < 192}
                if got != want and png:
                    save_png(png / "font failed.png", got, 560, 192)
                assert got == want, f"{where}: {len(got - want)} extra, {len(want - got)} missing"
                other = slice(0x2000 * (3 - page), 0x2000 * (4 - page))
                assert not any(m.main[other]) and not any(m.aux[other]), f"{where}: other page"
                if png and page == 1 and col == 0 and row == (2 if double else 1):
                    save_png(png / f"font {name}{' double' if double else ''}.png", got, 560, 192)
                # clearText takes it all away again
                m.main[labels["textCol"]] = col
                m.a = len(text)
                m.call(labels["clearText"])
                assert not m.pixels(page), f"{where}: clearText left pixels"
    print(f"font: {count} characters match, about {cycles // count} cycles each")


# ---------------------------------------------------------------------------
# The whole program
# ---------------------------------------------------------------------------

class Game:
    START_ON_TITLE = 0

    def __init__(self, program, labels, joystick=True, flat=False, files=None, room=None):
        """flat: one floor right across on row 121 instead of the room.
        files: what's on the disk (name -> bytes), for the best times.
        room: the room to play (its number), if not the test room."""
        self.labels = labels
        self.lines = {}
        self.joystick = joystick
        self.m = boot(program, labels, paddle=128 if joystick else 255)
        self.m.files = {name: bytearray(data) for name, data in (files or {}).items()}
        # The test room, whichever room levels.json says the game plays, and
        # straight into it (TitleGame has the title screen)
        self.m.main[labels["playRoom"]] = TEST_ROOM if room is None else room
        self.m.main[labels["startOnTitle"]] = self.START_ON_TITLE
        self.pc = labels["main"]
        self.sounds = []        # (move, step, SND_*) for each sound started
        self.skip_wait = True   # False to run every cycle of waitVBL
        self.allow_spills = False       # True: checkFrameTime may count some
        self.slow = set()       # flips that may come late (see press)
        self.title = None       # the viewer's move name, as last shown
        self.changed = {}       # changing(), for each room
        if flat:                # play the viewer's room
            viewer = labels["room0"]
            self.m.main[labels["roomLo"] + TEST_ROOM] = viewer & 0xFF
            self.m.main[labels["roomHi"] + TEST_ROOM] = viewer >> 8
        self.skip(4)
        if flat:
            self.m.set_word(labels["runnerX"], 280 * 16)
            self.skip(2)

    def records(self):
        """(row, first column, last column, base) of each floor, box and wall
        in use, in order (the index is floorIndex)."""
        out, m = [], self.m.main
        while m[FLOOR_ROW + len(out)]:
            i = len(out)
            out.append((m[FLOOR_ROW + i], m[FLOOR_FIRST + i], m[FLOOR_LAST + i], m[FLOOR_BASE + i]))
        return out

    def floor_on(self, row, x, floors_only=False):
        """floorIndex of the floor (or box or wall top) on this row under x."""
        return next(i for i, (r, first, last, base) in enumerate(self.records())
                    if r == row and first * 7 <= x <= last * 7 + 6 and not (floors_only and base))

    def floors(self):
        """(row, left x, right x) of each floor, without the boxes."""
        return [(row, left * 7, right * 7 + 6)
                for row, left, right, base in self.records() if not base]

    def blocks(self):
        """(top row, left x, right x, row it stands on) of each box and wall."""
        return [(row, left * 7, right * 7 + 6, base)
                for row, left, right, base in self.records() if base]

    def boxes(self):
        return [b for b in self.blocks() if b[3] - b[0] == BOX_HEIGHT]

    def walls(self):
        return [b for b in self.blocks() if b[3] - b[0] != BOX_HEIGHT]

    def ropes(self):
        """(x, top row, bottom row) of each rope."""
        a, out = ROPES, []
        while self.m.main[a]:
            bottom, top, column = self.m.main[a:a + 3]
            out.append((column * 7 + 3, top, bottom))
            a += 9
        return out

    def bars(self):
        """(row, column) of each bar."""
        a, out = LBARS, []
        while self.m.main[a]:
            out.append((self.m.main[a], self.m.main[a + 1]))
            a += LBAR_SIZE
        return out

    def floor_pixels(self):
        first = self.get("roomIndex")
        if first not in self.lines:
            lines = {(x, row) for row, left, right in self.floors()
                     for x in range(left, right + 1)}
            for top, left, right, base in self.blocks():
                if left + 6 == right:       # a thin wall: a line down the middle
                    lines |= {(left + 3, y) for y in range(top + 1, base)}
                    continue
                lines |= {(x, top) for x in range(left, right + 1)}
                lines |= {(x, y) for x in (left, right) for y in range(top, base)}
            if self.get("playing"):
                lines |= {(x, y) for x, top, bottom in self.ropes()
                          for y in range(top, bottom + 1)}
                lines |= {(x + i, top - 1) for x, top, _ in self.ropes() for i in range(-3, 4)}
                for row, col in self.bars():
                    lines |= {(col * 7 + i, row) for i in range(7)} | {(col * 7, row + 1), (col * 7 + 6, row + 1)}
            self.lines[first] = lines
        return self.lines[first]

    def frames(self, n):
        """Run n game frames: yields the figure's pixels on the page shown."""
        m = self.m
        wait, ticks = self.labels["vblWaitIIe"], self.labels["soundTicks"]
        for _ in range(n):
            flips = len(m.flips)
            while len(m.flips) == flips:
                if self.pc == wait and self.skip_wait and not m.main[ticks]:
                    # Waiting for the vertical blank, with no sound to play:
                    # nothing changes, so go straight to it
                    if m.cy % FRAME < VISIBLE:
                        m.cy += VISIBLE - m.cy % FRAME
                if self.pc == self.labels["playTune"]:
                    self.sounds.append((self.move, self.get("stepIndex"), 99 + m.a))
                if self.pc == self.labels["playSound"]:
                    self.sounds.append((self.move, self.get("stepIndex"), m.x))
                self.pc = m.step(self.pc)
            spills = m.main[self.labels["missedFrames"]:self.labels["missedFrames"] + 2]
            assert self.allow_spills or not any(spills), f"a game frame ran over (checkFrameTime: {list(spills)} halves) during {self.move}"
            if flips < 4 or self.get("newScene"):
                yield set()             # still starting up, or about to switch
                continue
            lit = m.pixels(1 + m.page2)
            floors = self.floor_pixels()
            assert floors <= lit, f"a floor line was damaged during {self.move}: {sorted(floors - lit)[:6]} at {self.x},{self.y}"
            body = lit - floors
            if not self.get("playing"):
                # The viewer: the top row of cells is the name of a move (this
                # one or the last, until both pages have it), and he never
                # gets up there
                title = frozenset(p for p in body if p[1] < TITLE_ROWS)
                assert title in title_pixels().values(), f"not a move's name during {self.move}"
                self.title = title
                body -= title
            elif self.get("onTitle"):
                body -= title_screen()  # the name, and the bottom row of text
            else:
                body -= self.changing()
                if not body:            # all of him is in the doorway
                    yield body
                    continue
            xs, ys = [x for x, _ in body], [y for _, y in body]
            assert max(xs) - min(xs) < 62 and max(ys) - min(ys) < 40, \
                f"more than one figure during {self.move}"
            yield body

    def skip(self, n):
        for _ in self.frames(n):
            pass

    def changing(self):
        """Where things change in the room in use: the time bar and the best
        time's tick under it, the plate, the exit, and the bottom line of text
        if the room leaves it free."""
        key = self.get("roomIndex")
        if key not in self.changed:
            out = {(x, y) for x in range(560) for y in range(TICK_ROW + 2)}
            out |= {(x, FLASH_ROW) for x in range(7)}      # checkFrameTime's mark
            plate_row, plate_col, exit_row, exit_col = (self.get(n) for n in ("plateRow", "plateCol", "exitRow", "exitCol"))
            if plate_row:
                out |= {(x, y) for x in range(plate_col * 7, plate_col * 7 + 14) for y in (plate_row - 2, plate_row - 1)}
            if exit_row:
                out |= {(x, y) for x in range(exit_col * 7, exit_col * 7 + 21)
                        for y in range(exit_row - EXIT_HEIGHT, exit_row)}
            if self.get("roomFlags") & 0x80:        # (two lines of its own text: a row of cells higher)
                top = LINE_TOP - 24 * max(0, len(ROOMS[key].get("text", [])) - 1)
                out |= {(x, y) for x in range(560) for y in range(top, 192)}
            self.changed[key] = out
        return self.changed[key]

    def run_until(self, done, limit=30_000_000):
        """Run until done() (for the screens in menu.asm, which don't flip)."""
        m = self.m
        wait, ticks = self.labels["vblWaitIIe"], self.labels["soundTicks"]
        for _ in range(limit):
            if done():
                return
            if self.pc == wait and self.skip_wait and not m.main[ticks]:
                if m.cy % FRAME < VISIBLE:
                    m.cy += VISIBLE - m.cy % FRAME
            if self.pc == self.labels["playSound"]:
                self.sounds.append(("screen", 0, m.x))
            self.pc = m.step(self.pc)
        raise AssertionError("timed out")

    def screen(self, key=None):
        """Press key (if any) and run until a screen waits for input again."""
        if key is not None:
            self.m.key = key
            self.run_until(lambda: not self.m.key & 0x80)
        self.run_until(lambda: self.pc != self.labels["menuInput"])    # (if it's there now)
        self.run_until(lambda: self.pc == self.labels["menuInput"])

    def leave_screen(self, key):
        """Press key on a screen and run until the game is going again."""
        self.m.key = key
        self.run_until(lambda: not self.m.key & 0x80)
        self.run_until(lambda: self.pc == self.labels["readKeys"] and not self.get("newScene"))

    def press(self, key, slow=False):
        """slow: the game frames this takes may be slow (redrawing text)."""
        start = len(self.m.flips)
        self.m.key = key
        self.skip(3)
        if slow:
            self.slow |= set(range(start, len(self.m.flips) + 1))

    def get(self, label):
        return self.m.main[self.labels[label]]

    @property
    def move(self):
        return NAMES[self.get("moveIndex")]

    @property
    def x(self):
        return self.m.word(self.labels["runnerX"]) / 16

    @property
    def y(self):
        return self.m.word(self.labels["runnerY"]) / 16

    def hold(self, direction, run=False, up=0):
        """-1 = left, 0 = nothing, 1 = right. Button 1 is held to walk.
        up: 1 = up, -1 = down (the keyboard can't do both at once)."""
        m = self.m
        m.button1 = int(direction != 0 and not run)
        if self.joystick:
            m.paddle = {-1: 2, 0: 128, 1: 250}[direction]
            m.paddle_y = {-1: 250, 0: 128, 1: 2}[up]
        else:
            m.key_down = int(direction != 0 or up != 0)
            if up:
                m.key = KEY_UP if up > 0 else KEY_DOWN
            elif direction:
                m.key = KEY_RIGHT if direction > 0 else KEY_LEFT

    def check_speed(self):
        flips = [cycle for cycle, _ in self.m.flips[4:]]
        times = {round((b - a) / FRAME) for i, (a, b) in enumerate(zip(flips, flips[1:]))
                 if i + 5 not in self.slow}
        assert times == {2}, f"game frames took {sorted(times)} sixtieths of a second"
        early = min(cycle % FRAME for cycle in flips)
        late = max(cycle % FRAME for cycle in flips)
        assert VISIBLE <= early, f"flipped outside vertical blank ({early}-{late})"

    def check_quit(self):
        """Esc goes to the title screen, and Esc again quits."""
        self.m.key = KEY_ESC
        again = False
        try:
            for _ in range(3000000):
                self.pc = self.m.step(self.pc)
                if not again and self.get("onTitle") and not self.m.key & 0x80:
                    self.m.key, again = KEY_ESC, True
        except BadOpcode as error:
            assert "at bf00" in str(error), error
        else:
            raise AssertionError("Esc didn't quit")


def test_viewer(program, labels, png):
    game = Game(program, labels)
    game.press(KEY_TAB)
    del game.m.flips[4:-1]              # redrawing the scenery takes a while
    for mode in ("in place", "moving", "moving left"):
        if mode == "moving":
            game.press(KEY_SPACE)
        for i, name in enumerate(NAMES):
            assert game.move == name, (game.move, name, mode)
            left = mode == "moving left"
            if (game.get("facing") == 0xFF) != left:
                game.press(KEY_F)
            loops = "stride" in MOVES[name]
            steps, xs = set(), []
            for _ in game.frames(700 if loops and mode != "in place" else 160):
                steps.add(game.get("stepIndex"))
                xs.append(game.x)
            assert len(steps) == len(MOVES[name]["frames"]), f"{name}: only showed {steps}"
            assert game.title == title_pixels()[name], f"{name}: its name isn't at the top"
            if loops and MOVES[name]["travel"] != "up":
                crossed = max(xs) - min(xs) > 400
                assert crossed == (mode != "in place"), f"{name} {mode}: x {min(xs)}-{max(xs)}"
            game.press(KEY_RIGHT, slow=True)
    game.press(KEY_LEFT, slow=True)
    assert game.move == NAMES[-1]
    game.skip(2)
    assert game.title == title_pixels()[NAMES[-1]], "previous move: the wrong name"
    while game.move != "rope":
        game.press(KEY_RIGHT, slow=True)
    for wait in (5, 9, 14, 20, 27):     # let go at different points
        game.skip(wait)
        game.m.key = KEY_DOWN
        seen, strip = [], set()
        for i, body in enumerate(game.frames(80)):
            if not seen or seen[-1] != game.move:
                seen.append(game.move)
            if i < 32 and i % 2 == 0:
                left = min(x for x, _ in body)
                strip |= {(x - left + 5 + i * 22, y - 115) for x, y in body}
            if len(seen) > 1 and seen[-1] == "rope":
                break
        assert [s for s in seen if s != "rope"] == ["letgo", "fall", "land"], seen
        assert seen[-1] == "rope", "didn't go back to the rope"
    if png:
        save_png(png / "drop.png", strip, 720, 70)
    game.check_speed()
    game.check_quit()
    print(f"viewer: all {len(NAMES)} moves, and the rope drop")


TITLE_ROWS = 24                         # the viewer's top row of cells


class TitleGame(Game):
    """The game from the start: the title screen."""
    START_ON_TITLE = 0x80


def title_screen(cache=[]):
    """The title screen's name, and everything below the box (the press line)."""
    if not cache:
        import font
        cache.append(font.draw("D.H.G.", 2, 1, double=True, thin=True) | font.draw("RUNNER", 2, 2, double=True)
                     | {(x, y) for x in range(560) for y in range(PRESS_TOP, 192)})
    return cache[0]


PRESS_TOP = 169         # rows: the bottom of the title's box is on 168
LINE_TOP = 170          # line.asm: the bottom line of text is cleared from here
TICK_ROW = 3            # course.asm: the best time's tick, 2 rows under the time bar
FLASH_ROW = 5           # game.asm: checkFrameTime's mark (never seen in the tests)
TIMES_FILE = "RUNNER.DATA"      # save.asm: the best times


def title_pixels(cache={}):
    """The pixels of each move's name in the viewer."""
    if not cache:
        import font
        for name in NAMES:
            cache[name] = frozenset(font.draw(ep.TITLES[name], ep.title_col(name), 0))
    return cache


def check_sounds(game):
    """Each step with a sound should start it, and nothing else should."""
    for direction, run, frames in ((1, False, 60), (1, True, 60), (-1, True, 60), (0, False, 60)):
        game.hold(direction, run)
        game.skip(frames)
    for name, step, sound in game.sounds:
        if sound > 7:                   # not from a step
            continue
        assert ep.SOUNDS[sound - 1] == MOVES[name]["frames"][step].get("sound"), (name, step, sound)
    started = {name for name, _, _ in game.sounds}
    assert started == {"walk", "run", "turn", "stop"}, f"sounds only from {started}"
    toggles = len(game.m.speaker)
    assert toggles > 100
    game.skip(40)
    assert len(game.m.speaker) == toggles, "not silent standing still"


# What is held, for how many game frames, and the moves that should follow
# (> and < are the way he faces)
RIGHT, LEFT, NOTHING = (1, False), (-1, False), (0, False)
RUN_RIGHT, RUN_LEFT = (1, True), (-1, True)
SCRIPT = (
    (NOTHING, 20, "stand>"),
    (RIGHT, 50, "walk>"),
    (RUN_RIGHT, 50, "walk> run>"),
    (RUN_LEFT, 70, "turn> run<"),
    (LEFT, 40, "run< walk<"),
    (NOTHING, 20, "walk< stand<"),
    (RIGHT, 30, "pivot< walk>"),
    (LEFT, 30, "walk> pivot> walk<"),
    (RUN_RIGHT, 40, "walk< pivot< run>"),
    (NOTHING, 40, "stop> stand>"),
    (RUN_RIGHT, 150, "run> stop> stand>"),          # to the right side
    (RUN_LEFT, 310, "pivot> run< stop< stand<"),    # to the left side
    (RUN_RIGHT, 45, "pivot< run>"),
    (RUN_LEFT, 12, "run> turn>"),
    (NOTHING, 50, "turn> stand<"),                  # let go during the turn
    (NOTHING, 500, None),                           # goes to the idles
    (LEFT, 20, "walk<"),
)


def jump(game, frames, held=1):
    """Press button 0 for some game frames. Returns the moves that followed,
    and (move, step, x, y, hip row) for each game frame."""
    seen, path = [], []
    game.m.button0 = 1
    for i in range(frames):
        if i == held:
            game.m.button0 = 0
        game.skip(1)
        if not seen or seen[-1] != game.move:
            seen.append(game.move)
        step = game.get("stepIndex")
        y = game.y
        hip = ep.bake(MOVES[game.move], MOVES[game.move]["frames"][step])[2]["hip"][1]
        path.append((game.move, step, game.x, y, y + hip))
    game.m.button0 = 0
    return seen, path


def test_jumps(program, labels, png):
    def check(what, path, air, high):
        ys = [y for _, _, _, y, _ in path]
        assert ys[-1] == 120 and max(ys) == 120, f"{what}: feet at {ys[-1]}, lowest {max(ys)}"
        assert air == sum(y < 120 for y in ys), f"{what}: {sum(y < 120 for y in ys)} frames in the air"
        assert high[0] <= 120 - min(ys) <= high[1], f"{what}: {120 - min(ys)} rows high"
        assert "fall" not in [p[0] for p in path], f"{what}: ran out of steps"
        hips = [hip for _, _, _, y, hip in path if y < 120]
        assert max(abs(a - b) for a, b in zip(hips, hips[1:])) <= 4, f"{what}: the body jerks"

    for joystick in (True, False):
        for way in (1, -1):
            for wait in range(0, 16, 3):            # at any point in his stride
                game = Game(program, labels, joystick, flat=True)
                if way < 0:
                    game.hold(-1)
                    game.skip(10)
                game.hold(0)
                game.skip(20 + wait)
                # Held down: only one jump
                seen, path = jump(game, 70, held=60)
                assert [s for s in seen if s != "stand"] == ["jump", "land"], seen
                assert len({p[2] for p in path}) == 1, "standing jump moved sideways"
                check("standing", path, 22, (15, 18))

                game.hold(way)                      # walking: straight up, then walk on
                game.skip(30 + wait)
                seen, path = jump(game, 50)
                assert [s for s in seen if s != "stand"][-4:] == ["walk", "jump", "land", "walk"] or \
                    seen == ["jump", "land", "walk"], seen

                game.hold(way, True)                # running: jump and run on
                game.skip(24 + wait)
                seen, path = jump(game, 45)
                assert [s for s in seen if s != "run"] == ["rjump", "rland"] and seen[-1] == "run", seen
                check("running", path, 22, (15, 18))
                flight = [x for m, _, x, _, _ in path if m == "rjump"]
                assert 40 <= (flight[-1] - flight[0]) * way <= 48, flight

                seen, _ = jump(game, 4)             # let go in the air: stop
                game.skip(6)
                game.hold(0)
                game.skip(50)
                assert game.move == "stand" and game.get("facing") == (0 if way > 0 else 0xFF)
                for name, step, sound in game.sounds:
                    assert ep.SOUNDS[sound - 1] == MOVES[name]["frames"][step].get("sound")
                assert {"jump", "rjump", "land", "rland"} <= {s[0] for s in game.sounds}
                game.check_speed()

    # Into both sides of the screen
    for way, side in ((1, 527), (-1, 32)):
        game = Game(program, labels, flat=True)
        game.hold(way, True)
        while abs(game.x - side) > 30:
            game.skip(1)
        _, path = jump(game, 60)
        assert game.x == side and path[-1][3] == 120

    if png:
        for name, run in (("jump", False), ("rjump", True)):
            game = Game(program, labels, flat=True)
            game.hold(int(run), run)
            game.skip(30)
            game.m.button0 = 1
            strip = set()
            for i, body in enumerate(game.frames(40)):
                if i % 2 == 0:
                    shift = i * 18 + 5 - min(x for x, _ in body)
                    strip |= {(x + shift, y - 70) for x, y in body}
            save_png(png / f"{name}.png", strip, 740, 54)


def test_play(program, labels, png):
    for joystick in (True, False):
        check_sounds(Game(program, labels, joystick, flat=True))
        game = Game(program, labels, joystick, flat=True)
        for number, (held, frames, want) in enumerate(SCRIPT):
            game.hold(*held)
            seen, strip = [], set()
            for i, body in enumerate(game.frames(frames)):
                now = game.move + ("<" if game.get("facing") else ">")
                if not seen or seen[-1] != now:
                    seen.append(now)
                if i < 64 and i % 4 == 0:
                    left = min(x for x, _ in body)
                    strip |= {(x - left + 5 + i * 11, y - 90) for x, y in body}
            where = f"{'joystick' if joystick else 'keyboard'} script line {number}"
            if want is None:
                assert seen[-1][:4] == "idle", f"{where}: {seen}"
            else:
                assert seen == want.split(), f"{where}: expected {want}, got {seen}"
            assert 32 <= game.x <= 527, f"{where}: x = {game.x}"
            if png and joystick:
                save_png(png / f"play{number:02d}.png", strip, 720, 34)
        game.check_speed()
        game.check_quit()
        if joystick:                    # two taps a frame, at about 1/3 and 2/3
            taps = [t // 11 for t in game.m.taps[8:]]
            first, second = taps[0::2], taps[1::2]
            print(f"play: paddle tapped at {min(first)}-{max(first)} "
                  f"and {min(second)}-{max(second)} of 255")
            assert 70 < min(first) and max(first) < 105 and 150 < min(second) and max(second) < 185
    test_jumps(program, labels, png)
    test_frame_time(program, labels)
    print("play: joystick and keyboard scripts, sounds, and jumps, and a game frame that runs over")


def test_frame_time(program, labels):
    """checkFrameTime: a half of a game frame that runs over 1/60 s is counted
    and flashes the mark. (First halves shorter than the blank, which mustn't
    count, are common in the tutorial: frames() checks none are counted.)"""
    game = Game(program, labels)
    game.skip(8)
    game.allow_spills = True
    m, missed = game.m, labels["missedFrames"]
    mark = {(x, FLASH_ROW) for x in range(7)}

    def slow(entry, extra):
        """Run 2 game frames, with extra cycles once at this routine (as if
        it took that much longer)."""
        step, once = m.step, [extra]

        def hooked(pc):
            if pc == labels[entry] and once:
                m.cy += once.pop()
            return step(pc)
        m.step = hooked
        m.main[missed:missed + 2] = bytes(2)
        game.skip(2)
        m.step = step
        return list(m.main[missed:missed + 2])

    # Too long: each half
    for half, entry in enumerate(("animate", "drawBar")):
        got = slow(entry, 12000)
        assert got == [half == 0, half == 1], (entry, got)
        assert mark <= m.pixels(1 + m.page2), "no mark"
    game.skip(10)
    assert not mark & m.pixels(1 + m.page2), "the mark stayed"


def test_vault(game, put, standing_on, png):
    boxes = game.boxes()
    steps = [ep.bake(MOVES["vault"], f)[2] for f in MOVES["vault"]["frames"]]
    for box in boxes:
        top, left, right, base = box
        for way in (1, -1):
            side = left if way > 0 else right
            # Not pressing jump: he stops beside it, running or walking
            for run in (True, False):
                put(side - way * 60, base, way < 0)
                game.hold(way, run)
                game.skip(110)
                assert game.move in ("stand", "idle", "idle2") and standing_on() == base, game.move
                gap = (side - game.x) * way
                assert 9 <= gap <= 25, f"box {box}: stopped {gap} pixels away (run {run})"
                # and from there, vaults it from a standstill
                seen, path = jump(game, 45)
                assert "vault" in seen and (game.x - side) * way > 14, (box, way, run, seen)
                assert standing_on() == base

            # Pressing it at any distance in range, at any point in his stride
            for distance in range(14, 48, 3):
                put(side - way * 64, base, way < 0)
                game.hold(way, True)
                while (side - game.x) * way > distance + 4 and game.move != "stop":
                    game.skip(1)
                seen, path = jump(game, 50)
                where = f"box {box} from {distance} facing {way}: {seen}"
                if "vault" not in seen:
                    assert "stop" in seen or distance < 24, where
                    continue
                assert seen[-1] in ("run", "stop", "stand", "rjump"), where
                flight = [p for p in path if p[0] == "vault"]
                for _, step, x, y, _ in flight:
                    if step in (3, 4):          # hands on top of the box
                        for hand in ("n_hand", "f_hand"):
                            hx = int(x) + steps[step][hand][0] * way
                            hy = int(y) + steps[step][hand][1]
                            assert left - 1 <= hx <= right + 1 and top - 2 <= hy <= top, \
                                f"{where}: step {step} {hand} at {hx},{hy}"
                moved = [(b[2] - a[2]) * way for a, b in zip(flight, flight[1:])]
                assert max(moved[:7]) <= 4.5, f"{where}: dive moves {max(moved[:7])} a frame"
                assert flight[-1][3] == base - 1 and (flight[-1][2] - side) * way > 14, where

    # In the air: onto the top, or into the side and down
    def drop(x, y, speed, left):
        game.m.main[game.labels["moveIndex"]] = NAMES.index("fall")
        game.m.main[game.labels["stepIndex"]] = 0
        game.m.main[game.labels["facing"]] = 0xFF if left else 0
        game.m.main[game.labels["fallSpeed"]] = 0
        game.m.main[game.labels["airSpeed"]] = speed
        game.m.main[game.labels["dropState"]] = 0x80
        game.m.set_word(game.labels["runnerX"], int(x * 16))
        game.m.set_word(game.labels["runnerY"], int(y * 16))

    for top, left, right, base in boxes:
        for x in range(left - 3, right + 4):
            put(left - 40, base)
            drop(x, top - 12, 0, x % 2)
            game.skip(40)
            assert standing_on() == top, f"dropped on box at {x}: on {game.y + 1}"
            game.hold(1 if x % 2 == 0 else -1)      # no room to walk
            game.skip(20)
            assert standing_on() == top
            jump(game, 50)
            assert standing_on() == top
            game.hold(1 if x % 2 == 0 else -1, True)
            game.skip(30)
            assert standing_on() == base, f"running off a box: on {game.y + 1}"
        for way, side, stop in ((1, left, left - 4), (-1, right, right + 5)):
            for height in (1, 2, 3, 4, 5):
                for away in range(5, 12):
                    put(left - 40, base)
                    drop(side - way * away, base - 1 - height, 48, way < 0)
                    for _ in range(40):
                        game.skip(1)
                        assert (stop - game.x) * way >= -0.1,                             f"went into a box at {game.x},{game.y} facing {way}"
                    assert standing_on() == base
    sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "vault" and n <= 7}
    assert sounds == {"runstep", "hand", "land"}, sounds
    print(f"room: vaulted {len(boxes)} boxes both ways")
    if png:
        for way in (1, -1):
            top, left, right, base = boxes[0]
            put((left if way > 0 else right) - way * 58, base, way < 0)
            game.hold(way, True)
            game.skip(6)
            game.m.button0 = 1
            strip = set()
            for i, _ in enumerate(game.frames(48)):
                if i % 4 == 0:
                    lit = game.m.pixels(1 + game.m.page2)
                    strip |= {(x - left + 65 + i // 4 % 4 * 160, y - base + 32 + i // 16 * 36)
                              for x, y in lit if -60 < x - left < 80 and base - 32 <= y <= base}
            game.m.button0 = 0
            save_png(png / f"vault{'R' if way > 0 else 'L'}.png", strip, 640, 108)


def test_rope(program, labels, game, put, standing_on, png):
    def on_rope():
        assert game.move == "ropeup", f"not on a rope: {game.move} at {game.x},{game.y}"
        way = -1 if game.get("facing") else 1
        rope = [r for r in game.ropes() if r[0] == game.x + way * 7]
        assert rope, f"hands not on a rope at {game.x}"
        x, top, bottom = rope[0]
        step = game.get("stepIndex")
        offsets = ep.bake(MOVES["ropeup"], MOVES["ropeup"]["frames"][step])[2]
        hands = sorted(offsets[h] for h in ("n_hand", "f_hand"))
        assert hands[0][0] == 7                     # the hand that grips
        for _, y in hands:
            assert top <= int(game.y) + y <= bottom, f"hand off the rope at row {int(game.y) + y}"

    (x1, top1, bottom1), (x2, top2, bottom2) = game.ropes()

    # From the floor, over a range of positions, and all the way up
    for way in (1, -1):
        for off in range(-11, 12, 2):
            if x1 - way * 7 + off > 208:            # past the end of the floor
                continue
            put(x1 - way * 7 + off, 150, way < 0)
            game.hold(0, up=1)
            game.skip(6)
            on_rope()
        ys = []
        for _ in range(170):
            game.skip(1)
            on_rope()
            ys.append(game.y)
        assert all(b <= a for a, b in zip(ys, ys[1:])) and top1 + 25 <= ys[-1] <= top1 + 32, ys[-1]
        game.hold(0)                                # holds on
        game.skip(20)
        on_rope()
        assert game.y == ys[-1]
        # Leap to each high floor
        for leap in (1, -1):
            put(x1 - way * 7, 150, way < 0)
            game.hold(0, up=1)
            game.skip(170)
            game.hold(leap, True)
            game.skip(2)
            on_rope()
            seen, _ = jump(game, 40)
            assert "rjump" in seen and standing_on() == 62, (seen, game.x, game.y)

    # Too far away
    for off in (-16, 16):
        put(x1 - 7 + off, 150)
        game.hold(0, up=1)
        game.skip(10)
        assert game.move != "ropeup"

    # Slide down to the floor, let go, and slide down the other one
    put(x1 - 7, 150)
    game.hold(0, up=1)
    game.skip(100)
    game.hold(0, up=-1)
    ys = [game.y]
    for _ in range(200):
        if game.move != "ropeup":
            break
        on_rope()
        game.skip(1)
        ys.append(game.y)
    assert all(0 <= b - a <= 2.5 for a, b in zip(ys, ys[1:])), ys
    assert game.move == "land" and standing_on() == 150
    game.hold(0, up=1)
    game.skip(60)
    seen, _ = jump(game, 10)
    assert seen == ["letgo", "fall"] or seen == ["letgo"], seen
    game.hold(0)
    game.skip(40)
    assert standing_on() == 150
    put(x2 - 7, 184)
    game.hold(0, up=1)
    game.skip(90)
    on_rope()
    game.hold(0, up=-1)
    game.skip(110)
    assert standing_on() == 184 and game.move != "ropeup"

    # Up and down a little at a time, flipping sides
    put(x1 - 7, 150)
    game.hold(0, up=1)
    game.skip(80)
    for up in (1, -1, -1, 1) * 6:
        game.hold(0, up=up)
        game.skip(14 if up > 0 else 5)
        on_rope()
        before = game.get("facing")
        game.hold(1 if before else -1)
        game.skip(2)
        on_rope()
        assert game.get("facing") != before

    # The end of a rope that's out of reach of the floor
    a = ROPES
    game.m.main[a], old = 110, game.m.main[a]
    game.m.set_word(a + 7, (110 + 18) * 16)
    game.hold(0, up=-1)
    game.skip(160)
    assert game.move == "ropeup" and 121 <= game.y <= 128, (game.move, game.y)
    jump(game, 30)
    assert standing_on() == 150
    game.m.main[a] = old
    game.m.set_word(a + 7, (old + 18) * 16)

    # Out of the pit, both ways
    for leap in (1, -1):
        put(x2 - 7, 184)
        game.hold(0, up=1)
        game.skip(90)
        assert game.y < 149, game.y
        game.hold(leap, True)
        jump(game, 40)
        assert standing_on() == 150

    # Catch it in the air with running jumps, holding up or down
    caught = {1: 0, -1: 0}
    for way, start, row in ((1, x1 - 80, 112), (-1, x1 + 60, 112), (1, x1 - 40, 150)):
        for away, up in ((a, u) for a in range(20, 46, 3) for u in (1, -1)):
            put(start, row, way < 0)
            game.hold(way, True)
            for _ in range(200):
                if (x1 - game.x) * way <= away:
                    break
                game.skip(1)
            else:
                raise AssertionError(f"stuck at {game.x} running for the rope")
            game.hold(way, True, up=up)
            game.m.button0 = 1
            for _ in range(30):
                game.skip(1)
                game.m.button0 = 0
                if game.move == "ropeup":
                    on_rope()
                    caught[up] += 1
                    y = game.y
                    game.skip(4)
                    assert up > 0 or game.move != "ropeup" or game.y > y, "didn't slide"
                    break
    # Down on the floor does nothing
    put(x1 - 7, 150)
    game.hold(0, up=-1)
    game.skip(20)
    assert game.move == "stand"

    # Still holding up or down after letting go: not again until it's released
    for up in (1, -1):
        put(x1 - 7, 150)
        game.hold(0, up=1)
        game.skip(120)
        game.hold(0, up=up)
        game.skip(3)
        seen, _ = jump(game, 60)
        assert "ropeup" not in seen and standing_on() == 150, (up, seen)
        game.hold(0)
        game.skip(8)
        game.hold(0, up=1)
        game.skip(8)
        on_rope()
    assert min(caught.values()) >= 20, f"caught the rope {caught} times"

    # Keyboard
    keys = Game(program, labels, joystick=False)
    keys.m.set_word(labels["runnerX"], (x1 - 7) * 16)
    keys.m.set_word(labels["runnerY"], 149 * 16)        # on the main floor
    keys.m.main[labels["floorIndex"]] = keys.floor_on(150, 0)
    keys.hold(0, up=1)
    keys.skip(80)
    assert keys.move == "ropeup" and keys.y < 100
    keys.hold(0, up=-1)
    keys.skip(100)
    assert keys.y == 149 and keys.move in ("land", "stand")
    sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "ropeup" and n <= 7}
    assert sounds == {"rope"}, sounds
    print("room: climbed, slid down, let go of, leapt off and caught the ropes")

    if png:
        put(x1 - 7, 150)
        game.hold(0, up=1)
        strip = set()
        for i, body in enumerate(game.frames(170)):
            if i in (4, 8, 12, 16, 20, 24, 60, 100, 140, 168):
                n = (4, 8, 12, 16, 20, 24, 60, 100, 140, 168).index(i)
                lit = game.m.pixels(1 + game.m.page2)
                strip |= {(x - x1 + 30 + n * 64, y) for x, y in lit if abs(x - x1) < 30 and y < 152}
        save_png(png / "rope.png", strip, 640, 152)


def stand_at(game, x, row, left=False):
    """Stand him on the floor (not a box or wall) on this row."""
    labels = game.labels
    index = game.floor_on(row, x, floors_only=True)
    game.hold(0)
    game.m.button0 = 0
    game.m.main[labels["floorIndex"]] = index
    game.m.set_word(labels["runnerX"], round(x * 16))
    game.m.set_word(labels["runnerY"], (row - 1) * 16)
    game.m.main[labels["facing"]] = 0xFF if left else 0
    game.m.main[labels["dropState"]] = 0
    game.m.main[labels["grabDelay"]] = 0
    game.m.main[labels["moveIndex"]] = NAMES.index("stand")
    game.m.main[labels["stepIndex"]] = 0
    saved = game.m.a, game.m.x, game.m.y, game.m.c, game.m.z, game.m.n, game.m.v, game.m.sp
    game.m.call(labels["setPose"])
    (game.m.a, game.m.x, game.m.y, game.m.c, game.m.z, game.m.n, game.m.v, game.m.sp) = saved
    game.skip(3)


def file_offset(labels, address):
    """Where an address (where it runs) is in the program file, which loads
    at $2000 (start2000.cfg)."""
    for segment in ("LEVELS", "MIRROR", "AUXDATA", "CODE"):
        run, size = labels[f"__{segment}_RUN__"], labels[f"__{segment}_SIZE__"]
        if run <= address < run + size:
            return address - run + labels[f"__{segment}_LOAD__"] - 0x2000
    raise ValueError(f"${address:04X} isn't in the program")


def boot(program, labels, **kwargs):
    """A Machine with the program loaded and its startup run: everything is
    where it runs, but nothing else has happened."""
    m = Machine(program, **kwargs)
    pc = 0x2000
    while pc != labels["main"]:
        pc = m.step(pc)
    return m


def with_room(program, labels, room, index=TEST_ROOM):
    """The program with room index replaced by room (a levels.json room). It
    must encode to the same length."""
    old, new = el.encode(ROOMS[index]), el.encode(room)
    assert len(old) == len(new), "with_room: the room must keep its size"
    prog = bytearray(program)
    a = file_offset(labels, labels[el.label(index)])
    prog[a:a + len(new)] = new
    return prog


def wall_game(program, labels, cols=None, top=None):
    """The room with its wall moved to columns cols (first, last) and its top
    on row top."""
    import copy
    room = copy.deepcopy(ROOMS[TEST_ROOM])
    (wall,) = room["walls"]
    assert wall[1] - wall[0] > BOX_HEIGHT
    if top:
        wall[0] = top
        # and the main floor starts after it (a floor can't cross a wall's side)
        floor = room["floors"][room["floors"].index([150, 0, 29])]
        floor[1] = 12
    if cols:
        wall[2:4] = cols
    return Game(with_room(program, labels, room), labels)


def test_ledge(program, labels, png):
    """Climbing the room's wall, and the same wall moved to the left, facing
    the other way."""
    hang = ep.bake(MOVES["climb"], MOVES["climb"]["frames"][2])[2]["n_hand"]
    total = 0

    def run(game, frames, until=None):
        """Returns the moves seen. Checks he's never inside the wall."""
        nonlocal total
        seen = []
        for _ in range(frames):
            game.skip(1)
            total += game.move == "climb"
            check_feet()
            if not seen or seen[-1] != game.move:
                seen.append(game.move)
            if game.move != "climb" and top - 1 < game.y <= base - 1:
                assert not left - 4 < game.x < right + 4.9, f"inside the wall at {game.x},{game.y}"
            if until and until():
                break
        return seen

    def hanging():
        if game.move != "climb" or game.get("stepIndex") != 2:
            return False
        hx = int(game.x) + hang[0] * way
        assert hx == corner and int(game.y) + hang[1] == top - 1, \
            f"hanging with his hand at {hx},{int(game.y) + hang[1]}"
        return True

    def on_top():
        return game.get("dropState") == 0 and game.y == top - 1 and game.move != "climb"

    def on_floor():
        return game.get("dropState") == 0 and game.y == base - 1


    steps = MOVES["wallrun"]["frames"]
    assert sum(f.get("hold", 1) for f in steps[1:4]) * 4 == 12, "WALLRUN_FRAMES in ledge.asm"
    feet = [ep.bake(MOVES["wallrun"], f)[2] for f in steps]

    def check_feet():
        """On the wall run, his feet don't go into the wall."""
        if game.move == "wallrun":
            for foot in ("n_foot", "f_foot"):
                fx = int(game.x) + feet[game.get("stepIndex")][foot][0] * way
                assert (fx - corner) * way <= 0, f"foot at {fx} in the wall at {corner}"

    for cols, way, height in ((None, 1, None), ((1, 9), -1, None), ((1, 9), -1, 46)):
        game = wall_game(program, labels, cols, height and 184 - height)
        (top, left, right, base), = game.walls()
        tall = base - top > 42                              # LEDGE_MAX
        corner = left if way > 0 else right
        side = (corner - 4) if way > 0 else (corner + 5)     # as close as his hips get

        # Up from a standstill, near enough: jump at it, grab, climb
        for away in range(4, 60, 4):
            stand_at(game, side - way * away, base, way < 0)
            game.hold(0, up=1)
            seen = run(game, 120, on_top)
            if away >= 40 or tall:          # LEDGE_RANGE, LEDGE_MAX
                assert set(seen) <= {"stand", "idle", "idle2"} and on_floor(), (away, seen)
                continue
            assert on_top() and (game.x - corner) * way > 7, (away, seen, game.x, game.y)
            assert [m for m in seen if m != "stand"][:2] == ["jump", "climb"], (away, seen)

        # Facing away: nothing
        stand_at(game, side - way * 10, base, way > 0)
        game.hold(0, up=1)
        assert set(run(game, 60)) <= {"stand", "idle", "idle2"} and on_floor()

        # The wall run: running at it, pressing jump anywhere in range. He
        # hangs, then climbs when up is held
        for away in range(16, 64, 3):
            stand_at(game, side - way * (away + 40), base, way < 0)
            game.hold(way, True)
            run(game, 40, lambda: (side - game.x) * way <= away)
            game.m.button0 = 1
            seen = run(game, 2)
            game.m.button0 = 0
            seen += run(game, 60, hanging)
            if "wallrun" not in seen:
                assert away > 30, (away, seen)
                continue
            assert hanging(), (away, seen)
            game.hold(0, up=1)
            seen += run(game, 60, on_top)
            assert on_top() and seen[-1] != "rjump", (away, seen)

        # Running at it holding up
        for away in (30, 60, 90):
            stand_at(game, side - way * away, base, way < 0)
            game.hold(way, True, up=1)
            seen = run(game, 150, on_top)
            ran = "wallrun" in seen or (away < 40 and not tall)    # or jumped from a standstill
            assert on_top() and "climb" in seen and ran, (away, seen, game.x, game.y)
        if tall:
            print(f"room: ran up a {base - top} row wall")
            continue
        for away in (80, 100):
            stand_at(game, side - way * away, base, way < 0)
            game.hold(way, True)
            run(game, 6)
            game.m.button0 = 1
            run(game, 2)
            game.m.button0 = 0
            game.hold(way, True, up=1)
            seen = run(game, 100, on_top)
            assert on_top() and "rjump" in seen, (away, seen, game.x, game.y)

        # Jumping at it without up, walking or from out of range: stopped by
        # it, back on the floor
        for away, running in ((20, False), (90, True)):
            stand_at(game, side - way * away, base, way < 0)
            game.hold(way, running)
            run(game, 4)
            seen, _ = jump(game, 40)
            run(game, 30)
            assert "vault" not in seen and "climb" not in seen and on_floor(), seen
            assert "wallrun" not in seen
            assert -0.1 <= (side - game.x) * way <= 30, game.x

        # A tap of up: he hangs there. Then down or jump lets go, up climbs
        for then in ("down", "jump", "up"):
            stand_at(game, side - way * 12, base, way < 0)
            game.hold(0, up=1)
            run(game, 3)
            game.hold(0)
            run(game, 60)
            assert hanging(), (game.move, game.get("stepIndex"))
            run(game, 30)
            assert hanging()
            if then == "down":
                game.hold(0, up=-1)
                seen = run(game, 4)
                game.hold(0, up=1)              # straight to up: no grabbing it again
            elif then == "jump":
                game.m.button0 = 1
                seen = run(game, 2)
                game.m.button0 = 0
            else:
                game.hold(0, up=1)
                seen = run(game, 60, on_top)
                assert on_top(), seen
                climbed = game.x
                continue
            seen += run(game, 60, on_floor)
            game.hold(0)
            run(game, 10)
            assert "letgo" in seen and on_floor() and game.move in ("land", "stand"), seen

        # Down with his back to the edge, where the climb left him or a little
        # further in: he lowers himself into the hang (the climb backward), and
        # hangs on while down is held. Up climbs back to the same spot
        for back in (0, 6, 14, 18):
            stand_at(game, climbed + way * back, top, way < 0)
            game.hold(0, up=-1)
            seen = run(game, 40, hanging)
            if back > 15:                   # LOWER_RANGE
                assert "lower" not in seen and on_top(), (back, seen)
                continue
            assert hanging() and "lower" in seen, (back, seen)
            run(game, 20)
            assert hanging(), "let go with down still held"
            game.hold(0)
            run(game, 4)
            game.hold(0, up=1)
            seen = run(game, 60, on_top)
            assert on_top() and game.x == climbed, (seen, game.x, climbed)
        # Then down again lets go
        stand_at(game, climbed, top, way < 0)
        game.hold(0, up=-1)
        run(game, 40, hanging)
        game.hold(0)
        run(game, 4)
        game.hold(0, up=-1)
        seen = run(game, 60, on_floor)
        assert "letgo" in seen and on_floor(), seen
        # Facing the edge: nothing
        stand_at(game, climbed, top, way > 0)
        game.hold(0, up=-1)
        seen = run(game, 30)
        assert "lower" not in seen and on_top(), seen
        sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "lower" and n <= 7}
        assert sounds == {"hand", "step"}, sounds

        sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "climb" and n <= 7}
        assert sounds == {"hand", "step"}, sounds
        sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "wallrun" and n <= 7}
        assert sounds == {"runstep", "jump"}, sounds
        game.check_speed()
    print(f"room: climbed the wall facing both ways, and lowered himself from it ({total} game frames on it)")
    if png:
        save_png(png / "ledge.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)


def test_mantle(program, labels, png):
    """Low walls: mantling them every way in, at every height it's for."""
    frames = MOVES["mantle"]["frames"]
    hand = ep.bake(MOVES["mantle"], frames[2])[2]["n_hand"]
    feet = [ep.bake(MOVES["mantle"], f)[2] for f in frames]
    count = 0

    def run(frames, until=None):
        """Returns the moves seen. Checks he's never inside the wall."""
        seen = []
        for _ in range(frames):
            game.skip(1)
            if not seen or seen[-1] != game.move:
                seen.append(game.move)
            y = int(game.y) if game.move == "mantle" else game.y   # (it's drawn on whole rows)
            if top - 1 < y <= base - 1 and game.move != "climb":
                assert not left - 4 < game.x < right + 4.9, f"inside the wall at {game.x},{game.y} ({seen})"
            if game.move == "mantle":
                step = game.get("stepIndex")
                for foot in ("n_foot", "f_foot"):
                    fx = int(game.x) + feet[step][foot][0] * way
                    fy = int(game.y) + feet[step][foot][1]
                    assert fy < top or (fx - corner) * way < 0, f"{foot} in the wall at step {step}"
                if step == 2:
                    hx, hy = int(game.x) + hand[0] * way, int(game.y) + hand[1]
                    assert (hx, hy) == (corner, top - 1), f"hand at {hx},{hy}, not on the corner"
            if until and until():
                break
        return seen

    def on_top():
        return game.get("dropState") == 0 and game.y == top - 1 and game.move != "mantle"

    def on_floor():
        return game.get("dropState") == 0 and game.y == base - 1

    def mantled(seen):
        return on_top() and "mantle" in seen and "climb" not in seen

    for cols, way in ((None, 1), ((1, 9), -1)):
        for height in (9, 10, 13, 20, 26, 27):
            game = wall_game(program, labels, cols, 184 - height)
            (top, left, right, base), = game.walls()
            corner = left if way > 0 else right
            side = (corner - 4) if way > 0 else (corner + 5)     # as close as his hips get
            low = 10 <= height <= 26                            # MANTLE_MIN, MANTLE_MAX

            # Up from a standstill
            for away in range(0, 44, 4):
                stand_at(game, side - way * away, base, way < 0)
                game.hold(0, up=1)
                seen = run(120, on_top)
                if height == 27 and away < 40:                  # a ledge (LEDGE_RANGE)
                    assert "climb" in seen and "mantle" not in seen, (height, away, seen)
                elif not low or away >= 32:                     # MANTLE_RANGE
                    assert set(seen) <= {"stand", "idle", "idle2"} and on_floor(), (height, away, seen)
                else:
                    assert mantled(seen) and [m for m in seen if m != "stand"][0] == "mantle", (height, away, seen)
                    count += 1
            if not low:
                continue

            # Jump from a standstill, walking and running at it
            for away, speed in ((10, None), (20, False), (40, True), (60, True)):
                stand_at(game, side - way * away, base, way < 0)
                if speed is not None:
                    game.hold(way, speed)
                    run(40, lambda: (side - game.x) * way <= 24)
                game.m.button0 = 1
                seen = run(2)
                game.m.button0 = 0
                game.hold(0)
                seen += run(60, on_top)
                assert mantled(seen), (height, away, speed, seen)
                count += 1

            # A running jump from further away with up held: mantles in the air
            stand_at(game, side - way * 110, base, way < 0)
            game.hold(way, True)
            run(4)
            game.m.button0 = 1
            run(2)
            game.m.button0 = 0
            game.hold(way, True, up=1)
            seen = run(120, on_top)
            assert mantled(seen) and "rjump" in seen, (height, seen)
            sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "mantle" and n <= 7}
            assert sounds == {"jump", "hand", "step"}, sounds
            game.check_speed()
    print(f"room: mantled walls of 10 to 26 rows facing both ways, {count} times")
    if png:
        save_png(png / "mantle.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)


def test_drops(program, labels, png):
    """Long drops: a crouch that lasts longer the further he fell, or a roll
    with down held, which keeps him running."""
    game = Game(program, labels)

    def drop(x, row, way, down=False, until=None):
        """Run off the edge: returns (lowest row, rows fallen, game frames
        crouching, moves seen after landing)."""
        stand_at(game, x, row, way < 0)
        game.hold(way, True)
        top = game.y
        while game.get("dropState") == 0:
            game.skip(1)
        while game.get("dropState"):
            top = min(top, game.y)
            if down and game.y > 160:
                game.hold(way, True, up=-1)
            game.skip(1)
        landed, seen, crouch = game.y, [], 0
        game.hold(way, True)
        for _ in range(60):
            if not seen or seen[-1] != game.move:
                seen.append(game.move)
            crouch += game.move == "roll" and bool(game.get("crouching"))
            if game.move == "roll" and not game.get("crouching"):
                assert game.get("stepIndex") > 0
            game.skip(1)
        return landed + 1, landed - top, crouch, seen

    # Crouching: 15 game frames at 20 rows, 1 more every 2 rows, at most 30
    for x, row, way in ((200, 150, 1), (240, 150, -1), (150, 62, 1), (230, 112, -1)):
        to, fell, crouch, seen = drop(x, row, way)
        want = 0 if fell < 20 else min(30, 15 + int(fell - 20) // 2)
        assert abs(crouch - want) <= 1, f"fell {fell} rows from {row} to {to}: crouched {crouch} frames, not {want}"
        assert seen[0] == ("roll" if want else "rland") and "run" in seen, seen

    # Rolling: no crouch, and he keeps running. Not into a box
    to, fell, crouch, seen = drop(240, 150, -1, down=True)
    assert fell > 20 and crouch == 0 and seen[:2] == ["roll", "run"], seen
    to, fell, crouch, seen = drop(200, 150, 1, down=True)      # the box on the bottom floor
    assert fell > 20 and crouch == 0 and "roll" not in seen, seen
    sounds = {ep.SOUNDS[n - 1] for _, _, n in game.sounds if n > 7}
    assert "thud" in sounds, sounds
    game.check_speed()
    print("room: crouched after long drops, and rolled")


def test_room(program, labels, png):
    # The tall rope within reach of the main floor, whatever the room has now
    import copy
    room = copy.deepcopy(ROOMS[TEST_ROOM])
    room["ropes"][0][2] = 132
    room_program, program = program, with_room(program, labels, room)
    game = Game(program, labels)
    floors = game.floors()
    assert floors[0] == (184, 0, 559)

    def put(x, row, left=False):
        """Stand him on the floor on this row."""
        index = game.floor_on(row, x)
        game.hold(0)
        game.m.main[labels["floorIndex"]] = index
        game.m.set_word(labels["runnerX"], x * 16)
        game.m.set_word(labels["runnerY"], (row - 1) * 16)
        game.m.main[labels["facing"]] = 0xFF if left else 0
        game.m.main[labels["dropState"]] = 0
        game.m.main[labels["moveIndex"]] = NAMES.index("stand")
        game.m.main[labels["stepIndex"]] = 0
        # What setPose would do, without disturbing the program
        saved = game.m.a, game.m.x, game.m.y, game.m.c, game.m.z, game.m.n, game.m.v, game.m.sp
        game.m.call(labels["setPose"])
        (game.m.a, game.m.x, game.m.y, game.m.c, game.m.z, game.m.n, game.m.v, game.m.sp) = saved
        game.skip(3)

    def standing_on():
        assert game.get("dropState") == 0, game.move
        return game.y + 1

    # Walking stops at both ends of every floor, running goes off them
    for row, left, right in floors:
        for way in (1, -1):
            edge = right if way > 0 else left
            if edge in (0, 559):
                continue
            for offset in (30, 33, 37):
                put(edge - way * offset, row, way < 0)
                game.hold(way)
                game.skip(120)
                assert game.move in ("stand", "idle", "idle2") and standing_on() == row, \
                    f"walk to {edge} on {row}: {game.move} at {game.x},{game.y}"
                assert 7 <= abs(edge + (way > 0) - game.x) <= 9, (edge, game.x)
                game.hold(way, True)                # now run off it
                seen = []
                for _ in range(60):
                    game.skip(1)
                    if not seen or seen[-1] != game.move:
                        seen.append(game.move)
                    if "rjump" in seen and game.get("dropState") == 0:
                        break
                runs_on = "rjump" if game.x in (32, 527) else "rland"
                if standing_on() - row > 20:        # a long drop: he crouches
                    runs_on = "roll"
                assert standing_on() > row and seen[-1] == runs_on, (edge, row, seen, game.x, game.y)

    # Braking and turning near an edge don't take him off it
    for offset in range(20, 60, 3):
        for then in (0, -1):
            put(200 - offset, 150)
            game.hold(1, True)
            while game.x < 190 and game.get("dropState") == 0:
                game.skip(1)
            if game.move == "run":
                game.hold(then, True)
                game.skip(12)
                if game.move in ("stop", "turn", "stand"):
                    assert standing_on() == 150

    # Over the pit: pressing jump anywhere in the last stride
    made = []
    for early in range(0, 24, 2):
        put(160, 150)
        game.hold(1, True)
        while game.x < 208 - early:
            game.skip(1)
        jump(game, 40)
        made.append(standing_on() if game.get("dropState") == 0 else 0)
    assert made[:5] == [150] * 5, f"pit: {made}"
    print(f"room: crossed the pit from {2 * made.count(150)} pixels before the edge or closer")

    # The way back up from the bottom, and on to the top floor
    for row, x, to in ((150, 430, 138), (138, 405, 125), (125, 362, 112)):
        put(x, row)
        jump(game, 60)
        assert standing_on() == to, f"jumping from {row}: on {game.y + 1}"
    # The same steps with running jumps
    for row, x, way, to in ((150, 360, 1, 138), (150, 485, -1, 138),
                            (138, 440, -1, 125), (125, 405, -1, 112)):
        put(x, row, way < 0)
        game.hold(way, True)
        game.skip(5)
        seen, _ = jump(game, 34)
        assert "rjump" in seen and standing_on() == to, f"running jump from {row}: on {game.y + 1}"
    put(225, 112, True)
    game.hold(-1, True)
    game.skip(5)
    jump(game, 40)
    assert standing_on() == 112, f"top gap: on {game.y + 1}"
    game.check_speed()

    test_vault(game, put, standing_on, png)
    test_rope(program, labels, game, put, standing_on, png)
    game.check_speed()
    test_ledge(room_program, labels, png)
    test_mantle(room_program, labels, png)
    test_drops(room_program, labels, png)

    # Random play: frames() checks the picture, and he must always be in the
    # air or on a floor
    game = Game(room_program, labels)
    rng = random.Random(2)
    visited = set()
    vaults = climbs = ledges = 0
    boxes = game.blocks()
    tops = [(top, left - 4, right + 4) for top, left, right, _ in game.boxes()]
    for turn in range(540):
        if turn % 20 == 0:              # start from each floor in turn
            row, left, right = floors[turn // 20 % len(floors)]
            game.m.button0 = 0
            while True:                     # not in a box
                x = max(32, min(527, rng.randrange(left, right)))
                if not any(top < row < base + 1 and bl - 10 < x < br + 11
                           for top, bl, br, base in boxes):
                    break
            put(x, row, rng.random() < 0.5)
        game.hold(rng.choice((-1, -1, 0, 1, 1)), rng.random() < 0.8, rng.choice((-1, 0, 1, 1, 1)))
        game.m.button0 = rng.random() < 0.5
        for _ in range(rng.randrange(1, 25)):
            game.skip(1)
            lowest = 186 if game.move == "vault" else 183  # tucked, the root is below the floor
            assert 32 <= game.x <= 527 and 30 < game.y <= lowest, (game.x, game.y, game.move)
            if game.move == "vault":
                vaults += 1
                continue
            if game.move == "ropeup":
                climbs += 1
                continue
            if game.move in ("climb", "wallrun"):
                ledges += 1
                continue
            for top, left, right, base in boxes:
                assert not (left - 4 < game.x < right + 5 and top - 1 < game.y <= base - 1), \
                    f"inside a box at {game.x},{game.y} ({game.move})"
            if game.get("dropState") == 0:
                on = [f for f in floors + tops if f[0] == game.y + 1 and f[1] <= game.x < f[2] + 1]
                assert on, f"standing on nothing at {game.x},{game.y} ({game.move})"
                visited.add(on[0])
    game.check_speed()
    print(f"room: random play stood on {len(visited)} of "
          f"{len(floors) + len(tops)} floors and boxes, {vaults} game frames of vaulting, "
          f"{climbs} on ropes, {ledges} on ledges")
    if png:
        save_png(png / "room.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)


def picture(game, exit_open, plate_down, bar):
    """Everything that should be on the screen, with bar pixels of time left."""
    lit = set(game.floor_pixels())
    lit |= {(x, y) for x in range(bar) for y in range(3)}
    for y in range(EXIT_ROW - EXIT_HEIGHT, EXIT_ROW):
        if y == EXIT_ROW - EXIT_HEIGHT or (y % 2 == 0 and not exit_open):
            lit |= {(x, y) for x in range(EXIT_X, EXIT_X + 21)}
        else:
            lit |= {(EXIT_X, y), (EXIT_X + 20, y)}
    for y in range(PLATE_ROW - 2 + plate_down, PLATE_ROW):
        lit |= {(x, y) for x in range(PLATE_X, PLATE_X + 14)}
    anim = MOVES[game.move]
    frame = anim["frames"][game.get("stepIndex")]
    return lit | figure(ep.bake(anim, frame)[2], frame.get("front"),
                        int(game.x), int(game.y), game.get("facing") != 0)


def tick_pixels(game):
    """The best time's tick under the time bar: where the bar ends after the
    room's best time (course.asm's setTick)."""
    labels, m = game.labels, game.m
    room = game.get("roomIndex")
    best = m.main[labels["bestLo"] + room] + 256 * m.main[labels["bestHi"] + room]
    if not m.word(labels["timeFrames"]) or best == 0xFFFF:
        return set()
    x = max(0, 559 - (best * m.word(labels["barSpeed"]) >> 8))
    return {(x, TICK_ROW), (x, TICK_ROW + 1)}


def check_picture(game, where, bar=None):
    """He must have been still for a few frames."""
    if bar is None:
        bar = game.get("barCols") * 7 + game.get("barPixels")
    want = picture(game, bool(game.get("exitOpen")), int(game.get("plateDown") != 0), bar) | tick_pixels(game)
    for _ in range(2):                              # both pages
        got = game.m.pixels(1 + game.m.page2)
        wrong = {p for p in got ^ want if p[1] > 2 or not game.get("timerOn")}
        assert not wrong, f"{where}: {len(wrong)} wrong pixels, such as {sorted(wrong)[:4]}"
        game.skip(1)


def test_course(program, labels, png):
    def place(x, row):
        game.m.main[labels["floorIndex"]] = game.floor_on(row, x)
        game.hold(0)
        game.m.set_word(labels["runnerX"], x * 16)
        game.m.set_word(labels["runnerY"], (row - 1) * 16)
        game.skip(4)

    def started(since):
        return ["tune" if n >= 99 else ep.SOUNDS[n - 1] for _, _, n in game.sounds[since:] if n > 7]

    game = Game(program, labels)
    game.skip(4)
    assert not game.get("timerOn") and not game.get("exitOpen")
    check_picture(game, "at the start", 0)

    # The exit does nothing while it's shut
    place(EXIT_X + 10, EXIT_ROW)
    assert not started(0)
    check_picture(game, "in front of the shut exit", 0)
    game.m.key = KEY_SPACE
    game.skip(4)
    assert (game.x, game.y) == START

    # Walk onto the plate, let the time run out, and start again
    game.hold(1)
    while not game.get("timerOn"):
        game.skip(1)
    assert PLATE_X <= game.x < PLATE_X + 14 and started(0) == ["open"]
    game.hold(0)
    frames, last, sounds = 0, 560, len(game.sounds)
    game.skip(20)
    check_picture(game, "on the plate")
    frames = 22
    while game.get("timerOn"):
        game.skip(1)
        frames += 1
        bar = game.get("barCols") * 7 + game.get("barPixels")
        if game.get("timerOn"):
            assert 0 <= last - bar <= 1 or frames == 23, (last, bar)
            for page in (1, 2):
                top = {x for x, y in game.m.pixels(page) if y < 3} if frames % 100 < 2 else None
                assert top is None or len(top) - bar in (0, 1, 2) and (not top or max(top) == len(top) - 1)
        last = bar
    assert abs(frames - COURSE_FRAMES) <= 3, f"the time lasted {frames} game frames"
    heard = started(sounds)
    assert heard == ["dum1", "dum2", "slam"], heard
    dums = [i for i, (_, _, n) in enumerate(game.sounds) if n > 7][-3:]
    assert not game.get("exitOpen")
    game.skip(60)
    check_picture(game, "after time ran out", 0)
    game.hold(1)                                    # off it and back on
    game.skip(40)
    assert not game.get("plateDown")
    game.hold(-1)
    while not game.get("timerOn"):
        game.skip(1)
    game.hold(0)
    game.skip(30)
    check_picture(game, "started again")

    # Stepping on it again partway through starts again
    game.skip(200)
    game.hold(-1)
    game.skip(40)
    low = game.get("barCols")
    game.hold(1)
    while not game.get("plateDown"):
        game.skip(1)
    assert game.get("barCols") >= 79 > low

    # Reach the exit: the bar stops
    sounds = len(game.sounds)
    game.skip(50)
    place(EXIT_X + 10, EXIT_ROW)
    assert not game.get("timerOn") and game.get("exitOpen") and started(sounds) == ["tune"]
    bar = game.get("barCols")
    moves = []
    for _ in range(110):                # he cheers, then stands
        game.skip(1)
        moves.append(game.move)
    assert "cheer" in moves and moves[-1] == "stand", moves
    assert game.get("barCols") == bar > 60
    check_picture(game, "at the exit")

    # Space, from anywhere
    game.m.key = KEY_SPACE
    game.skip(6)
    assert (game.x, game.y) == START and not game.get("timerOn") and not game.get("exitOpen")
    check_picture(game, "after Space", 0)
    # and to the viewer and back while it's running
    place(PLATE_X + 5, PLATE_ROW)
    assert game.get("timerOn")
    game.press(KEY_TAB)
    assert not {p for p in game.m.pixels(1 + game.m.page2) if p[1] < 3}
    game.press(KEY_TAB)
    game.skip(4)
    check_picture(game, "back from the viewer", 0)
    print("course: plate, timer, exit and Space")

    # Run the course, like a player would
    game = Game(program, labels)
    frames = 0

    def go(direction, until, up=0, jump=False, limit=400):
        nonlocal frames
        game.hold(direction, True, up)
        for i in range(limit):
            game.m.button0 = int(jump and i < 2)
            if until():
                game.m.button0 = 0
                return
            game.skip(1)
            frames += bool(game.get("timerOn"))
        raise AssertionError(f"course: stuck at {game.x},{game.y} ({game.move})")

    def on(row):
        return lambda: game.get("dropState") == 0 and game.y == row - 1 and game.move != "vault"

    go(1, lambda: game.move == "ropeup", up=1)                 # the rope in the pit
    go(0, lambda: game.y < 142, up=1)
    go(1, lambda: on(150)() and game.x > 238, jump=True)        # leap onto the main floor
    go(1, lambda: game.x > 266)
    go(1, lambda: on(150)() and game.x > 325, jump=True)        # box
    go(1, lambda: game.x > 366)
    go(1, on(138), jump=True)
    go(1, lambda: game.x > 420)
    go(-1, lambda: game.get("facing") and game.move == "run")
    go(-1, on(125), jump=True)
    go(-1, on(112), jump=True)
    go(-1, lambda: game.x < 334)
    go(-1, lambda: on(112)() and game.x < 277, jump=True)       # box
    go(-1, lambda: game.x < 222)
    go(-1, lambda: game.move == "ropeup", up=1, jump=True)      # catch the rope
    go(0, lambda: game.y < 55, up=1)
    go(-1, on(62), jump=True)
    go(-1, lambda: not game.get("timerOn"))
    assert game.get("exitOpen"), "ran out of time"
    # Still running: he stops, cheers (whatever's held), then runs on
    moves = []
    game.hold(-1, True)
    for _ in range(140):
        game.skip(1)
        if not moves or moves[-1] != game.move:
            moves.append(game.move)
    cheer = moves.index("cheer")
    assert moves[cheer - 1:cheer + 3] == ["stop", "cheer", "stand", "run"] and moves.count("cheer") == 1, moves
    game.check_speed()
    print(f"course: finished in {frames / 30:.1f} of {COURSE_FRAMES // 30} seconds")
    if png:
        save_png(png / "course.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)


def room_game(program, labels, room):
    """A game playing room (a levels.json room no bigger than the test room)."""
    prog, data = bytearray(program), el.encode(room)
    assert len(data) <= len(el.encode(ROOMS[TEST_ROOM]))
    a = file_offset(labels, labels[el.label(TEST_ROOM)])
    prog[a:a + len(data)] = data
    return Game(prog, labels)


def test_reach(program, labels):
    """The jumps and falls, frame by frame, against the editor's model of them
    (PHYS and flight() in editor.html), which draws the reach preview."""
    text = (ROOT / "tools/editor.html").read_text(encoding="utf-8")
    phys = {k: int(v) for k, v in re.findall(r"(\w+): (\d+)", re.search(r"const PHYS = \{(.*?)\}", text).group(1))}

    def model(speed, forward, frames):
        """Each frame's (dx, dy) in pixels and rows, as flight() has them."""
        v, out = -speed, []
        for _ in range(frames):
            if v < phys["maxFall"]:
                v += phys["gravity"]
            out.append((phys["forward"] / 16 if forward else 0, v / 16))
        return out

    def flown(start):
        """Each game frame's move in the air, until he lands."""
        game = room_game(program, labels, {"name": "REACH", "start": [60, 100, 1],
                                           "floors": [[100, 0, 30], [184, 0, 79]]})
        moves, last = [], None
        for i in range(300):
            start(game, i)
            game.skip(1)
            if game.get("dropState") & 0x80:
                if last:
                    moves.append((game.x - last[0], game.y - last[1]))
                last = (game.x, game.y)
            elif last:
                return moves                # (landing is the frame after)
        raise AssertionError("never landed")

    def standing(game, i):
        game.m.button0 = int(i == 2)

    def running(game, i):
        game.hold(1, run=True)
        game.m.button0 = int(game.x >= 200 and not game.get("dropState"))

    def runoff(game, i):
        game.hold(1, run=True)

    for name, start, speed, forward in (("standing jump", standing, phys["jumpSpeed"], False),
                                        ("running jump", running, phys["jumpSpeed"], True),
                                        ("running off", runoff, 0, True)):
        got = flown(start)
        # The frame he leaves the floor isn't in got; the model may start a frame earlier
        want = model(speed, forward, len(got) + 1)
        assert got in (want[:-1], want[1:]), f"{name}: {got[:5]}... in the game, {want[:5]}... in the editor"

    # The highest floor a jump lands on (JUMP_ROWS in the editor works it out from PHYS)
    for rows, lands in ((16, True), (17, False)):
        game = room_game(program, labels, {"name": "REACH", "start": [60, 150, 1],
                                           "floors": [[150 - rows, 4, 12], [150, 0, 30], [184, 0, 79]]})
        for i in range(40):
            game.m.button0 = int(i == 2)
            game.skip(1)
        assert (game.y == 149 - rows) == lands, f"standing jump to a floor {rows} rows up: on row {game.y + 1}"
    print("reach: the jumps and falls match the editor's, and he jumps onto floors 16 rows up")
    test_lache(program, labels, text, phys)
    test_kick(program, labels, text, phys)


def test_lache(program, labels, text, phys):
    """Bars: the catch, the three releases and the drop against the editor's
    LACHE (and the poses), down to pass one, and a chain of two."""
    lache = re.search(r"const LACHE = (\{.*?\]\});", text, re.S).group(1)
    lache = json.loads(re.sub(r"(\w+):", r'"\1":', lache))
    # The poses agree: his hand from the root at Catch and at each release step
    offsets = [ep.bake(MOVES["lache"], f)[2]["n_hand"] for f in MOVES["lache"]["frames"]]
    assert offsets[0] == (lache["catchX"], -lache["catchY"]), offsets[0]
    for step, rel in enumerate(lache["release"], 1):
        assert (rel["x"], rel["y"]) == (-offsets[step][0], -offsets[step][1]), (step, rel, offsets[step])

    floor_row, bar_row, bar_col = 150, 108, 17
    bar_x = bar_col * 7 + 3
    start_x = bar_x - lache["catchX"]

    def game(bars, down=False):
        room = {"name": "BARS", "start": [start_x, floor_row, 1],
                "floors": [[floor_row, 0, 40], [184, 0, 79]], "bars": bars}
        g = room_game(program, labels, room)
        if down:
            g.hold(0, up=-1)
        return g

    def run(g, presses, frames=140):
        """Jump straight up; press when at these steps of the swing, one per
        catch. Each frame's (move, step, x, y)."""
        out, presses, caught = [], list(presses), 0
        for i in range(frames):
            in_swing = g.move == "lache"
            want = presses[0] if presses and in_swing else None
            g.m.button0 = int(i == 2 or (want is not None and g.get("stepIndex") == want))
            if g.m.button0 and in_swing:
                presses.pop(0)
            g.skip(1)
            out.append((g.move, g.get("stepIndex"), g.x, g.y))
        return out

    def model(rel, frames):
        """(dx, dy) each frame after letting go, as flightFrom has it."""
        v, out = -rel["up"], []
        for _ in range(frames):
            if v < phys["maxFall"]:
                v += phys["gravity"]
            out.append((rel["fwd"] / 16, v / 16))
        return out

    # The catch: from a standing jump, his hips just where the editor puts them
    path = run(game([[bar_row, bar_col]]), [])
    catch = next(p for p in path if p[0] == "lache")
    assert catch[2:] == (bar_x - lache["catchX"], bar_row + lache["catchY"]), catch
    # No press: he swings back and drops, and doesn't catch it again
    moves = [m for k, (m, *_) in enumerate(path) if k == 0 or path[k - 1][0] != m]
    assert moves[moves.index("lache"):] == ["lache", "letgo", "fall", "land", "stand"], moves

    # Each release: from where the poses leave him, on the editor's arc
    for step, rel in enumerate(lache["release"], 1):
        path = run(game([[bar_row, bar_col]]), [step])
        k = next(k for k, p in enumerate(path) if p[0] == "letgo")
        assert path[k - 1][:2] == ("lache", step), path[k - 1]
        assert path[k - 1][2:] == (bar_x + rel["x"], bar_row + rel["y"]), (rel, path[k - 1])
        air = [p for p in path[k - 1:] if p[0] in ("lache", "letgo", "fall")]
        got = [(b[2] - a[2], b[3] - a[3]) for a, b in zip(air, air[1:])]
        assert got == model(rel, len(got)), f"{rel['name']}: {got[:4]}... in the game, {model(rel, 4)}... in the editor"

    # Down held: no catch
    path = run(game([[bar_row, bar_col]], down=True), [], 60)
    assert "lache" not in {p[0] for p in path}

    # A chain: a second bar where the on-time arc meets it (as flightFrom finds it)
    on_time = lache["release"][1]
    x, y, v, second = (bar_x + on_time["x"]) * 16, (bar_row + on_time["y"]) * 16, -on_time["up"], None
    for _ in range(60):
        prev_y = y
        x += on_time["fwd"]
        if v < phys["maxFall"]:
            v += phys["gravity"]
        y += v
        hy = (bar_row + lache["catchY"]) * 16
        if v > 0 and prev_y < hy <= y:              # coming down through the catch height
            second = round((x / 16 + lache["catchX"] - 3) / 7)
            break
    chain = game([[bar_row, bar_col], [bar_row, second]])
    path = run(chain, [2, 2], 200)
    chain.check_speed()
    moves = [m for k, (m, *_) in enumerate(path) if k == 0 or path[k - 1][0] != m]
    assert moves.count("lache") == 2, (second, moves)
    print(f"reach: bars caught where the editor says, the three releases on its arcs, a chain of two "
          f"(columns {bar_col} and {second}), and down passes them")


def test_kick(program, labels, text, phys):
    """The wall kick against the editor's KICK: its path frame by frame, the
    foot on the wall, the press window (KICK_EARLY before touching it to
    KICK_LATE after, and a fresh press), one kick until he lands, and the side
    of the wall it needs."""
    kick = re.search(r"const KICK = (\{.*?\});", text, re.S).group(1)
    kick = json.loads(re.sub(r"(\w+):", r'"\1":', kick))
    side = 50 * 7                                   # the wall's left side
    room = {"name": "KICKS", "start": [200, 144, 1], "floors": [[144, 0, 79]], "walls": [[40, 144, 50, 79]]}

    def run(press=None, hold=False, frames=70, take_off=322):
        """A running jump at the wall (it hits near the top of the jump),
        pressing jump again at frame press (or holding it all along). Each
        frame's (move, step, x, y, wallTouch, facing, figure)."""
        g = room_game(program, labels, room)
        g.hold(1, run=True)
        while g.x <= take_off:
            g.skip(1)
        path = []
        for i in range(frames):
            g.m.button0 = int(i < 2 or (hold and g.get("dropState")) or i == press)
            body = next(g.frames(1))
            path.append((g.move, g.get("stepIndex"), g.x, g.y, g.get("wallTouch"), g.get("facing"), body))
        return path

    dry = run()
    contact = next(i for i, p in enumerate(dry) if p[4])
    assert not any(p[0] == "kick" for p in dry)
    # The window
    kicked = [d for d in range(-6, 9) if any(p[0] == "kick" for p in run(contact + d))]
    assert kicked == list(range(-4, 7)), f"kicks from presses at {kicked}, not 4 game frames before touching the wall to 6 after"
    assert not any(p[0] == "kick" for p in run(hold=True)), "a press held from the jump kicked"

    # The path: Plant with the foot on the wall, the Push step's motion, then the flight
    path = run(contact + 1)
    x0, y0 = path[contact][2:4]
    k = next(i for i, p in enumerate(path) if p[0] == "kick")
    plant = path[k + 1][6]                          # (the page shown lags a game frame)
    assert path[k + 1][:2] == ("kick", 0) and max(x for x, y in plant) == side - 1, \
        f"the Plant's foot isn't on the wall: {max(x for x, y in plant)}, the side is {side}"
    p = next(i for i, q in enumerate(path) if q[:2] == ("kick", 1))
    assert (path[p][2] - x0, path[p][3] - y0) == (-(kick["back"] + kick["pushX"] / 16), kick["pushY"] / 16), (path[p], x0, y0)
    air = [q for q in path[p:] if q[0] in ("kick", "rjump", "fall")]
    got = [(b[2] - a[2], b[3] - a[3]) for a, b in zip(air, air[1:])]
    v, want = -kick["up"], []
    for _ in got:
        if v < phys["maxFall"]:
            v += phys["gravity"]
        want.append((-kick["away"] / 16, v / 16))
    assert got == want, f"the kick: {got[:4]}... in the game, {want[:4]}... in the editor"
    assert path[p + kick["quiet"]][5] == 0xFF, "not facing away after the Push"
    rise = y0 + kick["pushY"] / 16 - min(q[3] for q in path[p:])

    def flying(rm, x, row, speed, up):
        """In the air at x (feet on row), going right at speed and up at up."""
        g = room_game(program, labels, rm)
        g.skip(4)
        m = g.m
        m.set_word(labels["runnerX"], x * 16)
        m.set_word(labels["runnerY"], (row - 1) * 16)
        for name, value in (("airSpeed", speed), ("fallSpeed", -up & 255), ("dropState", 0x80), ("facing", 0)):
            m.main[labels[name]] = value
        return g

    # One kick: between two walls, the second can't be kicked off
    shaft = dict(room, start=[320, 144, 1], walls=[[40, 144, 38, 43], [40, 144, 50, 79]])
    g = flying(shaft, 336, 120, 32, 16)
    touched = []
    for i in range(80):
        g.m.button0 = int(g.get("wallTouch") > 0 and not g.m.button0)
        g.skip(1)
        touched.append((g.move, g.x, g.get("wallTouch"), g.get("kickUsed")))
    moves = [q[0] for i, q in enumerate(touched) if i == 0 or touched[i - 1][0] != q[0]]
    assert moves.count("kick") == 1 and min(q[1] for q in touched) < 44 * 7 + 5, moves
    assert g.get("dropState") == 0 and g.get("kickUsed") == 0, "he can't kick again after landing"

    # A rope (and so on) gives the kick back: up beside one after kicking
    roped = dict(room, ropes=[[44, 60, 140]])
    g = flying(roped, 300, 120, 0, 0)
    g.m.main[labels["kickUsed"]] = 0x80
    g.hold(0, up=1)
    for _ in range(60):
        g.skip(1)
        if g.move == "ropeup":
            break
    g.skip(1)
    assert g.move == "ropeup" and g.get("kickUsed") == 0, "catching a rope doesn't give the kick back"
    g.hold(0)

    # The side: at least KICK_SIDE rows of it above his feet
    low = dict(room, walls=[[130, 144, 50, 79]])
    for below, ok in ((5, False), (8, True)):
        g = flying(low, 340, 130 + below, 32, 0)
        seen = 0
        for _ in range(4):
            g.skip(1)
            seen |= g.get("wallTouch")
        assert bool(seen) == ok, f"feet {below} rows below the top: {'no ' if ok else ''}kick"
    print(f"reach: the wall kick on the editor's path (rising {rise:.1f} rows), its press window, one kick "
          f"(until he lands or catches something), and the side it needs")


def test_title(program, labels, png):
    """The title screen: the name in the box, PRESS [ TO START typed out after
    10 seconds, the joystick doing nothing, the demo (twice, as it loops), and
    going to the menu with a button or any key (Tab too: the viewer is only
    from the test room)."""
    import font
    title = ROOMS[[room["name"] for room in ROOMS].index("TITLE")]
    home = (title["start"][0], title["start"][1] - 1)
    (top, base, left_col, _), (_, _, right_col, _) = title["walls"]
    left_line, right_line = left_col * 7 + 3, right_col * 7 + 3     # thin walls
    grab = ep.bake(MOVES["climb"], MOVES["climb"]["frames"][1])[2]["n_hand"][0]
    hang = ep.bake(MOVES["climb"], MOVES["climb"]["frames"][2])[2]["n_hand"][0]
    press = font.draw("PRESS [ TO START", 2, 7)
    press_delay, press_rate = 10 * 30, 4                    # title.asm

    game = TitleGame(program, labels)
    lit = game.m.pixels(1 + game.m.page2)
    assert font.draw("D.H.G.", 2, 1, double=True, thin=True) | font.draw("RUNNER", 2, 2, double=True) <= lit
    assert game.move == "idle" and (game.x, game.y) == home, (game.move, game.x, game.y)

    # The joystick doesn't move him (and doesn't start the game)
    game.hold(1, True, up=1)
    game.skip(60)
    assert game.get("onTitle") and (game.x, game.y) == home and game.move in ("idle", "idle2", "stand")
    game.hold(0)

    # The press line: nothing, then a letter every few game frames. Drawing
    # one makes that game frame slow
    frames = 64
    game.skip(press_delay - 5 - frames)
    assert not {p for p in game.m.pixels(1 + game.m.page2) if p[1] >= PRESS_TOP}
    start = len(game.m.flips)
    game.skip(5 + 16 * press_rate + 4)
    game.slow |= set(range(start, len(game.m.flips) + 1))
    shown = {p for p in game.m.pixels(1 + game.m.page2) if p[1] >= PRESS_TOP}
    assert shown == press, "PRESS [ TO START"
    clicks = [n for move, _, n in game.sounds if n == 1]
    assert len(clicks) == 13, f"{len(clicks)} clicks for 13 letters"

    # The demo, twice: it starts from wherever the last left him
    def tour():
        seen, stops = [], {}
        while not game.get("demoOn"):
            game.skip(1)
        after = 60                  # and until he has stopped
        while game.get("demoOn") or after:
            after -= not game.get("demoOn")
            game.skip(1)
            assert 0 < game.x < 560 and game.get("onTitle")
            if not seen or seen[-1] != game.move:
                seen.append(game.move)
                stops.setdefault(game.move, []).append((game.x, game.y))
            if game.move == "climb" and game.get("stepIndex") == 1:
                stops["grab"] = (game.x, game.y)
            if game.y == top - 1 and game.get("dropState") == 0:
                stops["on top"] = True
        return seen, stops

    for n in (1, 2):
        seen, stops = tour()
        want = ["run", "cheer", "ropeup", "rjump", "climb", "idle2", "lower", "climb", "letgo", "roll", "stop"]
        it = iter(seen)
        assert all(m in it for m in want), f"demo {n}: {seen}"
        assert stops["grab"] == (left_line + grab, top - 1 + 26), f"demo {n}: grabbed the corner at {stops['grab']}"
        assert stops["on top"], f"demo {n}: never on top of the box"
        assert stops["climb"][1] == (right_line - hang, top - 1 + 26), f"demo {n}: hung at {stops['climb'][1]}"
        assert game.move in ("stand", "idle", "idle2") and abs(game.x - home[0]) < 4 and game.y == home[1], \
            f"demo {n}: ended at {game.x},{game.y} ({game.move})"
    game.check_speed()
    print(f"title: the name, the press line, the joystick ignored, and the demo twice ({len(seen)} moves)")
    if png:
        save_png(png / "title.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)

    # Starting (the menu): a button, or any key
    game = TitleGame(program, labels)
    game.skip(30)
    game.m.button0 = 1
    game.screen()
    assert not game.get("onTitle") and game.m.pixels(1) == menu_pixels(0), "a button didn't go to the menu"
    game.m.button0 = 0
    for key in (0xC1, KEY_SPACE, KEY_LEFT, KEY_TAB):
        game = TitleGame(program, labels)
        game.skip(10)
        game.screen(key)
        assert not game.get("onTitle") and game.m.pixels(1) == menu_pixels(0), hex(key)
    game = TitleGame(program, labels)
    game.check_quit()
    # Esc in the game with a button held (walking): the title waits for it to
    # be let go and pressed again
    game = Game(program, labels)
    game.m.button1 = 1
    game.m.key = KEY_ESC
    game.skip(40)
    assert game.get("onTitle"), "Esc didn't go to the title"
    game.m.button1 = 0
    game.skip(3)
    assert game.get("onTitle"), "a button held from the game started it again"
    game.m.button1 = 1
    game.screen()
    assert not game.get("onTitle"), "button 1 didn't go to the menu"
    print("title: a button or a key goes to the menu, Esc quits, and Esc in the game comes back")


MENU_ITEMS = ("TUTORIAL", "STANDARD", "EXPERT", "PRACTICE", "CONTROLS", "QUIT", "TEST")     # menu.asm
MENU_ROW = 8 - len(MENU_ITEMS)
MENU_LINE = (23 + MENU_ROW * 24) // 2                   # the line across, under the title
PRACTICE_COURSES = ("tutorial", "standard", "expert", "test")
KEY_RETURN = 0x8D


def has_rooms(course):
    return any(room.get("course") == course for room in ROOMS)


def menu_pixels(cursor):
    """The menu with the cursor on item cursor."""
    import font
    enabled = [has_rooms("tutorial"), has_rooms("standard"), has_rooms("expert"),
               any(map(has_rooms, PRACTICE_COURSES)), True, True, has_rooms("test")]
    out = font.draw("D.H.G.RUNNER", 4, 0) | font.draw(">", 4, MENU_ROW + cursor)
    out |= {(x, MENU_LINE) for x in range(560)}
    for i, (item, ok) in enumerate(zip(MENU_ITEMS, enabled)):
        out |= font.draw(item, 6, MENU_ROW + i, thin=not ok, dots=0 if ok else 2)
    return out


def hundredths(frames):
    """Game frames 0..29 as hundredths of a second (play.asm's table)."""
    return (frames * 100 + 15) // 30


def seconds(t):
    """Game frames as play.asm shows them: 12.34."""
    return f"{t // 30}.{hundredths(t % 30):02d}"


PAGE_ROOMS, TILE_LEFT, TILE_STEP, TILE_TOP = 3, 43, 161, 68       # menu.asm
ROOMS_LINES = (55, 136)                         # the lines across the room selection


def thumb_pixels(room, tile):
    """menu.asm's thumbnail of room in tile (0 to 2 across the page): 1/4 size."""
    left, top = TILE_LEFT + tile * TILE_STEP + 6, TILE_TOP + 4
    x4, y4 = (lambda c: c * 7 // 4), (lambda r: r // 4)
    mid = lambda c: (x4(c) + x4(c + 1)) // 2
    out = set()

    def across(first, last, row):
        out.update((left + x, top + y4(row)) for x in range(x4(first), x4(last + 1)))

    def down(x, row, base):
        out.update((left + x, top + y) for y in range(y4(row), y4(base) + 1))

    def block(row, base, first, last):
        if first == last:
            down(mid(first), row, base)
        else:
            across(first, last, row)
            down(x4(first), row, base)
            down(x4(last + 1) - 1, row, base)

    for row, first, last in room.get("floors", []):
        across(first, last, row)
    for base, first, last in room.get("boxes", []):
        block(base - BOX_HEIGHT, base, first, last)
    for row, base, first, last in room.get("walls", []):
        block(row, base, first, last)
    for col, row, bottom in room.get("ropes", []):
        down(mid(col), row, bottom)
    for row, col in room.get("bars", []):
        across(col, col, row)
    if "exit" in room:
        row, col = room["exit"]
        block(row - EXIT_HEIGHT, row, col, col + 2)
    return out


def frame_pixels(tile):
    left, top = TILE_LEFT + tile * TILE_STEP, TILE_TOP
    return ({(left + x, top + y) for x in range(152) for y in (0, 55)} |
            {(left + x, top + y) for x in (0, 151) for y in range(1, 55)})


def clock(t):
    """Game frames as play.asm's putClock shows them: 1:52.30."""
    return f"{t // 1800}:{t // 30 % 60:02d}.{hundredths(t % 30):02d}"


def room_screen(rooms, course, chosen, best=None, course_best=None, others=True):
    """The room selection: course's rooms (levels.json rooms), the page with
    chosen on it, chosen framed, with its best time and the course's (game
    frames) if they have them. others: ^ and down for other courses."""
    import font
    centered = lambda text, row, thin=False: font.draw(text, (20 - len(text)) // 2, row, thin=thin)
    out = centered(course.upper(), 0)
    if others:
        out |= font.draw("^", 0, 0) | font.draw("_", 19, 0)
    if course_best is not None:
        out |= centered(f"BEST {clock(course_best)}", 1, True)
    page = chosen // PAGE_ROOMS * PAGE_ROOMS
    for tile, room in enumerate(rooms[page:page + PAGE_ROOMS]):
        out |= thumb_pixels(room, tile)
    out |= frame_pixels(chosen - page)
    if page:
        out |= font.draw("<", 0, 3)
    if page + PAGE_ROOMS < len(rooms):
        out |= font.draw(">", 19, 3)
    out |= centered(f"{chosen + 1}: {rooms[chosen]['name']}", 6)
    out |= {(x, y) for x in range(560) for y in ROOMS_LINES}
    if best is not None:
        out |= centered(f"BEST {seconds(best)}", 7, True)
    return out


def results_screen(course, times, records, total_record):
    import font
    out = font.draw(course.upper(), (20 - len(course)) // 2, 0)
    for i, (t, record) in enumerate(zip(times, records)):
        col, row = (5, i) if len(times) <= 6 else (i // 6 * 10, i % 6)
        out |= font.draw(f"{i + 1:2d} {seconds(t):>5}" + "*" * record, col, row + 1)
    text = f"TOTAL {clock(sum(times))}" + "*" * total_record
    return out | font.draw(text, (20 - len(text)) // 2, 7)


def test_menu(program, labels, png):
    """The menu, a course (its line, the time, going on after the cheer or at
    a press, the results), the room selection and practice, and the controls."""
    import copy
    import font
    names = [room["name"] for room in ROOMS]
    level = names.index("LEVEL 1")
    room = copy.deepcopy(ROOMS[level])
    room["exit"] = [room["start"][1], 20]        # on the bottom floor, past the plate
    room_name = f"1: {room['name']}"
    line = lambda game: {p for p in game.m.pixels(1 + game.m.page2) if p[1] >= LINE_TOP}

    # The standard course cut down to LEVEL 1 alone, however many rooms it has
    prog = with_room(program, labels, room, level)
    at = file_offset(labels, labels["standardRooms"])
    prog[at:at + 2] = bytes([level, 0xFF])
    game = TitleGame(prog, labels)
    game.skip(10)
    game.screen(0xC1)
    assert game.m.pixels(1) == menu_pixels(0), "the menu"
    for key, cursor in ((KEY_DOWN, 1), (KEY_DOWN, 3), (KEY_DOWN, 4), (KEY_DOWN, 5), (KEY_DOWN, 6), (KEY_DOWN, 6),
                        (KEY_UP, 5), (KEY_UP, 4), (KEY_UP, 3), (KEY_UP, 1), (KEY_UP, 0), (KEY_UP, 0), (KEY_DOWN, 1)):
        game.screen(key)
        assert game.get("menuCursor") == cursor and game.m.pixels(1) == menu_pixels(cursor), \
            f"cursor {game.get('menuCursor')}, not {cursor}"

    def run_course(skip):
        """Play the course from the menu: run to the exit, then wait for the
        results or press a button. Returns its time."""
        game.leave_screen(KEY_RETURN)
        assert game.get("roomIndex") == level and game.get("playMode") == 1, "STANDARD didn't start the course"
        game.skip(len(room_name) * 4 + 12)
        assert line(game) == font.draw(room_name, (20 - len(room_name)) // 2, 7), "the room's number and name aren't on the bottom line"
        game.hold(1, True)
        frames = 0
        for _ in game.frames(200):
            frames += bool(game.get("timerOn"))
            if game.get("roomDone"):
                break
        assert game.get("roomDone"), "never reached the exit"
        game.hold(0)
        t = game.get("runLo") + 256 * game.get("runHi")
        assert t == frames, f"time {t}, not {frames} game frames"
        start = game.m.cy
        if skip:
            game.skip(2)
            game.m.button0 = 1
        game.run_until(lambda: game.pc == labels["resultsScreen"])
        took = (game.m.cy - start) / (2 * FRAME)
        game.screen()
        game.m.button0 = 0
        if skip:
            assert took < 8, f"a press took {took:.0f} game frames to go on"
        else:
            assert took > 60, f"went on after {took:.0f} game frames, before the cheer was over"
        return t

    t = run_course(False)
    assert game.get("bestLo") is not None
    best = game.m.main[labels["bestLo"] + level] + 256 * game.m.main[labels["bestHi"] + level]
    assert best == t, "not the best time"
    assert game.m.pixels(1) == results_screen("standard", [t], [True], True), "the results"
    if png:
        save_png(png / "results.png", game.m.pixels(1), 560, 192, 2, 4)
    game.screen(KEY_SPACE)
    assert game.m.pixels(1) == menu_pixels(1), "results -> menu"
    again = run_course(True)
    assert again == t, "the same run took a different time"
    assert game.m.pixels(1) == results_screen("standard", [t], [False], False), "the results (no records)"
    game.screen(KEY_ESC)

    # Esc in a course: the menu. Tab there does nothing (the viewer is only
    # from the test room)
    game.leave_screen(KEY_RETURN)
    game.skip(5)
    game.press(KEY_TAB)
    game.skip(5)
    assert game.get("playing") and game.get("roomIndex") == level, "Tab opened the viewer outside the test room"
    game.screen(KEY_ESC)
    assert game.m.pixels(1) == menu_pixels(1), "Esc in a course didn't go to the menu"
    print(f"menu: the items, a course twice ({seconds(t)} s, then skipped ahead), the line and the results")

    # The room selection: up and down go through the courses with rooms, left
    # and right through the rooms, 3 a page. A best time of 99.97 (2999 game
    # frames: the table's last entry)
    table = game.m.main[labels["hundredths"]:labels["hundredths"] + 30]
    assert list(table) == [hundredths(f) for f in range(30)], "the hundredths table"
    t = 2999
    game.m.main[labels["bestLo"] + level], game.m.main[labels["bestHi"] + level] = t & 0xFF, t >> 8
    game.screen(KEY_DOWN)
    game.screen(KEY_RETURN)
    course_rooms = {c: [r for r in ROOMS if r.get("course") == c] for c in PRACTICE_COURSES}
    course_rooms["standard"] = [room]
    def course_best(course):
        i = el.COURSES.index(course)
        best = game.m.main[labels["courseBestLo"] + i] + 256 * game.m.main[labels["courseBestHi"] + i]
        return None if best == 0xFFFF else best

    standard_best = course_best("standard")
    assert standard_best is not None, "no best for the course just run"
    assert game.m.pixels(1) == room_screen(course_rooms["standard"], "standard", 0, t, standard_best), \
        "the room selection"
    if png:
        save_png(png / "rooms.png", game.m.pixels(1), 560, 192, 2, 4)
    order = [c for c in PRACTICE_COURSES if course_rooms[c]]
    i = order.index("standard")
    for key, step in ((KEY_DOWN, 1), (KEY_DOWN, 1), (KEY_UP, -1), (KEY_UP, -1)):
        i = (i + step) % len(order)
        game.screen(key)
        c = order[i]
        assert game.m.pixels(1) == room_screen(course_rooms[c], c, 0, t if c == "standard" else None,
                                               course_best(c)), f"the room selection in {c}"
    assert order[i] == "standard"
    # Pages, in the tutorial
    game.screen(KEY_UP)
    assert order[(i - 1) % len(order)] == "tutorial"
    tutorial = course_rooms["tutorial"]
    room_best = lambda r: m_best(ROOMS.index(r))
    m_best = lambda k: (lambda v: None if v == 0xFFFF else v)(game.m.main[labels["bestLo"] + k] + 256 * game.m.main[labels["bestHi"] + k])
    chosen = 0
    for key, step in ((KEY_LEFT, 0), (KEY_RIGHT, 1), (KEY_RIGHT, 1), (KEY_RIGHT, 1), (KEY_RIGHT, 1), (KEY_LEFT, -1),
                      (KEY_LEFT, -1)) + ((KEY_RIGHT, 1),) * (len(tutorial) - 1):
        chosen = max(0, min(len(tutorial) - 1, chosen + step))
        game.screen(key)
        assert game.m.pixels(1) == room_screen(tutorial, "tutorial", chosen, room_best(tutorial[chosen]),
                                               course_best("tutorial")), f"the room selection at tutorial room {chosen + 1}"
        if png and chosen == 4:
            save_png(png / "rooms2.png", game.m.pixels(1), 560, 192, 2, 4)
    game.screen(KEY_DOWN)

    # Practice: after the exit and the cheer, back to the room selection
    game.leave_screen(KEY_RETURN)
    assert game.get("roomIndex") == level and game.get("playMode") == 2
    game.skip(20)
    assert not line(game), "practice shows the room's name"
    game.hold(1, True)
    for _ in game.frames(200):
        if game.get("roomDone"):
            break
    assert game.get("roomDone"), "never reached the exit"
    game.hold(0)
    game.skip(10)
    assert game.move in ("stop", "cheer"), "no cheer at the exit in practice"
    game.screen()
    best = game.m.main[labels["bestLo"] + level] + 256 * game.m.main[labels["bestHi"] + level]
    assert best < 2999, "practice didn't make a best time"
    assert game.m.pixels(1) == room_screen(course_rooms["standard"], "standard", 0, best, standard_best), \
        "back from practice"
    game.m.button1 = 1                  # button 1: back, like Esc
    game.screen()
    game.m.button1 = 0
    assert game.m.pixels(1) == menu_pixels(3), "button 1 in the room selection (the cursor still on PRACTICE)"

    # The test course (a development build): no line, as its room doesn't leave it free
    for _ in range(4):
        game.screen(KEY_DOWN)
    assert game.get("menuCursor") == 6
    game.leave_screen(KEY_RETURN)
    assert game.get("roomIndex") == TEST_ROOM and game.get("playMode") == 1
    game.skip(60)
    assert not game.get("lineLength"), "a line in the test room"
    game.screen(KEY_ESC)

    # The controls, and back
    game.screen(KEY_UP)
    game.screen(KEY_UP)
    game.screen(KEY_RETURN)
    want = set()
    for col, row, text in ((6, 0, "CONTROLS"), (1, 1, "< >"), (7, 1, "RUN"), (1, 2, "] < >"), (7, 2, "WALK"),
                           (1, 3, "["), (7, 3, "JUMP"), (1, 4, "^"), (7, 4, "CLIMB OR GRAB"), (1, 5, "_"),
                           (7, 5, "DROP OR ROLL"), (1, 6, "SPACE"), (7, 6, "START OVER"), (1, 7, "ESC"), (7, 7, "BACK")):
        want |= font.draw(text, col, row)
    assert game.m.pixels(1) == want, "the controls"
    game.m.button1 = 1
    game.screen()
    game.m.button1 = 0
    assert game.m.pixels(1) == menu_pixels(4), "button 1 on the controls"
    game.m.button1 = 1                  # held from before: doesn't count
    game.screen(KEY_DOWN)
    game.screen(KEY_UP)
    assert game.m.pixels(1) == menu_pixels(4), "a button still held went back"
    game.m.button1 = 0
    game.m.key = KEY_ESC
    game.run_until(lambda: game.get("onTitle"))
    game.skip(10)
    assert game.get("onTitle"), "Esc in the menu didn't go to the title"

    # QUIT: back to ProDOS (its MLI at $BF00 isn't in the simulator)
    game.screen(KEY_SPACE)
    game.screen(KEY_DOWN)
    assert game.get("menuCursor") == 5
    game.m.key = KEY_RETURN
    try:
        game.run_until(lambda: False, 3_000_000)
    except BadOpcode as error:
        assert "at bf00" in str(error), error
    else:
        raise AssertionError("QUIT didn't quit")
    print("menu: the room selection through the courses, practice back to it after the cheer, the test course, the controls, QUIT")


def test_save(program, labels):
    """The best times on disk: none at first, saved when a screen opens, read
    back at the start (records for nothing dropped), a short file ignored, a
    write-protected disk; and the tick under the time bar."""
    import copy
    names = [room["name"] for room in ROOMS]
    level = names.index("LEVEL 1")
    room = copy.deepcopy(ROOMS[level])
    room["exit"] = [room["start"][1], 20]        # on the bottom floor, past the plate
    prog = with_room(program, labels, room, level)
    at = file_offset(labels, labels["standardRooms"])
    prog[at:at + 2] = bytes([level, 0xFF])
    standard = el.COURSES.index("standard")
    m_word = lambda game, lo, hi, i: game.m.main[labels[lo] + i] + 256 * game.m.main[labels[hi] + i]
    room_ids = lambda game: [m_word(game, "roomIdLo", "roomIdHi", i) for i in range(len(ROOMS))]
    course_ids = lambda game: [m_word(game, "courseIdLo", "courseIdHi", i) for i in range(len(el.COURSES))]

    def bests(game):
        return ([m_word(game, "bestLo", "bestHi", i) for i in range(len(ROOMS))],
                [m_word(game, "courseBestLo", "courseBestHi", i) for i in range(len(el.COURSES))])

    def times_file(game):
        """What the file should hold for the best times in memory."""
        rooms, courses = bests(game)
        records = [(i, t) for i, t in zip(room_ids(game) + course_ids(game), rooms + courses) if t != 0xFFFF]
        return bytes([len(records)]) + b"".join(struct.pack("<HH", i, t) for i, t in records)

    def tick(game, page):
        return {p for p in game.m.pixels(page) if TICK_ROW <= p[1] < TICK_ROW + 3}

    def tick_at(game, best):
        assert bests(game)[0][level] == best
        return tick_pixels(game)

    def play(game):
        """From the menu: STANDARD, to the exit, the results, and back to the
        menu. Returns the room's time."""
        game.leave_screen(KEY_RETURN)
        game.skip(len(f"1 {room['name']}") * 4 + 12)   # (the line typed out)
        game.hold(1, True)
        for _ in game.frames(200):
            if game.get("roomDone"):
                break
        assert game.get("roomDone"), "never reached the exit"
        game.hold(0)
        game.skip(2)
        t = game.get("runLo") + 256 * game.get("runHi")
        best = bests(game)[0][level]
        assert tick(game, 1) == tick(game, 2) == tick_at(game, best), "the tick, after the exit"
        game.run_until(lambda: game.pc == labels["resultsScreen"])
        game.screen()
        game.screen(KEY_SPACE)
        return t

    # The fingerprints are exportLevels.py's
    game = TitleGame(prog, labels)
    assert room_ids(game) == [el.room_id(r) for r in ROOMS], "the rooms' fingerprints"
    assert course_ids(game) == [el.course_id({"rooms": ROOMS}, c) for c in el.COURSES], "the courses'"
    # No file: nothing kept, no tick, and the times are saved as a screen opens
    assert game.m.mli_calls == [("open", TIMES_FILE)] and not game.m.files
    assert bests(game) == ([0xFFFF] * len(ROOMS), [0xFFFF] * len(el.COURSES))
    game.skip(10)
    game.screen(0xC1)
    game.screen(KEY_DOWN)                   # STANDARD
    assert not game.m.files, "saved with nothing to save"
    game.leave_screen(KEY_RETURN)
    game.skip(4)
    assert not tick(game, 1) and not tick(game, 2), "a tick with no best time"
    game.screen(KEY_ESC)
    t = play(game)
    rooms, courses = bests(game)
    assert rooms[level] == t and courses[standard] == t, (t, rooms, courses, el.COURSES)
    assert bytes(game.m.files[TIMES_FILE]) == times_file(game), "the file"
    assert not game.m.open_files, "a file left open"
    calls = len(game.m.mli_calls)
    game.screen(KEY_DOWN)
    game.screen(KEY_RETURN)                     # the room selection
    assert len(game.m.mli_calls) == calls, "saved again with nothing new"

    # Read back, with a record for a room that's gone, which goes at the next save
    gone = bytes(game.m.files[TIMES_FILE])
    gone = bytes([gone[0] + 1]) + gone[1:] + struct.pack("<HH", (room_ids(game)[level] + 1) & 0xFFFF, 77)
    game = TitleGame(prog, labels, files={TIMES_FILE: gone})
    assert bests(game) == (rooms, courses), "the times read back"
    game.skip(10)
    game.screen(0xC1)
    game.screen(KEY_DOWN)                   # STANDARD
    game.leave_screen(KEY_RETURN)
    game.skip(6)
    assert tick(game, 1) == tick(game, 2) == tick_at(game, t), "the tick from the file"
    # A better time moves it, and is saved
    game.m.main[labels["bestLo"] + level], game.m.main[labels["bestHi"] + level] = 255, 0
    game.screen(KEY_ESC)
    game.m.main[labels["timesDirty"]] = 0       # (the change above wasn't one)
    rooms[level] = 255
    calls = len(game.m.mli_calls)
    game.screen(KEY_DOWN)
    assert len(game.m.mli_calls) == calls
    game.screen(KEY_UP)
    t2 = play(game)
    assert t2 == t and bests(game)[0][level] == t
    assert bytes(game.m.files[TIMES_FILE]) == times_file(game), "the file, after a better time"
    assert len(game.m.files[TIMES_FILE]) == len(gone) - 4, "the gone room's record wasn't dropped"

    # A short file is ignored
    game = TitleGame(prog, labels, files={TIMES_FILE: gone[:-4]})
    assert bests(game) == ([0xFFFF] * len(ROOMS), [0xFFFF] * len(el.COURSES)), "a short file was read"
    # A write-protected disk: nothing saved, and it carries on
    game = TitleGame(prog, labels)
    game.m.write_protected = True
    game.skip(10)
    game.screen(0xC1)
    game.screen(KEY_DOWN)                   # STANDARD
    play(game)
    assert not game.m.files and not game.m.open_files and not game.get("timesDirty")
    assert game.m.pixels(1) == menu_pixels(1), "the menu after a failed save"
    # Quitting saves
    game = TitleGame(prog, labels)
    game.m.main[labels["bestLo"] + level], game.m.main[labels["bestHi"] + level] = 99, 0
    game.m.main[labels["timesDirty"]] = 0x80
    game.check_quit()
    assert bytes(game.m.files[TIMES_FILE]) == times_file(game), "quitting didn't save"
    print(f"save: the file ({len(gone) - 4} bytes), read back, a short file, write-protected, quitting; the tick")


class Player:
    """Plays a room with a script, like a player would (test_tutorial)."""

    def __init__(self, game, name):
        self.game, self.name = game, name
        self.frames = 0                 # game frames with the timer running

    def go(self, direction, until, up=0, jump=False, run=True, limit=400):
        """Hold a direction (and up or down), pressing jump for the first 2
        game frames, until until() is true."""
        game = self.game
        game.hold(direction, run, up)
        for i in range(limit):
            game.m.button0 = int(jump and i < 2)
            if until():
                game.m.button0 = 0
                return
            game.skip(1)
            self.frames += bool(game.get("timerOn"))
        raise AssertionError(f"{self.name}: stuck at {game.x},{game.y} ({game.move})")

    def on(self, row):
        """Standing on the floor on this row."""
        game = self.game
        return lambda: (game.get("dropState") == 0 and game.y == row - 1
                        and game.move not in ("vault", "climb", "mantle", "lower"))

    def wait(self, frames):
        self.game.hold(0)
        self.game.skip(frames)

    def exit(self, direction):
        """On to the exit: the timer stops there with the exit open."""
        game = self.game
        self.go(direction, lambda: not game.get("timerOn") and game.get("exitOpen"))
        assert game.get("cheerPending") or game.move in ("cheer", "stop"), f"{self.name}: not at the exit"
        return self.frames


def tutorial_runs():
    """A run through each tutorial room: name -> script(player)."""
    runs = {}

    def run(name):
        def add(f):
            runs[name] = f
            return f
        return add

    @run("RUN")
    def _(p):
        p.exit(1)

    @run("JUMP")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 180)
        p.go(1, p.on(132), jump=True)                   # onto the step
        p.go(1, lambda: g.x > 300)
        p.go(1, lambda: p.on(132)() and g.x > 330, jump=True)     # over the gap
        p.exit(1)

    @run("JUMP UP")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 220)
        p.go(1, lambda: g.x >= 270, run=False)          # walk under the stack of floors
        for row in (128, 112, 96):                      # and straight up it
            p.go(0, lambda: g.move == "stand")
            p.go(0, p.on(row), jump=True)
        p.exit(0)                                       # the exit is on the top one

    @run("VAULT")
    def _(p):
        g = p.game
        for x in (170, 310):
            p.go(1, lambda: g.x > x)
            p.go(1, lambda: g.move == "vault", jump=True)
            p.go(1, lambda: g.move == "run")
        p.exit(1)

    @run("MANTLE")
    def _(p):
        g = p.game
        for row in (124, 104):
            p.go(1, lambda: g.move == "mantle", up=1)
            p.go(1, p.on(row))
        p.exit(1)

    @run("CLIMB")
    def _(p):
        g = p.game
        for row in (110, 80):
            p.go(1, lambda: g.move == "climb", up=1)
            p.go(0, p.on(row), up=1)
        p.exit(1)

    @run("WALL RUN")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 300)
        p.go(1, lambda: g.move == "wallrun", jump=True)
        p.go(0, p.on(98), up=1)
        p.exit(1)

    @run("ROPES")
    def _(p):
        g = p.game
        p.go(1, lambda: g.move == "ropeup", up=1)
        p.go(0, lambda: g.y < 75, up=1)
        p.go(1, p.on(79), jump=True)                    # leap to the floor
        p.exit(1)

    @run("ROLL")
    def _(p):
        g = p.game
        p.go(1, lambda: g.get("dropState") != 0)
        p.go(1, lambda: g.move == "roll", up=-1)
        p.go(1, lambda: g.move == "run")
        p.exit(1)

    @run("WALL KICK")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 350)
        p.go(1, lambda: g.get("wallTouch") > 0, jump=True)          # a running jump into the wall
        p.go(0, lambda: g.move == "kick", jump=True)                # and kick off it
        p.go(0, p.on(123))
        p.exit(-1)

    @run("LACHE")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 160)
        p.go(1, lambda: g.move == "lache", jump=True)
        p.go(1, lambda: g.get("stepIndex") == 2)        # Sweep: on time
        p.go(1, lambda: g.move != "lache", jump=True)
        p.go(1, p.on(100))
        p.exit(1)

    @run("FINAL")
    def _(p):
        g = p.game
        p.go(1, lambda: g.x > 100)
        p.go(1, lambda: g.move == "vault", jump=True)
        p.go(1, lambda: g.move == "mantle", up=1)
        p.go(1, p.on(148))
        p.go(1, lambda: g.move == "climb", up=1)
        p.go(0, p.on(118), up=1)
        p.go(1, lambda: g.x > 335)
        p.go(1, lambda: g.move == "ropeup", up=1, jump=True)    # jump to the rope
        p.go(0, lambda: g.y < 72, up=1)
        p.go(1, p.on(76), jump=True)
        p.exit(1)

    return runs


def back_up(p, wall_row, plate_x):
    """From the bottom floor at the right, climb the wall at the left back to
    the plate (so a miss can't leave him stuck)."""
    g = p.game
    p.go(-1, lambda: g.move == "climb", up=1)
    p.go(0, p.on(wall_row), up=1)
    p.go(-1, lambda: g.x < plate_x)
    p.wait(4)
    assert g.get("timerOn"), f"{p.name}: didn't get back to the plate"


def course_routes():
    """The standard and expert rooms' routes: name -> {route: script(player)}.
    Each is the fastest found by trying the choices along it (where to take
    off, which way onto a floor) and keeping the quickest that still lets the
    rest of the route work. The first is the room's reference. Rooms whose
    note starts with DRAFT (the user is still editing them) aren't run."""
    routes = {}

    def route(room, name):
        def add(f):
            routes.setdefault(room, {})[name] = f
            return f
        return add

    def vault(p, d, x):
        g = p.game
        p.go(d, lambda: g.x > x if d > 0 else g.x < x)
        p.go(d, lambda: g.move == "vault", jump=True)
        p.go(d, lambda: g.move == "run")

    def jump_on(p, d, x, row):
        g = p.game
        p.go(d, lambda: g.x > x if d > 0 else g.x < x)
        p.go(d, p.on(row), jump=True)

    # (BOXES had two routes until the user went on editing it: see git history)
    return routes


def test_standard(program, labels):
    """Each standard room with a route: every route to the exit within its time
    (the first is the room's reference time)."""
    names = [room["name"] for room in ROOMS]
    rooms = [room for room in ROOMS if room.get("course") in ("standard", "expert")]
    drafts = [room["name"].lower() for room in rooms if room.get("note", "").startswith("DRAFT")]
    rooms = [room for room in rooms if room["name"].lower() not in drafts]
    routes = course_routes()
    assert set(routes) <= {room["name"] for room in rooms} | {d.upper() for d in drafts}, "a route for a room that isn't in standard or expert"
    times = []
    for room in rooms:
        if room["name"] not in routes:
            continue
        got = []
        for name, script in routes[room["name"]].items():
            p = Player(Game(program, labels, room=names.index(room["name"])), room["name"])
            script(p)
            assert p.frames < room["time"] * 30, f"{room['name']}, {name}: {p.frames / 30:.1f} s, over {room['time']}"
            got.append(f"{name} {p.frames / 30:.2f}")
        times.append(f"{room['name'].lower()} ({', '.join(got)})")
    missing = [room["name"].lower() for room in rooms if room["name"] not in routes]
    print("standard: " + ("; ".join(times) + " s" if times else "no routes yet")
          + (f"; no route: {', '.join(missing)}" if missing else "")
          + (f"; drafts, not run: {', '.join(drafts)}" if drafts else ""))


def test_tutorial(program, labels):
    """Each tutorial room: a scripted run to the exit within its time, a way
    back up where a miss lands lower, and its text on the bottom lines."""
    import font
    names = [room["name"] for room in ROOMS]
    tutorial = [room for room in ROOMS if room.get("course") == "tutorial"]
    runs = tutorial_runs()
    assert [room["name"] for room in tutorial] == list(runs), "a tutorial room without a run, or out of order"
    times = []
    for room in tutorial:
        p = Player(Game(program, labels, room=names.index(room["name"])), room["name"])
        runs[room["name"]](p)
        assert p.frames < room["time"] * 30, f"{room['name']}: {p.frames / 30:.1f} s, over {room['time']}"
        times.append(f"{room['name'].lower()} {p.frames / 30:.1f}")
    print("tutorial: " + ", ".join(times) + " s")

    # A miss lands on the bottom floor: there's a way back up to the plate
    for name, wall_row in (("LACHE", 110), ("ROLL", 110)):
        room = ROOMS[names.index(name)]
        p = Player(Game(program, labels, room=names.index(name)), name)
        g = p.game
        p.go(1, lambda: g.get("dropState") != 0)       # off the end
        p.go(1, p.on(144))
        p.go(1, lambda: g.x > 330)
        back_up(p, wall_row, room["plate"][1] * 7 + 10)

    # In the course, each room's text in place of its name: one or two lines
    game = TitleGame(program, labels)
    game.skip(10)
    game.screen(0xC1)
    assert game.get("menuCursor") == 0
    game.leave_screen(KEY_RETURN)
    for i in (0, len(tutorial) - 1):                 # two lines, then one
        room = tutorial[i]
        if i:
            game.m.main[labels["courseStep"]] = i - 1         # (going on adds one)
            game.m.main[labels["roomDone"]] = 0x80
            game.m.button0 = 1
            game.run_until(lambda: game.get("roomIndex") == names.index(room["name"]) and not game.get("newScene"))
            game.m.button0 = 0
        text = room["text"]
        game.skip(4 * sum(map(len, text)) + 12)
        want = set()
        for row, line in zip(range(8 - len(text), 8), text):
            want |= font.draw(line, (20 - len(line)) // 2, row)
        got = {p for p in game.m.pixels(1 + game.m.page2) if p[1] >= LINE_TOP - 24 * (len(text) - 1)}
        assert got == want, f"{room['name']}: its text"
    print("tutorial: a way back up after a miss, and the text on the bottom lines")


def main():
    parser = argparse.ArgumentParser(description="Test the game in a simulated Apple IIe")
    parser.add_argument("tests", nargs="*", metavar="draw font viewer play room course reach title menu save tutorial standard")
    parser.add_argument("--png", type=Path, help="folder to save pictures in")
    args = parser.parse_args()
    if set(args.tests) - {"draw", "font", "viewer", "play", "room", "course", "reach", "title", "menu", "save", "tutorial", "standard"}:
        parser.error("the tests are draw, font, viewer, play, room, course, reach, title, menu, save, tutorial and standard")
    if args.png:
        args.png.mkdir(parents=True, exist_ok=True)
    program, labels = assemble()
    print(f"assembled: {len(program)} bytes")
    if not args.tests or "draw" in args.tests:
        test_draw(program, labels)
    if not args.tests or "font" in args.tests:
        test_font(program, labels, args.png)
    if not args.tests or "viewer" in args.tests:
        test_viewer(program, labels, args.png)
    if not args.tests or "play" in args.tests:
        test_play(program, labels, args.png)
    if not args.tests or "room" in args.tests:
        test_room(program, labels, args.png)
    if not args.tests or "course" in args.tests:
        test_course(program, labels, args.png)
    if not args.tests or "reach" in args.tests:
        test_reach(program, labels)
    if not args.tests or "title" in args.tests:
        test_title(program, labels, args.png)
    if not args.tests or "menu" in args.tests:
        test_menu(program, labels, args.png)
    if not args.tests or "save" in args.tests:
        test_save(program, labels)
    if not args.tests or "tutorial" in args.tests:
        test_tutorial(program, labels)
    if not args.tests or "standard" in args.tests:
        test_standard(program, labels)
    print("all passed")


if __name__ == "__main__":
    main()
