"""Line-drawn vector font for titles, menus and the controls screen.

Each glyph is a few polylines on a small grid: x 0..10, y 0..15 (top to
bottom). On screen (normal size) x is 2 pixels a unit and y 1 row a unit,
so a glyph is 21 pixels by 16 rows inside a 28 x 24 cell (20 x 8 cells on
the screen). Double size shifts every coordinate left once more: 42 x 32
inside 56 x 48. A pixel is about 0.457 as wide as a row is tall, so 2 pixels
a unit makes a unit about as wide as it is tall, and diagonals keep their
shape.

Lines are drawn with a pen 2 pixels wide, so upright strokes look about as
heavy as level ones. At double size the pen doubles too (4 pixels by 2 rows),
so it looks the same, only bigger, and dots stay solid.

Style: as few lines as will still read clearly. Squared-off letters, with
corners cut only where a letter needs it to be told apart (B, D).

Usage:
    python3 tools/font.py --asm > build/fontData.asm    # for font.asm
    python3 tools/font.py --png build/font.png          # picture of every glyph
    python3 tools/font.py --styles build/styles.png     # the pen styles
"""
import argparse
import sys
from pathlib import Path

WIDTH, HEIGHT = 10, 15          # grid, inclusive
CELL_W, CELL_H = 28, 24         # normal size cell, pixels and rows
X_UNIT = 2                      # pixels per grid unit at normal size

# Glyph: list of polylines, each a list of (x, y) points
DOT = [[(4, 14), (6, 14)], [(4, 15), (6, 15)]]
RING = [(3, 3), (7, 3), (10, 6), (10, 10), (7, 13), (3, 13), (0, 10), (0, 6), (3, 3)]
GLYPHS = {
    "A": [[(0, 15), (5, 0), (10, 15)], [(2, 9), (8, 9)]],
    "B": [[(6, 0), (0, 0), (0, 15), (7, 15), (10, 11), (7, 7), (0, 7)], [(7, 7), (9, 4), (6, 0)]],
    "C": [[(10, 0), (0, 0), (0, 15), (10, 15)]],
    "D": [[(0, 0), (0, 15), (6, 15), (10, 11), (10, 4), (6, 0), (0, 0)]],
    "E": [[(10, 0), (0, 0), (0, 15), (10, 15)], [(0, 7), (7, 7)]],
    "F": [[(10, 0), (0, 0), (0, 15)], [(0, 7), (7, 7)]],
    "G": [[(10, 0), (0, 0), (0, 15), (10, 15), (10, 8), (5, 8)]],
    "H": [[(0, 0), (0, 15)], [(10, 0), (10, 15)], [(0, 7), (10, 7)]],
    "I": [[(5, 0), (5, 15)], [(2, 0), (8, 0)], [(2, 15), (8, 15)]],
    "J": [[(10, 0), (10, 15), (0, 15), (0, 10)]],
    "K": [[(0, 0), (0, 15)], [(10, 0), (0, 8), (10, 15)]],
    "L": [[(0, 0), (0, 15), (10, 15)]],
    "M": [[(0, 15), (0, 0), (5, 8), (10, 0), (10, 15)]],
    "N": [[(0, 15), (0, 0), (10, 15), (10, 0)]],
    "O": [[(0, 0), (10, 0), (10, 15), (0, 15), (0, 0)]],
    "P": [[(0, 15), (0, 0), (10, 0), (10, 7), (0, 7)]],
    "Q": [[(0, 0), (10, 0), (10, 15), (0, 15), (0, 0)], [(5, 10), (10, 15)]],
    "R": [[(0, 15), (0, 0), (10, 0), (10, 7), (0, 7)], [(4, 7), (10, 15)]],
    "S": [[(10, 0), (0, 0), (0, 6), (10, 9), (10, 15), (0, 15)]],
    "T": [[(0, 0), (10, 0)], [(5, 0), (5, 15)]],
    "U": [[(0, 0), (0, 15), (10, 15), (10, 0)]],
    "V": [[(0, 0), (5, 15), (10, 0)]],
    "W": [[(0, 0), (2, 15), (5, 7), (8, 15), (10, 0)]],
    "X": [[(0, 0), (10, 15)], [(10, 0), (0, 15)]],
    "Y": [[(0, 0), (5, 7), (10, 0)], [(5, 7), (5, 15)]],
    "Z": [[(0, 0), (10, 0), (0, 15), (10, 15)]],
    "0": [[(0, 0), (10, 0), (10, 15), (0, 15), (0, 0)], [(10, 0), (0, 15)]],
    "1": [[(2, 3), (5, 0), (5, 15)], [(2, 15), (8, 15)]],
    "2": [[(0, 0), (10, 0), (10, 7), (0, 15), (10, 15)]],
    "3": [[(0, 0), (10, 0), (10, 15), (0, 15)], [(3, 7), (10, 7)]],
    "4": [[(10, 10), (0, 10), (7, 0), (7, 15)]],
    "5": [[(10, 0), (0, 0), (0, 7), (10, 7), (10, 15), (0, 15)]],
    "6": [[(10, 0), (0, 0), (0, 15), (10, 15), (10, 7), (0, 7)]],
    "7": [[(0, 0), (10, 0), (3, 15)]],
    "8": [[(0, 0), (10, 0), (10, 15), (0, 15), (0, 0)], [(0, 7), (10, 7)]],
    "9": [[(10, 8), (0, 8), (0, 0), (10, 0), (10, 15), (0, 15)]],
    ".": DOT,
    ",": [[(5, 12), (7, 12)], [(5, 13), (7, 13), (5, 15)]],
    ":": [[(4, 4), (6, 4)], [(4, 5), (6, 5)]] + DOT,
    "!": [[(5, 0), (5, 10)]] + DOT,
    "?": [[(0, 3), (0, 0), (10, 0), (10, 6), (5, 8), (5, 10)]] + DOT,
    "*": [[(5, 2), (5, 10)], [(1, 4), (9, 8)], [(1, 8), (9, 4)]],   # a record
    # Controls: arrows and the joystick buttons
    "^": [[(5, 15), (5, 0)], [(1, 5), (5, 0), (9, 5)]],             # up
    "_": [[(5, 0), (5, 15)], [(1, 10), (5, 15), (9, 10)]],          # down
    "<": [[(10, 7), (0, 7)], [(4, 3), (0, 7), (4, 11)]],            # left
    ">": [[(0, 7), (10, 7)], [(6, 3), (10, 7), (6, 11)]],           # right
    "[": [RING, [(4, 6), (6, 6), (6, 10), (4, 10), (4, 6)]],         # button 0
    "]": [RING, [(5, 6), (5, 10)]],                                 # button 1
    " ": [],
}


def lines(char):
    """Number of lines in a glyph."""
    return sum(len(p) - 1 for p in GLYPHS[char])


def encoded(char):
    """Bytes: one per point, y * 16 + x. $0F starts a new polyline, $FF ends."""
    out = []
    for i, poly in enumerate(GLYPHS[char]):
        if i:
            out.append(0x0F)
        out += [y * 16 + x for x, y in poly]
    return out + [0xFF]


FIRST_CHAR, LAST_CHAR = 0x20, 0x5F     # the table covers space to _


def asm():
    """ca65 source: fontLo/fontHi for each character from FIRST_CHAR to
    LAST_CHAR (ones without a glyph point at an empty one), then the glyphs."""
    out = ["; Generated by tools/font.py: do not edit", "",
           f"FONT_FIRST      = ${FIRST_CHAR:02X}", f"FONT_LAST       = ${LAST_CHAR:02X}", ""]
    names = {c: f"glyph{ord(c):02X}" for c in GLYPHS}
    table = [names.get(chr(c), "glyph20") for c in range(FIRST_CHAR, LAST_CHAR + 1)]
    for half, op in (("fontLo", "<"), ("fontHi", ">")):
        out.append(f"{half}:")
        for i in range(0, len(table), 8):
            out.append("    .byte   " + ",".join(f"{op}{n}" for n in table[i:i + 8]))
    out.append("")
    for c in GLYPHS:
        out.append(f"{names[c]}:".ljust(12) + "; " + repr(c))
        out.append("    .byte   " + ",".join(f"${b:02X}" for b in encoded(c)))
    return "\n".join(out) + "\n"


def check():
    for char, polys in GLYPHS.items():
        for poly in polys:
            assert len(poly) >= 2, char
            for x, y in poly:
                assert 0 <= x <= WIDTH and 0 <= y <= HEIGHT, (char, x, y)


def line(a, b):
    """Pixels on a line, Bresenham."""
    (x0, y0), (x1, y1) = a, b
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    while True:
        yield x0, y0
        if (x0, y0) == (x1, y1):
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy


def draw(text, col, row, double=False, pixels=None, thin=False, dots=0):
    """Pixels for text starting at cell (col, row) of that size's grid.
    thin: a pen 1 pixel by 1 row (at either size). dots: draw only the first
    half of every dots steps along each line (0 = solid)."""
    pixels = set() if pixels is None else pixels
    shift = 1 if double else 0
    cw, ch = CELL_W << shift, CELL_H << shift
    for i, char in enumerate(text):
        left = (col + i) * cw + (cw - (WIDTH * X_UNIT << shift) - 2) // 2
        top = row * ch + (ch - (HEIGHT << shift)) // 2
        for poly in GLYPHS[char]:
            pts = [(left + (x * X_UNIT << shift), top + (y << shift)) for x, y in poly]
            for a, b in zip(pts, pts[1:]):
                for k, (x, y) in enumerate(line(a, b)):
                    if dots and k % dots >= dots // 2:
                        continue
                    if thin:
                        pixels.add((x, y))
                    else:
                        pixels |= {(x + i, y + j) for i in range(2 << shift)
                                   for j in range(1 << shift)}
    return pixels


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--asm", action="store_true", help="write ca65 source to stdout")
    parser.add_argument("--png", type=Path, help="save a picture of the font")
    parser.add_argument("--styles", type=Path, help="save a picture of the pen styles")
    args = parser.parse_args()
    check()
    if args.asm:
        sys.stdout.write(asm())
        return
    chars = [c for c in GLYPHS if c != " "]
    total = sum(len(encoded(c)) for c in chars)
    print(f"{len(chars)} glyphs, {sum(lines(c) for c in chars)} lines, "
          f"{total} bytes of points + {len(chars) * 2} of index")
    for c in chars:
        print(f"  {c} {lines(c)}", end="")
    print()
    if args.styles:
        sys.path.insert(0, str(Path(__file__).parent))
        from testRunner import save_png
        px = set()
        draw("NEW GAME", 0, 0, pixels=px)
        draw("NORMAL", 12, 0, pixels=px)
        draw("NEW GAME", 0, 1, pixels=px, thin=True)
        draw("THIN", 12, 1, pixels=px)
        draw("NEW GAME", 0, 2, pixels=px, thin=True, dots=2)
        draw("THIN DOTS", 11, 2, pixels=px)
        draw("NEW GAME", 0, 3, pixels=px, dots=4)
        draw("DASHES", 12, 3, pixels=px)
        draw("TITLE", 0, 2, double=True, pixels=px)
        draw("TITLE", 5, 2, double=True, pixels=px, thin=True)
        draw("TITLE", 0, 3, double=True, pixels=px, dots=4)
        draw("TITLE", 5, 3, double=True, pixels=px, thin=True, dots=2)
        save_png(args.styles, {p for p in px if p[0] < 560 and p[1] < 192}, 560, 192, 2, 4)
        print(f"saved {args.styles}")
    if args.png:
        sys.path.insert(0, str(Path(__file__).parent))
        from testRunner import save_png
        # One screen: every glyph at normal size, then a title at double size
        px = set()
        draw("ABCDEFGHIJKLMNOPQRST", 0, 0, pixels=px)
        draw("UVWXYZ 0123456789", 0, 1, pixels=px)
        draw(".:!? ^_<> [ ]", 0, 2, pixels=px)
        draw("PRESS [ TO START!", 0, 3, pixels=px)
        draw("DHGRUNNER", 0, 2, double=True, pixels=px)
        draw("TIME: 12.5", 0, 3, double=True, pixels=px)
        save_png(args.png, {p for p in px if p[0] < 560 and p[1] < 192}, 560, 192, 2, 4)
        print(f"saved {args.png}")


if __name__ == "__main__":
    main()
