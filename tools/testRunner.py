"""Test the game in a simulated Apple IIe (sim6502.py), without a disk image.

Exports the poses and assembles src/game.asm into build/test.*, then checks:

  draw    every step of every move, facing both ways, at all 14 alignments:
          pixels against a reference, a clean erase, and the cycles used
  viewer  every move in the move viewer (in place, moving, facing left),
          and letting go of the rope
  play    walking, running, turning, stopping, idling and jumping, with the
          joystick and then with the keyboard, on one long floor
  room    the test room: edges, the pit, the way up, and random play

Usage, from anywhere:
    python3 tools/testRunner.py                 # everything (about 2 minutes)
    python3 tools/testRunner.py draw play       # only some of it
    python3 tools/testRunner.py play --png DIR  # also save pictures
"""
import argparse
import random
import struct
import subprocess
import sys
import zlib
from pathlib import Path

sys.dont_write_bytecode = True
import exportPoses as ep
from sim6502 import FRAME, VISIBLE, BadOpcode, Machine

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
MOVES = ep.DATA["animations"]
NAMES = list(MOVES)
FLOOR_SIZE = 14
VIEWER_FLOORS = 2
POSE_TICKS, RUN_TICKS = 4, 3
KEY_LEFT, KEY_TAB, KEY_DOWN, KEY_RIGHT, KEY_ESC, KEY_SPACE, KEY_F = (
    0x88, 0x89, 0x8A, 0x95, 0x9B, 0xA0, 0xC6)


def assemble():
    """Returns the program and a dictionary of its labels."""
    BUILD.mkdir(exist_ok=True)
    poses = subprocess.run([sys.executable, "-B", ROOT / "tools/exportPoses.py"],
                           check=True, capture_output=True).stdout
    (BUILD / "poseData.asm").write_bytes(poses)
    subprocess.run(["cl65", "-g", "--asm-include-dir", "../src", "--asm-include-dir", ".",
                    "-t", "apple2", "-u", "__EXEHDR__", "../src/game.asm", "apple2.lib",
                    "-o", "test.apple2", "-C", "../src/start6000.cfg", "-Ln", "test.lbl"],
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
    m = Machine(program)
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


# ---------------------------------------------------------------------------
# The whole program
# ---------------------------------------------------------------------------

class Game:
    def __init__(self, program, labels, joystick=True, flat=False):
        """flat: one floor right across on row 121 instead of the room."""
        self.labels = labels
        self.lines = {}
        self.joystick = joystick
        self.m = Machine(program, 128 if joystick else 255)
        self.pc = 0x6000
        self.sounds = []        # (move, step, SND_*) for each sound started
        if flat:
            table = labels["floors"]
            room = table + VIEWER_FLOORS * FLOOR_SIZE + 1
            while self.m.main[room]:
                self.m.main[room:room + FLOOR_SIZE] = self.m.main[table:table + FLOOR_SIZE]
                room += FLOOR_SIZE
        self.skip(4)
        if flat:
            self.m.set_word(labels["runnerX"], 280 * 16)
            self.skip(2)

    def records(self):
        """Address of each floor and box in use."""
        a, out = self.labels["floors"] + self.get("firstFloor"), []
        while self.m.main[a]:
            out.append(a)
            a += FLOOR_SIZE
        return out

    def floors(self):
        """(row, left x, right x) of each floor, without the boxes."""
        return [(row, left * 7, right * 7 + 6)
                for row, left, right in (self.m.main[a:a + 3] for a in self.records()
                                         if not self.m.main[a + 13])]

    def boxes(self):
        """(top row, left x, right x, row it stands on) of each box."""
        return [(self.m.main[a], self.m.main[a + 1] * 7, self.m.main[a + 2] * 7 + 6,
                 self.m.main[a + 13]) for a in self.records() if self.m.main[a + 13]]

    def floor_pixels(self):
        first = self.get("firstFloor")
        if first not in self.lines:
            lines = {(x, row) for row, left, right in self.floors()
                     for x in range(left, right + 1)}
            for top, left, right, base in self.boxes():
                lines |= {(x, top) for x in range(left, right + 1)}
                lines |= {(x, y) for x in (left, right) for y in range(top, base)}
            self.lines[first] = lines
        return self.lines[first]

    def frames(self, n):
        """Run n game frames: yields the figure's pixels on the page shown."""
        m = self.m
        for _ in range(n):
            flips = len(m.flips)
            while len(m.flips) == flips:
                if self.pc == self.labels["playSound"]:
                    self.sounds.append((self.move, self.get("stepIndex"), m.x))
                self.pc = m.step(self.pc)
            if flips < 4 or self.get("newScene"):
                yield set()             # still starting up, or about to switch
                continue
            lit = m.pixels(1 + m.page2)
            floors = self.floor_pixels()
            assert floors <= lit, f"a floor line was damaged during {self.move}"
            body = lit - floors
            xs, ys = [x for x, _ in body], [y for _, y in body]
            assert max(xs) - min(xs) < 62 and max(ys) - min(ys) < 40, \
                f"more than one figure during {self.move}"
            yield body

    def skip(self, n):
        for _ in self.frames(n):
            pass

    def press(self, key):
        self.m.key = key
        self.skip(3)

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

    def hold(self, direction, run=False):
        """-1 = left, 0 = nothing, 1 = right. Button 1 is held to walk."""
        m = self.m
        m.button1 = int(direction != 0 and not run)
        if self.joystick:
            m.paddle = {-1: 2, 0: 128, 1: 250}[direction]
        else:
            m.key_down = int(direction != 0)
            if direction:
                m.key = KEY_RIGHT if direction > 0 else KEY_LEFT

    def check_speed(self):
        flips = [cycle for cycle, _ in self.m.flips[4:]]
        times = {round((b - a) / FRAME) for a, b in zip(flips, flips[1:])}
        assert times == {2}, f"game frames took {sorted(times)} sixtieths of a second"
        early = min(cycle % FRAME for cycle in flips)
        late = max(cycle % FRAME for cycle in flips)
        assert VISIBLE <= early, f"flipped outside vertical blank ({early}-{late})"

    def check_quit(self):
        self.m.key = KEY_ESC
        try:
            for _ in range(60000):
                self.pc = self.m.step(self.pc)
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
            assert game.move == name
            left = mode == "moving left"
            if (game.get("facing") == 0xFF) != left:
                game.press(KEY_F)
            loops = "stride" in MOVES[name]
            steps, xs = set(), []
            for _ in game.frames(700 if loops and mode != "in place" else 160):
                steps.add(game.get("stepIndex"))
                xs.append(game.x)
            assert len(steps) == len(MOVES[name]["frames"]), f"{name}: only showed {steps}"
            if loops and MOVES[name]["travel"] != "up":
                crossed = max(xs) - min(xs) > 400
                assert crossed == (mode != "in place"), f"{name} {mode}: x {min(xs)}-{max(xs)}"
            game.press(KEY_RIGHT)
    while game.move != "rope":
        game.press(KEY_RIGHT)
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


def check_sounds(game):
    """Each step with a sound should start it, and nothing else should."""
    for direction, run, frames in ((1, False, 60), (1, True, 60), (-1, True, 60), (0, False, 60)):
        game.hold(direction, run)
        game.skip(frames)
    for name, step, sound in game.sounds:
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
    print("play: joystick and keyboard scripts, sounds, and jumps")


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
    sounds = {ep.SOUNDS[n - 1] for name, _, n in game.sounds if name == "vault"}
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


def test_room(program, labels, png):
    game = Game(program, labels)
    floors = game.floors()
    assert floors[0][0] == 150 and (184, 0, 559) in floors

    def put(x, row, left=False):
        """Stand him on the floor on this row."""
        index = next(a for a in game.records() if game.m.main[a] == row and
                     game.m.main[a + 1] * 7 <= x <= game.m.main[a + 2] * 7 + 6)
        game.hold(0)
        game.m.main[labels["floorIndex"]] = index - labels["floors"]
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
        put(120, 150)
        game.hold(1, True)
        while game.x < 208 - early:
            game.skip(1)
        jump(game, 40)
        made.append(standing_on() if game.get("dropState") == 0 else 0)
    assert made[:5] == [150] * 5, f"pit: {made}"
    print(f"room: crossed the pit from {2 * made.count(150)} pixels before the edge or closer")

    # The way back up from the bottom, and on to the top floor
    for row, x, to in ((184, 515, 171), (171, 515, 158), (150, 430, 138), (138, 405, 125), (125, 362, 112)):
        put(x, row)
        jump(game, 60)
        assert standing_on() == to, f"jumping from {row}: on {game.y + 1}"
    put(520, 158, True)
    game.hold(-1, True)
    game.skip(5)                        # get running first
    jump(game, 40)
    assert standing_on() == 150, f"from 158: on {game.y + 1}"
    # The same steps with running jumps
    for row, x, way, to in ((184, 480, 1, 171), (150, 360, 1, 138), (150, 485, -1, 138),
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
    game.check_speed()

    # Random play: frames() checks the picture, and he must always be in the
    # air or on a floor
    game = Game(program, labels)
    rng = random.Random(2)
    visited = set()
    vaults = 0
    boxes = game.boxes()
    tops = [(top, left - 4, right + 4) for top, left, right, _ in boxes]
    for turn in range(540):
        if turn % 20 == 0:              # start from each floor in turn
            row, left, right = floors[turn // 20 % len(floors)]
            game.m.button0 = 0
            put(max(32, min(527, rng.randrange(left, right))), row, rng.random() < 0.5)
        game.hold(rng.choice((-1, -1, 0, 1, 1)), rng.random() < 0.8)
        game.m.button0 = rng.random() < 0.5
        for _ in range(rng.randrange(1, 25)):
            game.skip(1)
            lowest = 186 if game.move == "vault" else 183  # tucked, the root is below the floor
            assert 32 <= game.x <= 527 and 40 < game.y <= lowest, (game.x, game.y, game.move)
            if game.move == "vault":
                vaults += 1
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
          f"{len(floors) + len(tops)} floors and boxes, {vaults} game frames of vaulting")
    if png:
        save_png(png / "room.png", game.m.pixels(1 + game.m.page2), 560, 192, 2, 4)


def main():
    parser = argparse.ArgumentParser(description="Test the game in a simulated Apple IIe")
    parser.add_argument("tests", nargs="*", metavar="draw viewer play room")
    parser.add_argument("--png", type=Path, help="folder to save pictures in")
    args = parser.parse_args()
    if set(args.tests) - {"draw", "viewer", "play", "room"}:
        parser.error("the tests are draw, viewer, play and room")
    if args.png:
        args.png.mkdir(parents=True, exist_ok=True)
    program, labels = assemble()
    print(f"assembled: {len(program)} bytes")
    if not args.tests or "draw" in args.tests:
        test_draw(program, labels)
    if not args.tests or "viewer" in args.tests:
        test_viewer(program, labels, args.png)
    if not args.tests or "play" in args.tests:
        test_play(program, labels, args.png)
    if not args.tests or "room" in args.tests:
        test_room(program, labels, args.png)
    print("all passed")


if __name__ == "__main__":
    main()
