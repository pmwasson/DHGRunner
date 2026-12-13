# DHGRunner

A parkour game for the Apple IIe, written in 6502 assembly and drawn in monochrome double hi-res (560 x 192).

Each screen is an obstacle course. Step on the plate at the start to open the exit and start the timer, then run,
jump, vault and climb your way to the exit before the bar across the top of the screen runs out. If time runs out
the exit slams shut, but you can keep practicing as long as you like and then press the button to try again.

The runner is a stick figure drawn with lines every frame from stored poses, not sprite bitmaps, so he can be at any
pixel position without pre-shifted copies. He runs at a steady 30 frames a second with page flipping.

## Playing

**[Play it in your browser](https://apple2ts.com/?theme=minimal&#https://github.com/pmwasson/DHGRunner/raw/refs/heads/main/disk/dhgrunner.dsk)**
with the Apple2TS emulator: no download needed. It's the latest development build, so the menu also has the test course.

Or boot `disk/dhgrunner.dsk` on an Apple IIe (enhanced), IIc or IIgs, or in an emulator such as AppleWin. ProDOS starts
`RUNNER.SYSTEM`, the game.

It opens on the title screen, where he waits in the box under the name and, given time, shows off a few moves on his
own. Press either joystick button or any key for the menu (Esc quits).

From the menu, play a whole course (tutorial, standard or expert) for the best total time, or practice any single room,
picked from thumbnails of every room. Everything is open from the start. The tutorial has 12 small rooms, each
teaching a move or two, with how to do it typed at the bottom of the screen. At the end of a course you get each room's
time and the total, with a `*` on new best times. Best times are saved on the disk (the file RUNNER.DATA), and a tick
under the time bar marks where the bar was when you set the room's best. In practice he stays in the room after the
exit, so you can go again. The controls screen sums up the controls, and QUIT goes back to ProDOS. Esc goes back a step, and so does button 1
(closed-apple) on the menus.

| Joystick | Keyboard | Action |
|---|---|---|
| Left / right | Left / right arrows | Run (turns around when you change direction) |
| Button 1 held | Closed-apple held | Walk carefully (stops at edges) |
| Button 0 | Open-apple | Jump: standing jump, running jump, vault a box ahead, mantle a low wall, or run up a wall |
| Up / down | Up / down arrows | Grab a rope or ledge, climb up, slide down a rope, lower yourself over an edge |
| | Space | Back to the start of the room (after a course room's exit: on to the next) |
| | Tab | Development builds, in the test room: move viewer (arrows pick a move, Space = in place / moving, F = flip) |
| | Esc | Back a step: to the menu, or the room selection from practice (Esc on the title quits) |

On a rope, left or right turns him to face the other way, and jump lets go (or leaps off with a direction held).
Facing a low wall (10 to 26 rows), up or jump mantles it: hands on top, knee up, and he's standing on it.
Facing a taller wall, up jumps and grabs its top. Running at a wall, jump runs up it, even one too tall to jump to.
Hanging from a ledge, up climbs onto it, and down or jump lets go. Standing on top of a wall with your back to its
edge, down lowers him over it into the hang.
Jump into a bar and he catches it and swings through: press jump to let go, early (low), at the sweep (longest) or at
the top (high). With no press he swings back and drops. Hold down in the air to pass a bar.
There is no dying and no fall damage, but a long drop leaves him crouching for a moment, which costs time. Hold
down as he lands to roll out of it and keep running.

## Building

Needs [cc65](https://cc65.github.io/) (ca65 / cl65), Python 3, [AppleCommander](https://applecommander.github.io/)
(`ac-windows`) and, to run it, AppleWin. From the `src` directory:

```
build.bat
```

This exports the animation data, assembles the game, builds `disk/dhgrunner.dsk` and starts AppleWin.

## Testing

```
python3 tools/testRunner.py            # everything
python3 tools/testRunner.py course     # or just draw, font, viewer, play, room, course, reach, title or menu
python3 tools/testRunner.py --png DIR  # also save pictures of the screen
```

The tests assemble the game and run it in a simulated IIe (`tools/sim6502.py`): drawing against a reference, cycle
counts for every pose, scripted and random play in the room, and a full run through the course. No emulator needed.

## Files

| Path | Contents |
|---|---|
| `src/game.asm` | Main loop, animation, drawing setup, move viewer |
| `src/player.asm` | Joystick and keyboard, choosing the next move, jumps and vaults |
| `src/room.asm` | Rooms: unpacking, drawing, landing, edges, collisions |
| `src/rope.asm` | Hanging ropes |
| `src/ledge.asm` | Grabbing and climbing walls |
| `src/bar.asm` | Bars: catching one, swinging through and letting go (the lache) |
| `src/course.asm` | Start plate, timer bar, exit |
| `src/title.asm` | The title screen and its demo |
| `src/menu.asm` | The menu, room selection, results and controls screens |
| `src/play.asm` | Playing a course or practicing a room, and the times |
| `src/save.asm` | Saving and loading the best times |
| `src/line.asm` | The line of text along the bottom |
| `src/sound.asm` | Sound effects and tunes |
| `src/font.asm` | Line-drawn font for titles and menus, normal or double size |
| `src/draw.asm` | Line and head drawing, copied into both main and aux memory |
| `tools/poses.json` | The animation: bone lengths and joint angles for 26 moves |
| `tools/preview.html` | Interactive animation preview (open in a browser) |
| `tools/exportPoses.py` | Turns the poses into assembly data |
| `tools/levels.json` | The rooms: floors, boxes, walls, ropes, plate, exit, start and time |
| `tools/exportLevels.py` | Checks the rooms and turns them into assembly data |
| `tools/editor.html` | The level editor: open it in Edge or Chrome, then open `levels.json` |
| `tools/font.py` | The font's glyphs: exports them, and draws pictures of them |
| `tools/testRunner.py` | Tests in a simulated IIe |
| `disk/` | ProDOS template and the built disk image |

`CLAUDE.md` has the design notes: memory map, data formats, drawing, and the decisions behind each feature.
