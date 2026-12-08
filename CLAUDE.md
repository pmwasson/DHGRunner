# Parkour game for the Apple IIe

A 2D parkour game in 6502 assembly for the Apple IIe, drawn in **double hi-res monochrome**.
The runner is a procedurally drawn stick figure: poses are stored as joint angles, turned into
line endpoints, and drawn with a line routine at runtime instead of stored as sprite bitmaps.

This file records the design decisions made so far. The animation work is done; the next steps are
the byte-table export and the 6502 line routine (see "Next steps").

## Files

- `tools/poses.json` is the source of truth for animation: bone lengths and every frame's joint angles
  and placement for all 15 moves (97 frames).
- `tools/skeleton.py` is reference forward kinematics in Python. It reads `poses.json` and gives joint
  positions, matching the preview exactly (checked to 1e-14 on every frame). Start the exporter from it.
- `tools/preview.html` is the interactive preview (open in a browser): plays every move in DHR mono at
  true pixel aspect, with onion skin, frame stepping and a Moving/In place switch. Its `solve()` is the
  same maths as `skeleton.py`. Pose data also lives inline in this file; if poses change, update both
  or regenerate `poses.json` from it.

## Display target

- Double hi-res, monochrome: **560 x 192**. A pixel is about 0.457 as wide as it is tall
  (`(4/560)/(3/192)`), so x is stretched by ~2.19 to keep proportions.
- In DHR, each row alternates 7-pixel groups between aux and main memory (aux byte, main byte, aux...).
- **Page flipping** for flicker-free motion. Both DHR pages tie up 32K across main and aux.
- The user has past projects with **mirrored drawing code in main and aux**: draw in main, switch banks,
  and execution continues at the next byte in aux. They plan to share these when we write the drawing code.
  Ask for them before writing the line routine.

## The character

- About **24 rows tall** on purpose: the 1 MHz 6502 can't push many pixels a frame.
- **Solid filled head** (an ellipse about 2 rows radius, stretched like everything else), always.
- Side view: near-side limbs solid, **far-side limbs dithered** (every other pixel, `(x+y)%2`).
- Front-on frames (`front: true`, idles and the turnaround pivot): both sides solid.

### Skeleton (`poses.json` -> `bones`)

Units are screen rows. torso 8, neck 2, head radius 2, upper arm 4, forearm 4, thigh 5, shin 5.

- Angles: **0 = straight down, positive = toward the facing direction (+x)**. Limb angles are absolute
  (world), not relative to the parent. Torso points along `180 - lean`.
- Keys per frame: `lean`, `n_thigh n_shin n_uarm n_farm` (near side), `f_*` (far side), `hip_y`, `air`.
- `face: -1` is facing left: negate `lean` and every limb angle. **No separate left-facing data.**
- `arm` scales both arm bones (1.3 on the rope traverse so the arms clear the head).
- `n_shinK` / `neckK` shorten a bone to fake foreshortening toward the camera (foot tap, head tipped down).

### Placement rules (how a pose is positioned)

- Default: the lowest foot rests on the floor (`floor`, else row 30, with the ground line on row 31), lifted by `air`.
- `anchor` + `ax, ay`: pin one joint (usually a hand on a ledge or rope, or a foot on a wall) to a point.
- `lowest: true`: rest whatever is lowest (shoulder, back, head) on the floor. Used by the roll.
- `cx`: centre the whole body horizontally. Used by the roll so it travels steadily.
- `dx`: sideways offset for one-shot moves that cross an obstacle.
- `hold`: how many ticks to show the frame (2 or 3 on crouches, hangs, apexes).

## Moves (15 animations, 97 frames)

| Key | Move | Frames | Notes |
|---|---|---|---|
| run | Run | 8 | 4 + mirror; frame 3 airborne. Root motion from the planted foot |
| walk | Careful walk | 8 | Short stride, always one foot down, no flight |
| jump | Standing jump | 6 | Straight up; real height comes from jump physics |
| rjump | Running jump | 6 | Over a pit: push off, split, leg cycle, reach, land |
| vault | Kong vault | 8 | Dive, both hands plant, knees tuck through (the user chose this over a lazy vault) |
| climb | Ledge grab and climb | 7 | Reach, grab, hang (hold 3), pull up, mantle, crouch, stand |
| mantle | Short-wall mantle | 6 | Wall about 13 rows: hands on top, knee up, no hang |
| wallrun | Wall run | 5 | Two steps up a tall wall; last frame = climb's Grab, so it chains into Hang |
| slide | Slide | 6 | Under an overhang with about 11 rows of clearance |
| roll | Landing roll | 8 | Drop, absorb, forward roll (one tucked pose rotated), come up running |
| rope | Rope traverse | 6 | Hand over hand on a horizontal rope over a pit: both hands, let go, swing and reach, then mirror |
| ropeup | Rope climb | 4 | Straight up a hanging rope; knees clamp on reach, legs push on pull |
| turn | Turnaround | 7 | Run right, brake, skid, front-on pivot, push off and run left |
| idle | Idle 1 | 7 | Facing camera, still, taps left foot 3 times |
| idle2 | Idle 2 | 5 | Facing camera, checks watch (forearm across chest, head tipped) |

All frames were checked: no limb goes into a wall or box, below the ground (outside a pit), or off screen.
The user is fine with the slightly stiff, retro feel of the motion and may revisit it later.

## Data format (agreed)

- **Ship angles + bone lengths; bake endpoint tables once at level start** (a few hundred multiplies while
  loading, none during play). Different body builds per level or enemy then cost under 1K each.
- Per frame, the baked table stores **joint endpoints as signed byte offsets from an anchor** (about 22 bytes).
  Facing left = subtract the x offset instead of adding. The symmetric head needs no mirroring.
- Extra per-frame data:
  - **dx, dy as full 12.4 values (2 bytes each)**: root motion, so the planted foot or gripping hand doesn't
    slide. Same format as the position, so moving is a plain 16-bit add.
  - **duration** (ticks to hold)
  - **bounding box** (for erasing and rough collision)
  - **flags**: which limbs are dithered, and whether this frame is an **exit frame** (can be interrupted)
- Player position: **12.4 fixed point, 2 bytes per axis** (0-4095 whole pixels covers 560 wide with room to
  spare). Getting the pixel x means shifting right 4 across two bytes, once a frame.
- Rough total: well under 2K for all frames.

## Rendering plan

- Bresenham lines straight into DHR: row address lookup, x -> byte and bit mask tables, bank select.
  Any horizontal position for free, so **no pre-shifted copies and no masks**. (Pre-shifted sprites were
  estimated at about 57K for 7 shifts, which is why we chose lines.)
- **Draw each line twice: once with aux switched in, plotting only aux pixels, then once in main.**
  The user prefers this over building per-bank pixel lists, because the main and aux copies of the code
  never need to share data; only the endpoint table is mirrored in both banks.
- Erase by clearing his bounding box on the back page before drawing (fits page flipping), or by redrawing with XOR.
- Dithered limbs: plot every other pixel along the line.
- Cost estimate: about 70-80 pixels a frame at 60-80 cycles each, plus line setup, head and box clear,
  is roughly **9,000 cycles, about half of a 1/60 s frame (about 17,000 cycles)**. Target 30 fps once there are scrolling and enemies.

## Controls (proposed, context-sensitive like Prince of Persia)

- Left/right: run; pushing the opposite way triggers the turnaround.
- Button 0: jump. Standing = standing jump; running = running jump; box ahead = kong vault; wall ahead = wall run.
- Up: grab or climb (ledge climb or short mantle depending on wall height; climbs ropes).
- Down: slide while running; drop from a ledge or rope; held on landing = roll.
- Walk: either **5 joystick zones** (centre, walk, run each side) or **button 1 = walk**, keeping 3 zones.
- Let go: idle after a short delay. Give the first idle frame a long, possibly randomised hold, and pick Idle 1 or 2 at random.

### Reading the joystick cheaply

The ROM PREAD wastes time in delay loops. Instead, strobe PTRIG ($C070) once per game frame, then check
bit 7 of the paddle inputs at a few fixed points during drawing (for example after 2, 4, 6 and 8 lines).
The first checkpoint where the bit has dropped gives the zone. Line drawing isn't fixed length, so zone
edges wobble: use wide bands and some hysteresis. The timers run up to about 3 ms, so strobe only once a frame.

### Transitions between moves

- Use exit-frame flags (for example the run's foot-contact frames). Buffer input and switch at the next exit frame.
- Design moves to share start and end poses (wall run ends on the climb's Grab; the turnaround's front-on frame links to idle).
- For anything else, blend two frames at runtime by averaging endpoints (an add and a shift per point).

## Game structure (still weighing both)

1. **Flip-screen vertical climber**: a fixed screen of obstacles, start at the bottom and climb to the top;
   a rope at the top leads to the next screen, where he appears climbing up from the bottom. Static
   background drawn once to both pages, so only the runner is redrawn.
2. **Auto-scrolling runner**: always left to right, keep up with the scroll. Obstacles and background are
   **outlined rectangles only** (horizontal edges are whole-byte runs, vertical edges one bit per row),
   redrawn at new x positions each frame. Scroll the world at a **steady** speed (the run's average), not
   per-frame dx, or the world lurches with his stride; use a dead zone if the camera follows him.

**Starting point:** a non-scrolling test room with joystick controls and a few obstacles at fixed, known
positions (walls, boxes, ropes, a pit) to tune the feel before choosing a structure.

## Next steps

1. Exporter: extend `tools/skeleton.py` to write assembler byte tables (endpoints relative to anchor, 12.4 dx/dy,
   duration, bbox, flags) for the user's assembler (ask which one).
2. 6502 DHR line routine using the draw-twice-per-bank approach (get the user's mirrored main/aux code first).
3. Test room: page flipping, joystick reading, move state machine with exit frames.
