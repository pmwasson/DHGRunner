# Parkour game for the Apple IIe

A 2D parkour game in 6502 assembly for the Apple IIe, drawn in **double hi-res monochrome**.
The runner is a procedurally drawn stick figure: poses are stored as joint angles, turned into
line endpoints, and drawn with a line routine at runtime instead of stored as sprite bitmaps.

This file records the design decisions made so far. The animation work, the byte-table export and a
first drawing test (the run cycle, page flipped) are done; see "Next steps".

## Files

- `tools/editor.html` is the level editor (open in Edge or Chrome, then open `levels.json`; Save writes it straight back).
- `tools/levels.json` is the source of truth for rooms (the viewer's and the test room so far), and `tools/exportLevels.py`
  checks them and writes `build/levelData.asm` (see Level format).
- `tools/poses.json` is the source of truth for animation: bone lengths and every frame's joint angles
  and placement for all 26 moves (130 frames).
- `tools/skeleton.py` is reference forward kinematics in Python. It reads `poses.json` and gives joint
  positions, matching the preview exactly (checked to 1e-14 on every frame). Start the exporter from it.
- `tools/preview.html` is the interactive preview (open in a browser): plays every move in DHR mono at
  true pixel aspect, with onion skin, frame stepping and a Moving/In place switch. Its `solve()` is the
  same maths as `skeleton.py`. Pose data also lives inline in this file; if poses change, update both
  or regenerate `poses.json` from it.
- `tools/exportPoses.py` writes `build/poseData.asm`: the shared poses and each move's steps.
- `tools/testRunner.py` assembles the game and tests it in a simulated IIe (`tools/sim6502.py`): drawing against a
  reference, cycle counts, the font, every move, scripted play, the room (with random play, walls, ledges and the mantle), the course (a scripted run through it), reach (the jumps, the lache and the wall kick against the editor's model), the title screen (its demo twice), the menus (every screen pixel for pixel, a course, practice), saving (the best times file and the tick), the tutorial (a scripted run through each room, a way back up after a miss, its text), and standard (each standard or
  expert room's routes, `course_routes`: the first is its reference time). Every test also fails if a game frame runs
  over (`checkFrameTime`). No disk image or emulator needed.
  The whole run takes about 9 minutes (room about 3.5, title about 1.5, draw, viewer, play and menu under a minute each). The simulator runs about 5 times
  faster than a real IIe, and skips the wait for the vertical blank when no sound is playing (`vblWaitIIe`), which doubles that. Run it after changing code
  or poses (`python3 tools/testRunner.py`, or just `draw`, `font`, `viewer`, `play`, `room`, `course`, `reach`, `title`, `menu`, `save`, `tutorial` or `standard`; `--png DIR` saves pictures).
  The screens in `menu.asm` don't flip pages, so their tests use `screen()` (run until one waits for input) instead of game frames.
- `src/game.asm` is the main program: main loop, animation, position and drawing set up, and the move viewer
  (development builds only: Tab in the test room switches to it and back, the user's choice, as the tests use it; arrows = previous/next move, Space = in place / moving, F = face the other way,
  down on the rope traverse = let go). The move's name is at the top (`TITLES` in `exportPoses.py`); changing move redraws
  it on both pages (`DIRTY_TITLE`), a pause of a few frames. He never reaches the top row of cells there (the test checks),
  so the saved scenery can keep the old name.
- `src/player.asm` is playing: joystick and keyboard, and which move comes next.
- `src/sound.asm` is the sound effects.
- `src/rope.asm` is hanging ropes: grabbing, climbing, sliding and leaping off.
- `src/ledge.asm` is ledges (the top corners of walls): grabbing, hanging, letting go, climbing up, and the wall run.
- `src/bar.asm` is bars (the lache): drawing them, catching one, the swing and the three releases.
- `src/kick.asm` is the wall kick: noticing a wall that stopped him, the press, the Plant and the launch.
- `src/course.asm` is the course: the start plate, the timer bar and the exit.
- `src/title.asm` is the title screen and its demo (see Title screen).
- `src/menu.asm` is the screens that don't move: the menu, the room selection (thumbnails), a course's results, the controls.
- `src/play.asm` is playing a course or practicing a room, and the times (see Menus and courses).
- `src/save.asm` is the best times on disk (see Best times).
- `src/line.asm` is the bottom line of text: the title's PRESS line, a course room's number and name, a room's text.
- `src/font.asm` is the font for titles, menus and the controls screen (see Font). Its glyphs are in `tools/font.py`, which writes
  `build/fontData.asm` (`--asm`) and pictures (`--png`, `--styles`).
- `src/room.asm` is rooms: unpacking one (`loadRoom`), drawing it, landing, edges and collisions.
- `src/draw.asm` is the drawing code that exists in both main and aux. `src/defines.asm` has zero page and hardware addresses.
  `src/start2000.cfg` is the linker config (see Building).
- `disk/` has the blank ProDOS template (volume `/DHGRUNNER`) and the built `dhgrunner.dsk`. `build/` is not in git.

## Building

- ca65 / cl65. Run `src\build.bat` from `src`: exports poses, assembles, builds `disk\dhgrunner.dsk`
  with `ac-windows` and starts AppleWin. Modeled on the user's newest project, HalfByteHero.
- `RUNNER.SYSTEM` is the game, a ProDOS system program (as in HalfByteHero, the user's choice): ProDOS loads it at
  $2000 and runs it there (`start2000.cfg`). The graphics pages need $2000-$5FFF, so the file is packed with its parts
  at their load addresses, and `startup` (`STARTUP` segment) moves them to where they run: `MIRROR`, `AUXDATA` and
  `CODE` to $6000 up (each last byte first, the top one first, as they overlap), then `jmp main`, which copies
  `LEVELS` to aux $0800 (`copyLevels`) before anything uses the screens. In the config `MAIN` is the file as loaded
  (cc65's AppleSingle header takes the load address and length from it) and `HIGH` is where it runs.
- cl65's `-I` is for C only; assembler includes need `--asm-include-dir`.

## Memory map

- Main $0800-$1FFF: the room in use at $0800-$0A47 (`loadRoom`'s arrays, ropes and bars), `AUX_COPY` at $1900 (256
  bytes: a room's level data, a name or text, copied from aux by `auxCopy`), and $1A00-$1FFF the best times file
  (`TIMES_DATA`, 512 bytes) and its 1K ProDOS buffer. The rest is free.
- Aux $0800-$1FFF: the level data (`LEVELS`: every room's packed data, name and text, about 1K so far, room for about
  60 rooms). The tables that point into it (`roomLo/Hi`, `roomNameLo/Hi`, `roomTextLo/Hi`), the course lists, course
  names and fingerprints are in main. `auxCopy` (in `MIRROR`, so it can switch RAMRD on and carry on in the aux copy)
  reads it 256 bytes at a time.
- $2000-$5FFF DHGR pages 1 and 2 (both banks). At the start, main's holds the file as ProDOS loaded it.
- $6000-$BEFF main: the program, starting with the `MIRROR` segment (`draw.asm`). It's about 21,100 bytes (to $B28A or
  so), so about 3.1K is left. ProDOS's global page is at $BF00.
- Aux: `copyToAux` copies `MIRROR` to the same addresses, $6000 up. It must end below $8000 (the linker checks).
  $8000-$BFFF is a clean copy of the scenery: main's half of the screen, then aux's. The rest is free.
- Zero page is shared by both banks (ALTZP is never touched), so it carries all data between the two copies.
- 80STORE must be off (`CLR80COL`), or `HISCR` selects aux instead of page 2.

## Display target

- Double hi-res, monochrome: **560 x 192**. A pixel is about 0.457 as wide as it is tall
  (`(4/560)/(3/192)`), so x is stretched by ~2.19 to keep proportions.
- In DHR, each row alternates 7-pixel groups between aux and main memory (aux byte, main byte, aux...).
- **Page flipping** for flicker-free motion. Both DHR pages tie up 32K across main and aux.
- **Mirrored drawing code in main and aux**, as in the user's MonoEdit project: draw in main, switch banks,
  and execution continues at the next byte in aux. `initMonochrome` also comes from MonoEdit;
  `initMachine` and `waitVBL` (IIe, IIc, IIgs) come from HalfByteHero.

## The character

- About **24 rows tall** on purpose: the 1 MHz 6502 can't push many pixels a frame.
- **Solid filled head** (an ellipse about 2 rows radius, stretched like everything else), always.
- Side view: near-side limbs solid, **far-side limbs dithered** (every other pixel **along the limb**, not by
  screen position: `(x+y)%2` made limbs flicker as he moved, and 45 degree ones vanish).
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
- `cx`: center the whole body horizontally. Used by the roll so it travels steadily.
- `dx`: sideways offset for one-shot moves that cross an obstacle.
- `hold`: how many ticks to show the frame (2 or 3 on crouches, hangs, apexes).

## Moves (26 animations, 130 frames, 80 different poses)

| Key | Move | Frames | Notes |
|---|---|---|---|
| run | Run | 8 | 4 + mirror; frame 3 airborne. Root motion from the planted foot |
| walk | Careful walk | 8 | Short stride, always one foot down, no flight |
| jump | Standing jump | 6 | Straight up; real height comes from jump physics |
| rjump | Running jump | 6 | Over a pit: push off, split, leg cycle, reach, land |
| vault | Kong vault | 8 | Dive, both hands plant, knees tuck through (the user chose this over a lazy vault) |
| climb | Ledge grab and climb | 7 | Reach, grab, hang (hold 3), pull up, mantle, crouch, stand |
| mantle | Short-wall mantle | 6 | Drawn for a 13-row wall (the game does 10 to 26): hands on top, knee up, no hang |
| wallrun | Wall run | 5 | Two steps up a tall wall; last frame = climb's Grab, so it chains into Hang |
| slide | Slide | 6 | Under an overhang with about 11 rows of clearance. **Dropped from the plan** (the user's choice): no overhangs or ceiling collisions, and down stays simple. Only in the viewer |
| roll | Landing roll | 8 | Drop, absorb, forward roll (one tucked pose rotated), come up running |
| rope | Rope traverse | 6 | Hand over hand on a horizontal rope over a pit: both hands, let go, swing and reach, then mirror. **Dropped from the plan** (the user's choice): the lache does its job of crossing wide gaps. Only in the viewer |
| ropeup | Rope climb | 4 | Straight up a hanging rope; knees clamp on reach, legs push on pull |
| turn | Turnaround | 7 | Run right, brake, skid, front-on pivot, push off and run left |
| idle | Idle 1 | 7 | Facing camera, still, taps left foot 3 times |
| idle2 | Idle 2 | 5 | Facing camera, checks watch (forearm across chest, head tipped) |
| letgo | Let go | 1 | Off a rope or ledge: hands open, arms still up (drawn 1.15x long, easing back from the rope's 1.3x) |
| fall | Fall | 2 | Arms waving, loops until his feet reach a floor. Used by every fall |
| land | Land | 2 | Short drop: standing jump's Land, then Stand |
| stand | Stand | 1 | Side on; after a while he goes to an idle |
| stop | Stop | 2 | From a run: the turnaround's Brake, then Stand |
| pivot | Pivot | 1 | Turning round from a stand or walk: the turnaround's front-on frame. `facing` flips when it ends |
| rland | Running land | 1 | Running jump's Land, then straight into the run's Down with the front foot staying put |
| lache | Lache | 6 | Caught on a bar, one swing through: Catch, Under, Sweep, Top, then Under and Swing back with no press (see Lache). Arms 1.3 times long |
| lower | Lower to hang | 5 | The ledge climb backward (Stand, Crouch, Mantle, Pull up, Hang), with his back to the drop: all the climb's poses |
| kick | Wall kick | 2 | Plant (foot on the wall, 1 tick, holding still) and Push (facing the other way, launching), then the running jump's leg cycle (see Wall kick) |
| cheer | Cheer | 10 | At the exit, front-on: elbows out, fists pumped up over his head and down 3 times (the user's idea), bouncing; starts and ends on Idle 1's Stand |

All frames were checked: no limb goes into a wall or box, below the ground (outside a pit), or off screen.
Some poses are deliberately identical so moves share them and chain without a jump: the run's Contact is the Approach
of the vault, slide, wall run and mantle. Keep them the same if either changes. Small differences between neighboring
frames of a move (foot tap, watch glance, reach/grab/hang) are the animation: don't merge those.

The user is fine with the slightly stiff, retro feel of the motion and may revisit it later.

## Data format (agreed)

- The first plan was to ship angles + bone lengths and bake endpoint tables at level start, so other body builds
  (per level or enemy) would cost under 1K each. **Dropped:** the user is happy with the one character, so the
  exporter's finished endpoints are what ships.
- Per frame, the baked table stores **joint endpoints as signed byte offsets from an anchor** (about 22 bytes).
  Facing left = subtract the x offset instead of adding. The symmetric head needs no mirroring.
- Extra per-frame data:
  - **dx, dy as full 12.4 values (2 bytes each)**: root motion, so the planted foot or gripping hand doesn't
    slide. Same format as the position, so moving is a plain 16-bit add.
  - **duration** (ticks to hold; a tick is `POSE_TICKS` = 4 game frames, or `RUN_TICKS` = 3 while running)
  - **bounding box** (for erasing and rough collision)
  - **flags**: which limbs are dithered, and whether this frame is an **exit frame** (can be interrupted)
- Player position: **12.4 fixed point, 2 bytes per axis** (0-4095 whole pixels covers 560 wide with room to
  spare). Getting the pixel x means shifting right 4 across two bytes, once a frame.
- As built, the data is split so poses can be shared. **Pose** (27 bytes, stored once): joints, bounding box, dither flag.
  **Step** (6 bytes, a list per move): pose number, dx, dy, duration. The duration byte also has
  the exit flag (bit 7) and a sound to start (bits 4-6), so a duration can be at most 15.
  Bit 7 of the pose number swaps the near and far limbs, which only changes which side is dithered, so the second
  half of the run and walk is free. The exporter finds exact matches itself; make poses match in the pose data.
- Facing left (`facing` = $FF): `prepareFrame` negates each x offset with an EOR, and the + 1 goes into `anchorMod` once.
  `animate` subtracts dx instead of adding it. The turnaround's last frames are already stored facing the other way,
  so `facing` flips when the move **ends**, not partway through.
- Total: 80 poses and 130 steps, about 2.8K. The two dropped moves, kept for the viewer, use 9 poses no other move
  does (rope traverse 5, slide 4): leaving them out of the game is the first way to make room if poses run short. At most 85 poses (`findPose` multiplies by 27 with a byte for pose * 3).
- The exporter writes finished endpoints (no baking at level start: one character only).
- The root (anchor) is x at the hip, y on the floor. Pinned poses and poses in the air (`free: true`, or `air` in a one-shot
  move after its first frame) use hip + leg length instead, so the body follows a smooth arc while the legs tuck. When a hand or foot stays put between two frames, dx/dy
  comes from its rounded offsets, so it doesn't slide even a pixel.

## Rendering plan

- Bresenham lines straight into DHR: row address lookup, x -> byte and bit mask tables, bank select.
  Any horizontal position for free, so **no pre-shifted copies and no masks**. (Pre-shifted sprites were
  estimated at about 57K for 7 shifts, which is why we chose lines.)
- **Walk each line once, switching banks mid-line.** Every 7 pixels the line crosses into the other bank:
  `CrossBank` flips RAMRD/RAMWRT and execution carries on in the other copy. All line state is in registers or
  zero page, so nothing is mirrored but code and tables. (The first version drew every line twice, once per bank.)
- The code is identical in both banks; only `nextBank` (1 byte) differs. Y = x / 14, X = 1..7 is the pixel in this
  bank's byte, and `bitMask` is 0 at X = 0 and 8, so a crossing is found by the plot itself with no extra test.
- There are 8 line loops: flat/steep, right/left, solid/dithered. Dither is every other column
  (flat) or row (steep), starting with the line's first pixel.
  The head is always 4 rows (5, 7, 7, 5 pixels).
- `restoreBox` erases him by copying his box back from the scenery in aux, so anything can be behind him. It runs in aux,
  both banks in one trip down the rows, one unrolled loop per width. Scenery is drawn once, by `setUpScene`.
- Dithered limbs: plot every other pixel along the line.
- **Measured cost** (6502 simulator): a run frame is about 11,000 cycles: 6,100 drawing, 3,200 erasing, 1,700 setup.
  The worst pose (vault takeoff) is 12,300. A 1/60 s frame is 17,030 cycles. The loop is locked to **30 fps**, split around
  a vertical blank (erase and set up, wait, draw, wait, flip), so each half has plenty to spare.
- **Frame check** (`checkFrameTime`, from HalfByteHero, development builds only): just before each wait, was that half
  longer than 1/60 s? Each half starts at the start of a blank, so being in a blank then means the next one, unless the
  half was shorter than the blank (4,550 cycles): the first half can be (about 3,500 in the roll), so `NotePicture`
  samples during it, and only a blank after the picture has been seen counts. Spills are counted in `missedFrames` (first
  half, second half) and flash a 7-pixel mark at the top left (row 5, `FLASH_ROW`, in rooms with a time). Halves that are
  slow on purpose aren't counted (`SkipFrameCheck`): a new scene, starting a room again (`loadRoom` is about 13,400
  cycles), the bottom line's letters and clearing it, the viewer's title. Not checked on a IIc (its flag is a latch the
  wait leaves set). The simulator models the blank, so the tests run the same check: **every test fails if a half runs
  over**, and `play` checks a slow half is caught. Measured over the tutorial: the first half 3,500 to 11,200 cycles, the
  second 5,400 to 13,000 (of 17,030).

## Controls (proposed, context-sensitive like Prince of Persia)

- **Built:** left/right runs, with **button 1 held = careful walk** (the user tried it the other way round and changed it:
  he mostly runs, and run + jump should be easy). Also closed-apple, and the arrow keys work without a joystick. Running the other way triggers the turnaround; from a walk or stand it's the pivot.
- Button 0 (or open-apple): jump. **Built:** standing or walking = standing jump, running = running jump, box ahead = kong vault, low wall ahead = mantle, tall wall ahead (running) = wall run, in the air against a wall's side = wall kick.
- Up/down (joystick or arrow keys): **built** for hanging ropes, ledges and the mantle, see Ropes and Ledges. Still to come:
- Down: drop from a ledge or rope; held on landing = roll. **No slide** (the user dropped it: no overhangs, and fewer jobs for down).
- Let go: **built**, a run brakes first. After about 3 s he goes to Idle 1 or 2 at random, with a random pause first.

### Reading the joystick cheaply

**As built** (3 zones, X and Y together): the timer is started just before `prepareFrame`, whose time hardly varies, and tapped
partway through it and after it, at about 91 and 160 of 255. If `prepareFrame` changes length, check the taps
(`testRunner.py play` prints them) and adjust `PADDLE_JOINT`. PREAD is used once at startup to see if there is a joystick.

The original idea: the ROM PREAD wastes time in delay loops. Instead, strobe PTRIG ($C070) once per game frame, then check
bit 7 of the paddle inputs at a few fixed points during drawing (for example after 2, 4, 6 and 8 lines).
The first checkpoint where the bit has dropped gives the zone. Line drawing isn't fixed length, so zone
edges wobble: use wide bands and some hysteresis. The timers run up to about 3 ms, so strobe only once a frame.

### Transitions between moves

- **Built:** `"exit": true` in the pose data sets `STEP_EXIT`. Run and walk: Contact and Passing. `chooseMove` changes move
  only on those steps, `moveEnded` picks what follows a finished move. Walk and run swap at the same step, in stride.
- Use exit-frame flags (for example the run's foot-contact frames). Buffer input and switch at the next exit frame.
- Design moves to share start and end poses (wall run ends on the climb's Grab; the turnaround's front-on frame links to idle).
- For anything else, blend two frames at runtime by averaging endpoints (an add and a shift per point).

## Sound

- HalfByteHero's routines: one sound at a time, played by `waitVBL` while it waits, so sound never costs a frame but
  gets rougher as frames fill up. Each sound is pitch, slide, length and noise (added here: a random amount per delay,
  for footsteps and skids).
- Sounds start with a step: `"sound": "skid"` on a frame in the pose data (and the preview). To add one: a name in `SOUNDS`
  in `exportPoses.py` and a column in the tables in `sound.asm`, in the same order. At most 7 can be started by steps;
  code can call `playSound` with any.
- So far: step, runstep, skid (stop and turnaround), land, jump, hand (hands on something solid), rope (steps can start only these 7), and open, slam, dum1, dum2, thud (code only), and tunes (`playTune`): win. The user likes the first four as they are: don't retune them.
- **Add sounds along with each new sequence** (the user asked for this).

## Jumping

- While `dropState` is `DROP_FALLING`, steps only give the poses: `fall` moves him by `fallSpeed` (signed, gravity) and
  `airSpeed` (forward), and he lands on any floor he reaches (`findFloor`). The moves' own dx/dy are only used in the viewer.
- Speeds are constants in `player.asm`. Both are about 16 rows high. The running jump goes forward at the run's
  speed (2 pixels a game frame), so jumping is never faster than running, and is 46 pixels long.
  If a jump is made longer, its steps must last as long (`hold`), or he goes to the `fall` loop before landing.
- A press is remembered for `JUMP_BUFFER` game frames until an exit step. Holding the button doesn't repeat.
- Running off an edge he can still jump for `LATE_JUMP` game frames, or the press he made just before counts.
- A running jump landing with the direction still held runs on (`rland`), otherwise he stops on its Land.

## Test room

- Rooms are in `tools/levels.json` (see Level format). The rules below are checked by `exportLevels.py` where they can be.
- A floor is a line he goes through on the way up and lands on on the way down: row, first and last column of 7 pixels.
  The bottom floor must go right across. A floor is **at least 2 columns** wide (the user's choice), so it can't be
  mistaken for a bar (Lache).
- A box (row = the line it stands on, first, last column) is a floor with solid sides, 6 rows high and 2 columns wide,
  the size the vault is drawn for. Boxes go first in the list, need about 7 columns of clear floor on both sides, and
  mustn't be where he could jump up into one from below.
- A wall (top, base, first, last) is the same but taller and walkable on top. Only boxes (6 rows) can be vaulted.
  Walls go after any floor that runs along their top, so he stands on that floor, not the wall. The first one (34 rows,
  at the bottom right) replaced the two steps there (the user's choice). A floor mustn't cross a wall's side: the side is
  drawn a byte at a time and would cut it.
- A wall one column wide is a **thin wall** (for the title's box: the user didn't want its sides as double lines): a single
  line down the middle of its column (`THIN_PIXEL`), with its sides, corners and collisions on that line, and both walk
  limits on it as for a box. The line starts a row below its top, because `drawPixels` stores whole bytes and would cut a
  floor along the top; that floor draws the corner.
- He is on a floor while his hips are between its ends. Running goes off the edge (`runOff`). Every other move stops
  `WALK_MARGIN` before it (`checkEdges`), so braking and turning near an edge are safe too.

### Vault

- Jump while running at a box, or pushing toward it from a walk or stand, vaults it if it's within `VAULT_RANGE`.
  Further away it's a running jump. Without jump he stops beside it.
- Takeoff and Dive move him the same distance every game frame (`moveVault`) to the exact spot where his hands land on the
  box, wherever he started. From Plant on, the steps' own dx/dy take over. In the viewer and preview the drawn dx is used for
  all of it, and he goes back about 11 pixels between Dive and Plant.
- The same idea (glide to an exact spot, then play the drawn motion) should suit the climb, mantle and wall run.

### Ledges

- **Only the top corners of walls** are ledges (the user's choice; floor ends aren't, so the test room plays as before).
  Walls `LEDGE_MIN` (27) to `LEDGE_MAX` (42) rows tall can be climbed: hanging, his feet are 25 rows below the top.
- Up facing a wall within `LEDGE_RANGE` jumps at it (gliding to it in 4 game frames, so he grabs on the way up). Up held in
  the air grabs any ledge his hands reach, as does a running jump at a wall with up held. Grabbing snaps him to the climb's
  Grab step with his hand on the corner pixel.
- He waits at Hang until up is held; held all along he climbs straight up. Down or jump lets go (`letgo`, `GRAB_DELAY`
  as with ropes). The steps' own motion takes him up and over; `climbed` stands him on the floor along the top.
- Sounds: hand on Grab, step on Crouch.
- **Lowering (built):** down, standing on top of a wall he could hang from with its corner behind him (facing away from the
  drop), within `LOWER_RANGE` (15 pixels) of where the climb leaves him (`LOWER_X` in front of where he'd grab that corner),
  from a stand, walk or idle: `lower`, the climb backward. During its first step he moves evenly to the exact spot, then the
  steps take him down, and `lowered` puts him exactly at the climb's Hang (the backward steps end within a fraction of a
  pixel of it). He hangs on while down is still held (`hangWait`); down again lets go, up climbs back to the same spot. The
  floor along a wall's top usually ends at the corner; on the title's box it carries on, and he passes down through it
  as the climb passes up through it. Sounds: step on Crouch, hand on Mantle.
- **Wall run:** jump while running at a wall within `WALLRUN_RANGE` (or up while running at one), up to `WALLRUN_MAX` (48)
  rows tall, so it reaches walls the jump can't (over 42). During Plant he moves to where Plant is drawn (straight there if
  he's already past it, so his foot never goes into the wall), then the steps' own dx; upward he moves evenly from Plant to
  Grab (`WALLRUN_FRAMES`, 12 game frames) to the hang, stretched or squashed for the wall's height. At Grab he goes into
  the climb, so he hangs until up is held. Sounds: runstep on Plant and Step up, jump on Push.
- **Mantle:** walls `MANTLE_MIN` (10) to `MANTLE_MAX` (26) rows. At Hands down his feet are 10 rows below his hand, so the
  lowest leaves them on the floor and the tallest is the height of a jump; ledges start at 27, so with the wall run every
  wall from 10 to 48 rows has a way up. Up or jump facing one within `MANTLE_RANGE` (32 pixels), from a stand, walk or run,
  starts at Reach (the Approach is the run's Contact). During Reach (`MANTLE_FRAMES`, 8 game frames) he moves evenly to
  Hands down with his hand on the corner pixel, then the steps' own motion takes him onto the top, and `climbed` stands
  him there. Up held in the air also mantles a low wall his hands reach (`tryLedge`). Sounds: jump on Reach, hand on Hands
  down, step on Crouch. The test room has no low wall: the test moves the room's wall (`wall_game`).

### Ropes

- A rope is column, top, bottom in the room. Up next to a rope grabs it, from the floor (at an exit step) or any time in the air.
  Down grabs too, but only in the air. After letting go he can't grab again until up and down are released.
- On it: up climbs with the drawn motion, **down slides** (the user prefers it to climbing down), left/right flip him to the
  other side, jump lets go, or leaps that way with left/right held. He stops at both ends. Sliding onto a floor gets him off.
- He can climb until his feet are 25 to 32 rows below the top, so a floor to leap to can be about that far down.

### Lache (built: the user's idea)

- Swinging on a **fixed bar** (nothing moves; row and column in the room, 3 bytes). Drawn one byte wide (7 pixels,
  like a rope's top) with **end caps**, a pixel under each end (the user's choice), so it looks like a bar in two brackets
  and not a floor (floors are at least 2 columns). He lets go to fly across a gap wider than a running jump can. Bars
  are `"bars": [[row, column]]` in a room, from row `BAR_MIN_ROW` (34) down: a late release takes his head about 29 rows
  above the bar, and he mustn't reach the time bar. At most 8. `lbars`, `LBAR_*` in the code (the time bar has `bar*`).
- **Catching is automatic:** a jump or running jump that brings his hands within a few pixels of a bar catches it,
  checked in every fall like ropes and ledges. **Down held: no catch**, so he drops past a bar to a floor below.
- **One swing straight through**, a one-shot move like the vault, then `letgo` and `fall`. No hanging on the bar and
  no climbing. **Frames drawn and approved** (the user: "keep it as is"): Catch (hand sound), Under (early release),
  Sweep (on time), Top (late, hold 2), then for no press
  Under and Swing back. Each is one swing angle: hands pinned to the bar, body along the angle, arms 20 degrees in front
  of it and drawn 1.3 times long (as on the rope traverse) so they show clear of the head. 6 new poses (78 of 85 then).
- **Catching** (`tryBar`, first in the air, before ropes and ledges): when his hips are within `LBAR_REACH` (8 pixels)
  across and `LBAR_NEAR` (3 rows) up or down of where Catch puts them (`CATCH_X` 21 pixels behind the bar's middle pixel,
  `CATCH_Y` 25 rows below), or went past that height since the last game frame (like ledges), he snaps there at Catch.
  The steps' own motion then keeps his hands on the bar. A standing jump catches a bar about 41 rows above the floor.
- **Jump releases, and its timing sets the arc** (the skill, chosen over automatic release, which played itself): a press
  at Under, Sweep or Top (`swing`; one at Catch waits for Under) lets go with `releaseUp` and `releaseForward` for that
  step, then Let go and the normal fall. Early (16 up, 56 forward, in 1/16 a game frame) is low and short, on time (40, 64)
  goes about 96 pixels past the bar, late (56, 24) high and short (see the table below: the two shorts differ). The jump sound plays. **No press: he swings back and
  drops** (`dropOff`), costing time (no dying, as everywhere). The bar he let go of (`lastBar`) can't be caught again
  until he lands.
- **Chains:** after the release he's in the normal fall, so a bar on the arc is caught and swung through again, and
  a row of bars is a rhythm (catch, press, catch, press). Sound: hand on each catch. Bars at the same height chain
  on time 16 columns apart (the test).
- **Editor:** the Bar tool (`L`), and the reach preview draws all three releases from the selected bar both ways
  (left dimmer), outlining the bar or floor each reaches; jump arcs show catches too. `LACHE` in `editor.html` has the
  catch, the releases' starting points and speeds; `testRunner.py reach` checks them against the poses and the game
  (the catch from a jump, each release frame by frame, the drop, down passing a bar, and a chain of two).
- **Timing:** each swing step is one tick, 4 game frames (133 ms), and Top 2 (267 ms). So the on-time window (Sweep) is
  4 game frames, with early (Under) before it and late (Top) after: the tightest timing in the game.
- **Where each release lands** (measured in the game: his feet, in rows below the bar, and pixels past the bar's middle):

  | Release | Lets go | Feet top out | Lands on a floor 0 / +10 / +20 / +30 / +40 / +60 rows below the bar |
  |---|---|---|---|
  | Early | +28, -8 | +26 (barely rises) | - / - / - / 24 / 41 / 62 |
  | On time | +27, +16 | +16 | - / - / 80 / 100 / 112 / 132 |
  | Late | +18, +36 | -5 (above the bar) | 66 / 74 / 78 / 82 / 86 / 92 |

  Early is low and short: it never rises and lands close. Late goes high and drops nearly straight down, so it lands
  further than early, about where on time does on a floor 20 rows down, and it's the only one that reaches a floor at
  the bar's height or above. A standing jump catches a bar from a floor 41 rows below it.
- **Level design (the user's plan):** standard rooms don't need the on-time release. A bar there is laid out so a miss
  still gets somewhere (a floor wide enough for early, on time and late, or one each can reach), and on time is only
  faster. Expert needs the timing: landings only the on-time release reaches (far), or only the late one (high), and
  chains. A floor 1 to 3 rows above the bar is late only (his feet top out 4.8 rows above it, so 4 misses): he lands about
  60 to 64 pixels past the bar's middle, so its near end must be at most 9 columns past the bar's. The tutorial's LACHE room stays as it is (a miss has a way back up). If it's still too tight, Sweep could be
  held 2 ticks (doubling the window, but slowing the swing).
- **Not yet:** a room with bars (the test room has none, so the other tests are unchanged).
- **Tutorial:** the LACHE room (see Tutorial).

## Wall kick (built: the user's choices)

- A tic-tac: in the air, moving into a wall's side (so it stops him), a **fresh press** of jump (from 4 game frames
  before touching it to 6 after) plants a foot and kicks him back the other way. The side must reach at least 8 rows
  above his feet, with its base at or below them (so not boxes, and low walls stay for the mantle or landing). Up held
  still grabs a ledge his hands reach.
- **Plant** (new pose, 1 tick, 4 game frames, holding still; sound step), then **Push** (new pose; facing flips; sound
  jump) at **36 up, 32 away** (1/16 rows and pixels a game frame): he rises 9 rows (a standing jump is 16.5) and is back
  at his starting height 34 pixels out, never faster than the run. Then the running jump's leg cycle and the normal
  fall, with its landings and catches.
- **Single kicks, no shafts:** no second kick until he lands or catches a rope, ledge or bar. With no air steering he
  can't come back to the same wall anyway; this stops climbing between two facing walls.
- Uses: a quick way up and back the way he came, a running jump into a wall then a kick reaching about 25 rows up.
- **As built** (`kick.asm`): when `limitBoxes` stops him in the fall (`boxHitIndex`), `noteWall` starts `wallTouch`
  (`KICK_LATE` game frames) if the side is tall enough; `tryKick`, last in the air after the bar, rope and ledge
  catches, kicks if a fresh press is in the jump buffer no older than `KICK_EARLY`. He goes back `KICK_BACK` (10 pixels)
  so the Plant's foot touches the wall's side, `moveKick` launches him at Push (`airSpeed` is signed now: negative is
  backward), and `kicked` flips `facing` and joins the running jump's leg cycle. No catches during the kick's 2 steps.
  `kickUsed` is cleared whenever he is on something, a floor, rope, ledge or bar (`kickReset`, first in `animate`).
- **Editor:** `KICK` in `editor.html` (speeds, side, the step back and the Push step's motion); a selected wall's reach
  shows the highest kick off each side (light green). `testRunner.py reach` checks the path frame by frame, the foot on
  the wall, the window (4 before to 6 after; a press held from the jump doesn't count), one kick between two walls,
  and the side needed (8 rows).
- **Tutorial:** the WALL KICK room (replacing LOWER, the user's choice).

## Falling (decided)

- **No dying and no fall damage.** A long drop costs time instead: he holds the roll's Impact crouch longer.
  Holding down to roll avoids that and comes up running.
- Gravity moves him, not the animation: the fall frames have no motion of their own. `fall` in `game.asm` adds
  `GRAVITY` to the speed each game frame, up to `MAX_FALL`.
- Every fall uses the same `fall` loop; only the way in differs. Rope or ledge: `letgo`. Running off an edge: the running
  jump's Leg cycle, keeping his speed. Jumps: the jump's Fall or the running jump's Reach.
- Landings: `land` for a short drop, the running jump's Land when moving forward.
- **Long drops (built):** more than `LONG_DROP` (20 rows, from the highest point, `fallTop`) and he holds the roll's Impact
  crouch: 15 game frames, one more for every 2 rows further, at most 30 (the user agreed these numbers), with a thud.
  With down held as he lands he rolls instead, losing no time and running on, but only with `ROLL_ROOM` (64 pixels) of clear
  floor ahead; without it he lands as from a short drop (no penalty). Down does nothing else on landing.
- **The careful walk stops at edges** instead of falling. An edge wobble is a possible extra.
- Built: running off edges, the walk stopping at them, letting go of ropes and ledges, the long-drop crouch and roll, and
  lowering himself from a wall's edge into the hang (see Ledges: only walls' corners, like grabbing).

## Course (the user's idea)

- Each screen is an obstacle course with an **exit to reach within a time limit**. Stepping on the **plate at the start opens
  the exit and starts the timer**; stepping on it again always starts over. **Space** puts him back at the start.
- **Time is a bar across the top 3 rows** (the user's choice), shrinking smoothly. If it runs out the exit **slams shut**
  (no half-shut door: the user wants to avoid its corner cases), but he can carry on practicing. Reaching the open exit
  stops the bar. Three descending notes at 2, 1 and 0 seconds left (the last is the slam), and a jingle at the exit (the user's ideas).
  At the exit he **cheers** (`cheerPending`, `startCheer`): a run brakes first (Stop), a walk stops, a stand or idle goes
  straight into it, anything else waits until it ends. Input is ignored during it (no exit steps); then he stands and
  can carry on. The jingle is its sound (steps can't cut off a tune). Neither the plate nor the exit is solid.
- The test room (the user's layout) is the only room in the **test course** (the user's choice: it was going to be the
  first level, but the user will make the real levels with the editor). **The test course isn't part of the final game**
  (development only: the menus and a release build leave it out). Start bottom left, plate on the bottom floor, up the rope in the
  pit, over the box, up the steps, along the top floor, over its box, catch the tall rope in the gap, climb, leap to the
  exit on the high floor at the left. One plate, one exit and the time (30 s) are the room's (`levels.json`). The scripted run in
  `testRunner.py course` takes 15.1 s. Later levels: several plates to press in order (the next one drawn solid was
  Claude's suggestion).
- Things that change are drawn in the saved scenery at once and on each page (`pageDirty`) between erasing and drawing
  him. He can't reach the top rows, so the bar is only drawn on the pages (`drawBar`, in the second half of the frame).
- Sounds that must be heard (open, slam, the countdown, the jingle) use `playImportant` or `playTune`, which steps' sounds can't cut off.

## Font

- Line drawn, for screens that don't move (titles, menus, the controls). Cells are **28 pixels by 24 rows** (20 x 8 on the
  screen), or at **double size** 56 by 48 (10 x 4), from the same data with every coordinate shifted left once more.
- Glyphs are polylines on an 11 x 16 grid (x 2 pixels a unit, so units are about square; y 1 row). One byte a point
  (y * 16 + x), $0F lifts the pen, $FF ends. A-Z, 0-9, `. : ! ?`, `^ _ < >` for the arrows, and `[` `]` for joystick
  buttons 0 and 1 (a ring with a small 0 or 1: the user's idea), so text is plain strings, and `*` for a best time (three
  crossing lines, half height), and `,` (for the tutorial's text). 48 glyphs.
- Style (the user's choices): as few lines as still read clearly, squared off. A is 3 lines, C is 3 (not 2). B, D, 0, S
  and I are kept apart from 8, O, O, 5 and 1 on purpose.
- Pens: normal 2 pixels by 1 row (4 by 2 doubled, so double size looks the same, only bigger), `FONT_THIN` 1 pixel, and
  `FONT_DOTS` every other pixel along each line. Any combination; **thin dotted is for menu items that can't be chosen**.
- `drawText` (string at A/X, `textCol`, `textRow`, `textStyle`, or the `DrawText` macro), `drawChar`, `clearText`. It ORs
  onto page `drawPage`. The pen is one OR of a mask per row (`spanFirst`, `spanSpill` for what runs into the next byte),
  and aux bytes go through `plotPixel` in the mirrored code. About 15,000 cycles a character (41,000 doubled): draw on
  the hidden page and flip.
- `testRunner.py font` checks every glyph in every style at both sizes against `font.py`'s `draw()`, pixel for pixel.

## Game structure (the course idea means fixed screens, like option 1)

1. **Flip-screen vertical climber**: a fixed screen of obstacles, start at the bottom and climb to the top;
   a rope at the top leads to the next screen, where he appears climbing up from the bottom. Static
   background drawn once to both pages, so only the runner is redrawn.
2. **Auto-scrolling runner**: always left to right, keep up with the scroll. Obstacles and background are
   **outlined rectangles only** (horizontal edges are whole-byte runs, vertical edges one bit per row),
   redrawn at new x positions each frame. Scroll the world at a **steady** speed (the run's average), not
   per-frame dx, or the world lurches with his stride; use a dead zone if the camera follows him.

**Starting point:** a non-scrolling test room with joystick controls and a few obstacles at fixed, known
positions (walls, boxes, ropes, a pit) to tune the feel before choosing a structure.

## Title screen (built: the user's design)

- The room called **TITLE** in `levels.json` (no course; `exportLevels.py` requires it): a big box, its top a floor right
  across the screen like the bottom one (the climb out at a corner carries him past the side, so the top must carry on;
  the user suggested climbing the outside instead, which has no way out of the box), its sides thin walls (columns 6 and 73,
  124 rows), a rope hanging from the top by each side (columns 8 and 71; the user asked for the second, for symmetry).
- In it **D.H.G.** (thin pen) over **RUNNER**, both double size (the user's choice of periods and a thinner D.H.G.:
  "D.H.G.RUNNER" is 12 characters and only 10 fit at double size, and D.H.G. lines up over RUNNER exactly).
  `drawScene` draws them (`drawTitleScreen`) into the scenery, so he passes in front of them.
- He starts in **Idle 1** under the R. After 10 s **PRESS [ TO START** types itself out on the bottom line (`line.asm`).
- **The joystick doesn't move him** (the user's choice). Either button or **any key** goes to the menu (the user's choice),
  apart from Esc (quits). Only a fresh press of a button counts (`freshButton`, `buttonsHeld`), so
  one still held from the game (walking when Esc was pressed) doesn't start it again; and one still held when a room starts
  isn't a jump. **Esc in the viewer, or in the game on its own (the tests, Tab back from the viewer), comes back to the title.**
- **The demo** (always on screen, so nothing appears or vanishes: the user's idea): after 20 s, and 15 s after each one
  ends, `demoScript` plays the real game with a list of (game frames, inputs) in place of the joystick, plus `DEMO_CHEER`
  and `DEMO_WATCH`. Run right (the side stops him), cheer, back left to the rope, climb it, leap at the corner (up let go
  for 2 frames first, or `grabDelay` stops the grab), climb onto the top, check his watch, run to the far end (the screen
  side stops him), lower himself over the edge, let go, the long drop's crouch, run back under the R (about 50 s).
  Every part that follows a random idle ends somewhere fixed (a wall, a rope, a corner, the screen side), so it doesn't
  drift as it loops; only the last run is timed, from a fixed spot. `testRunner.py title` plays it twice and checks each
  stop. After changing the room or the moves it uses, run that test.

## Menus and courses (built: the user's design)

- **Everything is unlocked** (it's a time trial, so players pick what they like). Each screen has its own loop and never
  returns: it starts something and goes back to the main loop with the stack thrown away (`restartLoop`), so they never
  nest. They draw on page 1 where it can be seen, so text and thumbnails appear one at a time.
- **Esc goes back a step:** a course room -> the menu, practice -> the room selection -> the menu -> the title -> quit.
  On the screens (not in a room), **button 1 goes back too** (the user's idea); on the title either button still goes to
  the menu. The results and the controls go back to the menu on any key or button. Up/down/left/right (arrows or
  joystick, which repeats while held), and button 0, Return or Space to choose. A button held as a screen starts must be
  let go first (`freshButtons` takes their state then), but one pressed while it draws counts. The joystick is read by timing both paddles together
  (`readStick`), as the ROM's PREAD can only do one.
- **The menu:** **D.H.G.RUNNER** at normal size at the top (the user's choice, no space), a line right across the
  screen halfway between it and the items (`MENU_LINE`: row 35, or 23 with TEST; the user's choice over an underline), then TUTORIAL (where the cursor starts), STANDARD, EXPERT,
  PRACTICE, CONTROLS, QUIT (back to ProDOS at once, the user's idea), and TEST in a development build (the default;
  `-D RELEASE` leaves out the test course). The items end on the bottom row, so with TEST they start a row higher. Thin dotted
  for what can't be chosen (a course without rooms, so far expert); the cursor skips those. A `>` cursor.
- **A course** plays its rooms in order (at most 12). Each starts with **its number and name typed on the bottom line**, centered ("3: BOXES", the user's choice). At
  the exit: the jingle and the cheer, then `NEXT_DELAY` (1 s) after the cheer, the next room; **a button press, Space or
  Return goes on at once** (the user's idea). Time running out is as everywhere (Space or the plate to start over).
- **The results** after the last room: each room's time in seconds and hundredths, always 2 cells of seconds so they line
  up (" 5.20", a space rather than a 0: the user's choice) (two columns of 6, or one in the middle),
  a **`*` on a new best time**, and **TOTAL** as minutes, seconds and hundredths, with a `*` if it's the course's best.
  Times are kept in game frames (1/30 s) and shown in hundredths (the user's choice) through a 30-byte table
  (`hundredths`: 00, 03, 07, 10 ... 97), so they're exact to the frame. A room's time is the
  timer's run only, from the last press of the plate to the exit (the user's rule), so retries don't count.
- **Practice** (from the room selection) is like a course room, but after the cheer (and `NEXT_DELAY`, or at once on a
  button or Space) it goes back to the room selection with the same room chosen (the user's choice: picking it again is
  quick, so it replaced staying in the room with PRESS ESC TO END).
- **The room selection** (the user's design, replacing a 4 x 3 grid that had no room for the course's best): the course's
  name at the top, with ^ and the down arrow in the corners when there's another course, and **BEST** and its best total
  under it (thin pen); a page of **3 thumbnails** across the middle, with `<` and `>` at the sides when there are rooms
  that way; the chosen room's number and name as in a course (`putNumberName`: "5: MANTLE"), and **BEST** and its best
  time (thin), at the bottom. Two lines right across, as on the menu, make three bands: the course, its rooms, the
  chosen room (rows 55 and 136, 13 rows from the frame, the same with or without a best time). Labeled with the word,
  so `*` is only on the results (a new best). Each thumbnail is the room at **1/4 size** (140 x 48), drawn from
  `loadRoom`'s arrays with thin lines (floors, boxes and walls, ropes, bars, the exit), in a 152 x 56 tile whose edge is
  the frame round the chosen one, drawn with EOR (`xorPixel`), so drawing it again takes it away. Left and right go from
  room to room, turning the page past either end of it, and stop at the course's first and last; up and down change
  course (tutorial, standard, expert, then test in a development build), at its first room.
- **Best times** (each room's, and each course's total): a course run, practice and the test room all count. Saved on disk
  (see Best times).

## Best times (built)

- **On disk** (`save.asm`): the file `RUNNER.DATA` (BIN), next to the game (named to match `RUNNER` and `RUNNER.SYSTEM`: the user's choice). `loadTimes` reads it once at the start; `saveTimes`
  writes it when a screen opens (`screenStart`) and when quitting, only if a best time changed (`timesDirty`). Never during
  play, as the drive would make him stutter. Any error (no file, a write-protected disk) just means the times aren't kept,
  and it doesn't try again until there's a new best time.
- The file: a count, then 4 bytes for each time: a **fingerprint** and the time in game frames. `exportLevels.py` writes
  each room's (a CRC-16 of its packed data, not its name) and each course's (from its rooms', in order) as `roomIdLo/Hi`
  and `courseIdLo/Hi`. So adding, moving or renaming rooms keeps their times, a room whose layout changes starts afresh,
  and records that match nothing are dropped at the next save. At most 127 times (512 bytes).
- **The tick** (`setTick`, `drawTick` in `course.asm`): 2 rows under the time bar (rows 3 and 4), at where the bar ended
  when the room's best time was set, so while the bar is still longer than it he's ahead. Like the bar, only on the pages
  (from `drawBar`), as he can't reach the top rows. Rooms with a time keep rows 0 to 5 clear (`TOP_ROW`: the exporter and
  editor check). It moves as soon as he sets a new best, at the exit.
- The simulator has a stand-in for ProDOS's MLI (create, open, read, write, set EOF, close on `Machine.files`; QUIT still
  stops it), and `testRunner.py save` checks the file, reading it back, a short file, a write-protected disk and the tick.
- **The bottom line** (`line.asm`): game rooms keep **nothing below row 168** (`LINE_ROW`), so the font's bottom row of cells
  is free for a line of text (the user's rule; the exporter and editor check it, and the editor shades that strip). The
  test room is exempt (development only) and never shows a line; the header's flags byte says which rooms keep it free. A
  line types itself out, centered, a letter every 4 game frames with a click. Letters are slow, so each page catches up one
  a game frame (`DIRTY_LINE`), which makes those game frames slow. He never gets down there, so letters are only on the
  pages: `setUpScene` draws them again (`newPages`), and `DIRTY_CLEAR` clears the rows from 170 down.
- Room names are at most 16 characters ("12: " and the name fill the line) and game rooms' times at most 99 s (so a results
  line, "12 99.97*", fits in its 10 cells).

## Tutorial (built: a first draft, for the user to refine in the editor)

- **12 rooms** (the most a course holds), one or two new ideas each, in this order: RUN (and the plate and exit), JUMP,
  JUMP UP (a standing jump up through a floor), VAULT, MANTLE, CLIMB, WALL RUN, ROPES (grab, climb, leap; not "ROPE":
  `ROOM_ROPE` is taken), ROLL, WALL KICK (a running jump into a wall too tall to climb, then kick back up onto a floor 21
  rows up; it replaced LOWER, the user's choice, so lowering and walking aren't taught, and comes after ROLL as it's
  harder: from too far away he hits the wall too low, so the text says to jump close), LACHE, FINAL (everything).
  Claude drafted them (the user's choice) and the user refines them in the editor.
- **No dying, no pits** (the user dropped restarting pits): each room's goal is to reach a new floor, and **no room may
  have a way to get stuck** (the user's rule), so the text never mentions Space. A miss lands lower, with a way back up
  (LACHE and ROLL climb their wall back to the plate: the test checks).
- **Text instead of the name** (the user's choice): a room's `"text"` is one or two lines of at most 20 characters,
  typed out on the bottom lines in place of "4 VAULT", in a course and in practice. With two lines the room keeps nothing below row 144 (`text_row`; the exporter and editor check, and the
  editor shades the strip and shows the text). `roomTextLo/Hi` point at it; `startLines` (`line.asm`) types it,
  `clearTop` clears from a row of cells higher once a room has shown two lines.
- **JUMP UP** (the user's design): three narrow floors (3 columns, the exit's width; the top one 5, so the door has
  a column of floor on each side) stacked straight up, 16 rows apart (the most a jump reaches), with the exit on the
  top one, so running carries him too far: stop underneath and jump
  straight up. A running jump lands on the first only from 2 of its take-off points, and on the narrow floors any
  jump is a standing jump.
- The font has a **comma** for it (the user's idea).
- Steps up have to be **walls standing on walls**: the game only sees a wall "ahead" if its base is on the floor he's on
  (`findBox`), so a second step is a wall whose base is the first one's top, as in L2.
- Times: 30 s each, FINAL 45. The scripted runs (`testRunner.py tutorial`) take 5 to 13 s.

## Full game (planned: the user's design)

- **Three courses: tutorial, standard and expert** (plus the test course, for development only). Standard and expert are each 8-12 timed rooms, played in order.
  Their rooms have **playful names** (BOXES), not LEVEL 1 or L2 (the user's choice), and show their names, not text.
- **Routes** (`course_routes` in `testRunner.py`, the `standard` test): each room's ways through, scripted, with their
  details (take-off points, which way onto a floor) found by trying each choice and keeping the fastest that still lets
  the rest of the route work (a running jump that lands but leaves him running off the edge doesn't count). The user
  gives the route in the room's note when it isn't obvious. **A room whose note starts with DRAFT has no route testing**
  (the user's choice, so rooms can be edited freely; the exporter's checks still apply): the user takes it off when the
  room is done, and then it gets its routes. BOXES (a draft) first had two, right, up, left, up by jumps or the rope,
  right: jumps 19.80 s, rope 20.93 s (the user was glad they were close); they're in git history.
- **Tutorial:** built (see Tutorial).
- **Timers:** each room has a reference time; the limit is that plus plenty of margin for standard and less for expert
  (a factor per course, to tune). **Rooms aim for a reference of at most 60 s** (the user's target), so standard's
  factor of about 1.5 gives at most 90 s, under the 99 s a room's time can show (the results and the room selection
  have 2 cells of seconds). A room that needs more should be split in two. A scripted run of each room in `testRunner.py`, like `course` (15.1 s now), can measure
  the reference and check the room can be finished in time.
- **Best times:** built (see Best times): saved on disk, and a tick on the time bar.
- **Main menu and room selection:** built (see Menus and courses).
- **Level editor (decided):** a browser page like `preview.html`, for making the game's rooms (development only, not for
  players to make their own). It writes the level data, and the tests read the same file.
  **Started:** `tools/editor.html`. The room is drawn as the game draws it (DHR mono at the true pixel shape) with a
  column grid. Tools: select (drag to move, drag an end to stretch, arrows nudge; in a row field up and down move it up and down
  on the screen, the user's choice, so row fields have no spinner), floor, box, wall, rope, plate, exit,
  start; boxes, plates, exits and the start snap to the floor line under them. Rooms: new, copy, reorder within a course,
  delete, name, course, time, note, facing, and which room the game plays. It runs `exportLevels.py`'s checks live (kept
  the same by hand: the exporter has the last word) and says how he gets over each box or wall (vault, mantle, ledge,
  wall run, or no way). Undo/redo; saving keeps `levels.json`'s layout, so diffs stay small. Edge and Chrome save
  straight to the file; other browsers download it.
  **Reach** (`J`): for the selected floor, box or wall top, the running jump and running off from each end (arcs, and what
  they land on, outlined) and what a jump straight up reaches (a band 16 rows high). `flight()` does what `fall` does, step
  for step, from the game's constants (`PHYS`); `testRunner.py reach` measures the jumps frame by frame and checks them
  against it. Measured: both jumps top out 16 1/2 rows up, so they land on a floor up to **16 rows** higher (17 fails);
  the running jump goes 2 pixels a game frame, 46 back down to its own row. Arcs start with his hips at the end; a late
  jump (4 frames after running off) goes about 8 pixels further and 1 1/2 rows lower. Still to come: the time bar.
- **Level format (built):** `tools/levels.json` has each room: start (x, floor row, facing), plate, exit, time (seconds),
  boxes, floors, walls, ropes and bars. `exportLevels.py` checks the rules (columns and rows in range, boxes 2 columns, floors at
  least 2, walls taller than boxes, no floor across a wall's side, the bottom floor right across, start on a floor, at most 32 floors and
  8 ropes and 8 bars (from row 34), a course room has a plate, exit and time, the bar loses under a column a game frame, under 256 bytes) and
  writes each room compact: a 14-byte header (start x 12.4, row, facing; plate; exit; time in game frames; bar speed;
  flags, bit 7 = the bottom line is free), then 3 to 5 bytes an element (boxes, floors, walls, ropes, bars in that order),
  then 0. The test room is 79 bytes. Game rooms (tutorial, standard, expert, and the title) also keep nothing below row 168,
  names of at most 16 characters, and times of at most 99 s; a course has at most 12 rooms. `roomNameLo/Hi` and
  `courseNameLo/Hi` point at the names.
  `loadRoom` unpacks one into main $0800 up: **parallel arrays** for floors, boxes and walls (`floorRow`, `floorTopLo`,
  ... indexed by X, stepped with `inx`, ending with a row of 0; this lifted the old 18-entry limit), and rope records.
  The viewer's two lines are a room too (`ROOM_VIEWER`), loaded by Tab, and so is the title screen (`ROOM_TITLE`). `playRoom` is
  the room being played; it starts as `ROOM_PLAY` (`"play"` in `levels.json`), which the tests start straight into.
  Room names are capitals, digits and spaces (they'll be shown in the font), all different; the viewer's is first.
  A name can't make a `ROOM_*` constant the code already has (ROPE, BOX, WALL ...: the exporter refuses it).
  A room's own text (`"text"`, one or two lines) is shown in place of its name: see Tutorial.
  Each room has a course (test, tutorial, standard, expert; the viewer's none), in file order: `courseLo/Hi` point at
  each course's room numbers, ending with $FF. The test course has the test room.
  The tests read the same file, and make variations by editing a room and writing it over the program's (`with_room`).
  Still to come: several plates, a reference time per course.

## Next steps

1. The full game (above): the level format, editor, title screen, menus, room selection, courses, practice and the
   tutorial are built; next the standard course (the user's rooms, with each room's route in its note), scripted runs
   for reference times (several routes, details tuned automatically), then expert. The frame check is built.
