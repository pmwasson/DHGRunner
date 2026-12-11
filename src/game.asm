;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; DHGR Runner
;
; The title screen first (title.asm): either button or any key goes to the
; menu (menu.asm). Esc goes back a step, and from the title quits to ProDOS.
; In a development build, Tab in the test room switches to the move viewer
; and back.
;
; Playing (player.asm)
;   Left / right    run (joystick or arrow keys)
;   Button 1        held: walk (or closed-apple)
;   Button 0        jump (or open-apple)
;   Up / down       ropes and ledges
;   Space           back to the start of the course
;
; Move viewer
;   Left / right    previous / next move
;   Space           in place / moving (looping moves; one-shot moves always
;                   move)
;   F               face the other way
;   Down            rope traverse: let go, fall to the lower line, then start
;                   again
;-----------------------------------------------------------------------------

.include "defines.asm"
.macpack longbranch

; Memory map
;   0800-0A47   Main: the room in use (loadRoom's arrays, ropes and bars)
;   1900-19FF   Main: AUX_COPY, a buffer for what auxCopy copies from aux
;   1A00-1FFF   Main: the best times (TIMES_DATA) and its ProDOS file buffer
;   0800-1FFF   Aux: the level data (LEVELS: rooms, names, text)
;   2000-3FFF   DHGR page 1 (at the start, main's holds the file as loaded)
;   4000-5FFF   DHGR page 2
;   6000-BEFF   Main: program, drawing code (draw.asm) first (startup moves
;               it up from $2000)
;   6000-7FFF   Aux: drawing code at the same addresses, the rest is free
;   8000-BFFF   Aux: the scenery without the runner (SCENE_MAIN, SCENE_AUX)
;   BF00-BFFF   ProDOS's global page

POSE_TICKS      = 4             ; game frames (1/30 s) per animation tick
RUN_TICKS       = 3             ; the same for running
FLOOR_ROW       = 120           ; viewer: where the feet rest
GROUND_ROW      = FLOOR_ROW+1   ; the line below them
LOWER_ROW       = 180           ; the line he lands on after letting go of the rope
START_X         = 280
LEFT_X          = 32            ; viewer: past one of these, wrap to the other
RIGHT_X         = 512           ; side (multiples of 16: only the high byte is
                                ; tested)
TOP_ROW         = 48            ; viewer, climbing: back to the start above this (same)

GRAVITY         = 4             ; added to fallSpeed each game frame (1/16 rows)
MAX_FALL        = 124           ; fastest fall (fallSpeed is a signed byte)

PADDLE_JOINT    = 4             ; prepareFrame taps the paddle after this joint

SPILL_FLASH     = 8             ; checkFrameTime: game frames the mark shows for
FLASH_ROW       = 5             ; the last row rooms with a time keep clear

; checkFrameTime: sample whether the picture is being drawn
.macro  NotePicture
.if ::DEVELOPMENT
    jsr     notePicture
.endif
.endmacro

; checkFrameTime: this half is slow on purpose (a new scene, starting a room
; again, the bottom line's letters, the viewer's title), so don't count it.
; Changes A
.macro  SkipFrameCheck
.if ::DEVELOPMENT
    lda     #$80
    sta     skipCheck
.endif
.endmacro

; facing: also the EOR to negate an x offset (then add 1)
FACE_RIGHT      = 0
FACE_LEFT       = $FF

; dropState: in the air (DROP_LANDED is only used by the viewer's rope drop)
DROP_NONE       = 0
DROP_LANDED     = 1
DROP_FALLING    = $80

MACHINE_IIE     = 0
MACHINE_IIC     = 1
MACHINE_IIGS    = 2

.import __LEVELS_LOAD__, __LEVELS_RUN__, __LEVELS_SIZE__
.import __MIRROR_LOAD__, __MIRROR_RUN__, __MIRROR_SIZE__
.import __AUXDATA_LOAD__, __AUXDATA_RUN__, __AUXDATA_SIZE__
.import __CODE_LOAD__, __CODE_RUN__, __CODE_SIZE__

;-----------------------------------------------------------------------------
; startup
;
; ProDOS loads RUNNER.SYSTEM at $2000 and starts it here. Everything after
; LEVELS runs from $6000 up (start2000.cfg): move it there, the top segment
; first and each one last byte first, as they overlap where they're loaded
;-----------------------------------------------------------------------------
.segment "STARTUP"

.macro  Move    from, to, size
    lda     #<from
    sta     srcPtr
    lda     #>from
    sta     srcPtr+1
    lda     #<to
    sta     screenPtr
    lda     #>to
    sta     screenPtr+1
    lda     #<size
    sta     tempZP
    lda     #>size
    sta     temp2ZP
    jsr     move
.endmacro

.proc   startup
    Move    __CODE_LOAD__, __CODE_RUN__, __CODE_SIZE__
    Move    __AUXDATA_LOAD__, __AUXDATA_RUN__, __AUXDATA_SIZE__
    Move    __MIRROR_LOAD__, __MIRROR_RUN__, __MIRROR_SIZE__
    jmp     main
.endproc

; Copy tempZP (word) bytes from srcPtr up to screenPtr, last byte first
.proc   move
    lda     srcPtr+1            ; the part page at the top
    clc
    adc     temp2ZP
    sta     srcPtr+1
    lda     screenPtr+1
    clc
    adc     temp2ZP
    sta     screenPtr+1
    ldy     tempZP
    beq     pages
part:
    dey
    lda     (srcPtr),y
    sta     (screenPtr),y
    tya
    bne     part
pages:
    ldx     temp2ZP             ; then whole pages
    beq     done
page:
    dec     srcPtr+1
    dec     screenPtr+1
    ldy     #0
:
    dey
    lda     (srcPtr),y
    sta     (screenPtr),y
    tya
    bne     :-
    dex
    bne     page
done:
    rts
.endproc
.assert __CODE_RUN__ > __CODE_LOAD__, error, "startup's move only goes up"
.assert __AUXDATA_LOAD__ < __CODE_LOAD__ && __MIRROR_LOAD__ < __AUXDATA_LOAD__, error, "move them top one first"

.segment "CODE"

;-----------------------------------------------------------------------------
; main
;-----------------------------------------------------------------------------
.proc   main

    jsr     checkMachine        ; doesn't return unless a 128K IIe or newer
    jsr     initMachine
.if ::DEVELOPMENT
    jsr     initFrameCheck
.endif
    jsr     detectJoystick
    sta     CLR80COL            ; use RAMRD/RAMWRT for aux memory
    jsr     copyToAux
    jsr     copyLevels          ; (before the screens are used: it's at $2000 up)
    jsr     loadTimes           ; the best times on disk (save.asm)

    bit     startOnTitle
    bpl     :+
    jsr     startTitle
    jmp     :++
:
    jsr     startPlaying
:
    jsr     setUpScene
    jsr     initMonochrome      ; shows page 1, so page 2 is drawn first

    ; 30 fps. The work is close to 1/60 s and sometimes over, so it is split
    ; around a vertical blank: every game frame is exactly two of them
loop:
    lda     newScene            ; switched between playing and the viewer
    beq     :+
    jsr     setUpScene
:
    jsr     loadBox             ; erase what was last drawn on this page
    jsr     restoreBox
    NotePicture
    jsr     drawChanges
    NotePicture

    lda     #0
    sta     paddleTaps
    sta     paddleTapsY
    bit     PTRIG               ; start the paddle timer
    jsr     prepareFrame        ; taps it at about 1/3
    jsr     paddleTap           ; about 2/3
    NotePicture

    jsr     readKeys
    jsr     lineFrame           ; the bottom line's typing
    bit     onTitle
    bpl     notTitle
    jsr     titleFrame
notTitle:
    jsr     readInput
    jsr     animate
    bit     playing
    bpl     :+
    jsr     updateCourse
    jsr     courseFrame         ; on to the next room of a course
:
.if ::DEVELOPMENT
    ldx     #0
    jsr     checkFrameTime
.endif
    jsr     waitVBL

    jsr     drawRunner
    NotePicture
    jsr     drawBar
.if ::DEVELOPMENT
    jsr     drawSpillFlash
    ldx     #1
    jsr     checkFrameTime
.endif
    jsr     waitVBL

    ; Show the page just drawn and draw on the other one
    lda     drawPage
    beq     showPage1
    sta     HISCR
    lda     #$00
    beq     :+                  ; always
showPage1:
    sta     LOWSCR
    lda     #$20
:
    sta     drawPage
    jmp     loop

.endproc

;-----------------------------------------------------------------------------
; restartLoop
;
; Back to the main loop from anywhere (the screens, the next room of a
; course), throwing away the stack
;-----------------------------------------------------------------------------
.proc   restartLoop
    ldx     #$ff
    txs
    jmp     main::loop
.endproc

;-----------------------------------------------------------------------------
; checkMachine
;
; Exit with a message unless this is a IIe or newer with 128K
;-----------------------------------------------------------------------------
.proc   checkMachine

    lda     MACHID
    bpl     bad
    and     #$30
    cmp     #$30
    bne     bad
    rts

bad:
    jsr     HOME
    ldx     #0
printLoop:
    lda     message,x
    beq     waitKey
    ora     #$80
    jsr     COUT
    inx
    bne     printLoop           ; always
waitKey:
    bit     KBDSTRB
:
    lda     KBD
    bpl     :-
    bit     KBDSTRB
    jmp     exitProDOS

message:
    .byte   "REQUIRES A 128K APPLE IIE OR NEWER.",13
    .byte   "PRESS ANY KEY TO EXIT",0

.endproc

;-----------------------------------------------------------------------------
; copyToAux
;
; Copy the drawing code to the same addresses in aux (whole pages), then
; the aux version of its bank tables
;-----------------------------------------------------------------------------
.proc   copyToAux

    lda     #<__MIRROR_RUN__
    sta     srcPtr
    lda     #>__MIRROR_RUN__
    sta     srcPtr+1
    ldx     #>(__MIRROR_SIZE__+255)
    ldy     #0

    sta     RAMWRTON            ; read main, write aux
:
    lda     (srcPtr),y
    sta     (srcPtr),y
    iny
    bne     :-
    inc     srcPtr+1
    dex
    bne     :-

    ldx     #AUX_TABLES_SIZE-1
:
    lda     auxTables,x
    sta     bankTables,x
    dex
    bpl     :-
    sta     RAMWRTOFF
    rts

.endproc

;-----------------------------------------------------------------------------
; copyLevels
;
; The level data (LEVELS) from where it was loaded to aux $0800 (whole pages),
; where auxCopy reads it. At the start, before the screens use $2000 up
;-----------------------------------------------------------------------------
.proc   copyLevels
    lda     #<__LEVELS_LOAD__
    sta     srcPtr
    lda     #>__LEVELS_LOAD__
    sta     srcPtr+1
    lda     #<__LEVELS_RUN__
    sta     screenPtr
    lda     #>__LEVELS_RUN__
    sta     screenPtr+1
    ldx     #>(__LEVELS_SIZE__+255)
    ldy     #0
    sta     RAMWRTON            ; read main, write aux
:
    lda     (srcPtr),y
    sta     (screenPtr),y
    iny
    bne     :-
    inc     srcPtr+1
    inc     screenPtr+1
    dex
    bne     :-
    sta     RAMWRTOFF
    rts
.endproc
.assert __LEVELS_RUN__ + (__LEVELS_SIZE__+255) & $FF00 <= $2000, error, "the level data doesn't fit in aux below $2000"

;-----------------------------------------------------------------------------
; readKeys
;-----------------------------------------------------------------------------
.proc   readKeys
    lda     KBD
    bpl     noKey
    bit     KBDSTRB
    cmp     #KEY_ESC
    beq     escape
    bit     onTitle
    jmi     menuScreen          ; any other key
    cmp     #KEY_TAB
    beq     tab
    bit     playing
    jpl     viewer
    cmp     #KEY_SPACE
    jeq     restartRoom         ; (play.asm)

    ; Playing: arrows. The keyboard only reports the last key pressed, so
    ; keyDir is kept while any key is still held
    ldx     #INPUT_LEFT
    cmp     #KEY_LEFT
    beq     :+
    ldx     #INPUT_RIGHT
    cmp     #KEY_RIGHT
    beq     :+
    ldx     #INPUT_UP
    cmp     #KEY_UP
    beq     :+
    cmp     #KEY_DOWN
    jne     done
    ldx     #INPUT_DOWN
:
    stx     keyDir
    rts
noKey:
    lda     KBDSTRB             ; bit 7 set while any key is down
    bmi     :+
    lda     #0
    sta     keyDir
:
    rts

tab:                            ; the move viewer: a development build, from
.if ::DEVELOPMENT               ; the test room only (and back)
    bit     playing
    bpl     switchMode
    lda     roomIndex
    cmp     #ROOM_TEST_ROOM
    beq     switchMode
.endif
    rts

escape:                         ; back a step
    bit     onTitle
    jmi     quit
    bit     playing
    bpl     :+                  ; the viewer: the title
    lda     playMode
    cmp     #MODE_COURSE
    jeq     menuScreen
    cmp     #MODE_PRACTICE
    jeq     roomScreen
:
    jmp     startTitle

switchMode:
    jsr     resetLine
    lda     #0
    sta     onTitle
    sta     playMode            ; (MODE_FREE: coming back plays playRoom)
    lda     playing
    eor     #$80
    sta     playing
    ldx     #1
    stx     newScene
    asl                         ; carry = playing
    jcs     startPlaying
    lda     #ROOM_VIEWER
    jsr     loadRoom
    jsr     resetCourse
    ldx     #MOVE_RUN
    jmp     startMove

viewer:
    cmp     #KEY_LEFT
    beq     previous
    cmp     #KEY_RIGHT
    beq     next
    cmp     #KEY_DOWN
    beq     letGo
    cmp     #KEY_F
    beq     turnAround
    cmp     #KEY_F_LOWER
    beq     turnAround
    cmp     #KEY_SPACE
    bne     done
    lda     moving
    eor     #$80
    sta     moving
done:
    rts

turnAround:
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    rts

letGo:
    ldx     moveIndex
    cpx     #MOVE_ROPE
    bne     done
    lda     #0
    sta     fallSpeed
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
    ldx     #MOVE_LETGO
    jmp     changeMove          ; tail call

previous:
    ldx     moveIndex
    dex
    bpl     newMove
    ldx     #MOVE_COUNT-1
    bne     newMove             ; always
next:
    ldx     moveIndex
    inx
    cpx     #MOVE_COUNT
    bcc     newMove
    ldx     #0
newMove:
    txa                         ; its name, on both pages
    pha
    lda     #DIRTY_TITLE
    jsr     markPages
    pla
    tax
    jmp     startMove           ; tail call
.endproc

;-----------------------------------------------------------------------------
; drawTitle / redrawTitle
;
; Viewer: draw the move's name centered in the top row of cells, on page
; drawPage / the same, clearing the old name first. He can't reach the top
; row (the viewer test checks), so the saved scenery can keep the old one
;-----------------------------------------------------------------------------
TITLE_CELLS     = 20

.proc   redrawTitle
    lda     #0
    sta     textCol
    sta     textRow
    sta     textStyle
    lda     #TITLE_CELLS
    jsr     clearText
    ; fall through
.endproc

.proc   drawTitle
    ldx     moveIndex
    lda     moveTitleCol,x
    sta     textCol
    lda     #0
    sta     textRow
    sta     textStyle
    lda     moveTitleLo,x
    pha
    lda     moveTitleHi,x
    tax
    pla
    jmp     drawText            ; tail call
.endproc

;-----------------------------------------------------------------------------
; startMove / restartMove
;
; Start move X (MOVE_*) / the current move from its first pose, at the
; starting position: standing on the line, or hanging under it for the rope
; traverse
;-----------------------------------------------------------------------------
.proc   startMove
    stx     moveIndex
    ; fall through
.endproc

.proc   restartMove
    lda     #DROP_NONE
    sta     dropState
    lda     #<(START_X*16)
    sta     runnerX
    lda     #>(START_X*16)
    sta     runnerX+1
    lda     #FLOOR_ROW
    ldx     moveIndex
    cpx     #MOVE_ROPE
    bne     :+
    ; Hands on the row below the line (both are on the rope in the first step)
    lda     ropeSteps+STEP_POSE
    jsr     findPose
    ldy     #POSE_Y+JOINT_F_HAND
    lda     #GROUND_ROW+1
    sec
    sbc     (posePtr),y
:
    ldx     #0
    stx     runnerY+1
    .repeat 4                   ; * 16 for 12.4
    asl
    rol     runnerY+1
    .endrepeat
    sta     runnerY
    ldx     moveIndex
    ; fall through
.endproc

;-----------------------------------------------------------------------------
; changeMove
;
; Start move X (MOVE_*) from its first step, staying where he is
;-----------------------------------------------------------------------------
.proc   changeMove
    stx     moveIndex
    lda     #0
    sta     stepIndex
    jmp     setPose             ; tail call
.endproc

;-----------------------------------------------------------------------------
; quit
;
; Back to text and color, exit to ProDOS
;-----------------------------------------------------------------------------
.proc   quit
    jsr     saveTimes           ; (save.asm)
    lda     machineType
    cmp     #MACHINE_IIGS
    bne     :+
    lda     #$01
    sta     NEWVIDEO            ; color
:
    sta     TXTSET
    sta     LOWSCR
    sta     CLR80VID
    sta     DHIRESOFF
    ; fall through
.endproc

.proc   exitProDOS
    jsr     MLI
    .byte   CMD_QUIT
    .word   quitParams
quitParams:
    .byte   4,0,0,0,0,0,0
.endproc

;-----------------------------------------------------------------------------
; animate
;
; Playing: let the player change the move first (chooseMove).
;
; Count down the step's time, then move by its root motion and go to the
; next step. In the air the steps only give the poses: fall moves him.
;
; At the end, playing: moveEnded chooses. Viewer: a looping move carries on
; from where it is and a one-shot move restarts. Letting go of the rope goes let go -> fall (until
; he reaches the floor) -> land -> back on the rope.
;
; Moves are stored facing right: facing left moves the other way. The
; turnaround ends facing the way it wasn't, so it flips facing when it's done
;-----------------------------------------------------------------------------
.proc   animate
    bit     dropState           ; on something (a floor, rope, ledge or bar):
    bmi     :+
    jsr     kickReset           ; he can kick again
:
    bit     playing
    bpl     :+
    jsr     chooseMove
    lda     moveIndex
    cmp     #MOVE_ROPEUP
    jeq     climb               ; tail call
    cmp     #MOVE_CLIMB
    bne     notHanging
    jsr     hang
    bcc     notHanging
    rts                         ; hanging still, or let go
notHanging:
    cmp     #MOVE_LACHE         ; on a bar: a press lets go
    bne     notSwinging
    jsr     swing
notSwinging:
    jsr     moveVault
    jsr     moveWallRun
    jsr     moveKick
:
    bit     dropState
    bpl     onFloor
    jsr     fall
    jmp     :+
onFloor:
    lda     runnerY             ; where a fall would start from
    sta     fallTop
    lda     runnerY+1
    sta     fallTop+1
:
    dec     poseTimer
    beq     :+
    rts
:
    bit     dropState
    jmi     nextStep            ; in the air
    ldx     moveIndex
    bit     playing
    bpl     :+
    cpx     #MOVE_JUMP          ; still on the floor: the end of the crouch
    jeq     takeOff
    cpx     #MOVE_ROLL          ; the crouch after a long drop is over?
    bne     notCrouching
    bit     crouching
    jmi     endCrouch
notCrouching:
    cpx     #MOVE_WALLRUN       ; moveWallRun is moving him, apart from
    jeq     wallRunStep         ; the steps' sideways motion
    cpx     #MOVE_MANTLE
    jeq     mantleStep
    cpx     #MOVE_LOWER
    jeq     lowerStep
    jsr     inVaultDive
    bcc     moveDown            ; moveVault is moving him forward
    bcs     move                ; always
:
    lda     moveLoops,x
    bpl     move                ; one-shot: always moves
    bit     moving
    jpl     nextStep
move:
    lda     runnerX
    sta     prevX
    lda     runnerX+1
    sta     prevX+1
    ldy     #STEP_DX
    bit     facing
    bmi     moveLeft

    clc
    lda     (stepPtr),y
    adc     runnerX
    sta     runnerX
    iny
    lda     (stepPtr),y
    adc     runnerX+1
    sta     runnerX+1
    jmp     moveY

moveLeft:
    sec
    lda     runnerX
    sbc     (stepPtr),y
    sta     runnerX
    iny
    lda     runnerX+1
    sbc     (stepPtr),y
    sta     runnerX+1

moveY:
    bit     playing
    bpl     :+
    lda     moveIndex
    cmp     #MOVE_CLIMB         ; up the wall: the steps go where they go
    beq     moveDown
    cmp     #MOVE_MANTLE
    beq     moveDown
    cmp     #MOVE_LOWER         ; and down it
    beq     moveDown
    cmp     #MOVE_LACHE         ; and round the bar
    beq     moveDown
    cmp     #MOVE_KICK          ; and onto the wall
    beq     moveDown
    jsr     checkSides
    jsr     checkEdges
    jcs     runOff
    jmp     moveDown
:
    jsr     checkSides
moveDown:
    ldy     #STEP_DY
    clc
    lda     (stepPtr),y
    adc     runnerY
    sta     runnerY
    iny
    lda     (stepPtr),y
    adc     runnerY+1
    sta     runnerY+1

    bit     playing
    bmi     nextStep
    lda     runnerY+1           ; viewer: climbed near the top?
    cmp     #>(TOP_ROW*16)
    bcc     restart

nextStep:
    inc     stepIndex
    ldx     moveIndex
    lda     stepIndex
    cmp     moveSteps,x
    bne     setPose

    ; End of the move
    bit     playing
    jmi     moveEnded
    lda     dropState
    bmi     falling
    bne     landed
    cpx     #MOVE_TURN
    beq     turned
    lda     moveLoops,x
    bpl     restart
    jmp     changeMove          ; loop
turned:
    lda     facing              ; and turn back again from where he is
    eor     #FACE_LEFT
    sta     facing
    jmp     changeMove
falling:
    ldx     #MOVE_FALL          ; after letting go, and again until he lands
    jmp     changeMove
landed:
    ldx     #MOVE_ROPE
    jmp     startMove
restart:
    jmp     restartMove
.endproc

;-----------------------------------------------------------------------------
; checkSides
;
; Keep runnerX on the screen. Playing: stop him at MIN_X and MAX_X. Viewer:
; wrap to the other side
;-----------------------------------------------------------------------------
.proc   checkSides
    lda     runnerX+1
    bit     playing
    bmi     stop

    cmp     #>(RIGHT_X*16)
    bcs     wrapLeft
    cmp     #>(LEFT_X*16)
    bcs     done
    ldx     #>(RIGHT_X*16-1)
    lda     #<(RIGHT_X*16-1)
    bne     store               ; always
wrapLeft:
    ldx     #>(LEFT_X*16)
    lda     #<(LEFT_X*16)
    jmp     store

stop:
    lda     runnerX
    cmp     #<(MIN_X*16)
    lda     runnerX+1
    sbc     #>(MIN_X*16)
    bcs     :+
    ldx     #>(MIN_X*16)
    lda     #<(MIN_X*16)
    jmp     store
:
    lda     runnerX
    cmp     #<(MAX_X*16)
    lda     runnerX+1
    sbc     #>(MAX_X*16)
    bcc     done
    ldx     #>(MAX_X*16)
    lda     #<(MAX_X*16)
store:
    sta     runnerX
    stx     runnerX+1
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; setPose
;
; Point stepPtr at step stepIndex of move moveIndex and posePtr at its pose,
; start its timer and its sound
;-----------------------------------------------------------------------------
.assert STEP_SIZE = 6, error, "setPose multiplies by 6"

.proc   setPose
    lda     stepIndex
    asl
    adc     stepIndex           ; * 3 (carry clear)
    asl                         ; * 6
    ldx     moveIndex
    adc     moveLo,x            ; (carry clear)
    sta     stepPtr
    lda     moveHi,x
    adc     #0
    sta     stepPtr+1

    ldy     #STEP_HOLD
    lda     (stepPtr),y
    and     #STEP_TICKS
    tax
    ldy     #POSE_TICKS
    lda     moveIndex
    cmp     #MOVE_RUN
    beq     :+
    cmp     #MOVE_RLAND
    bne     :++
:
    ldy     #RUN_TICKS
:
    sty     tempZP
    lda     #0
    clc
:
    adc     tempZP
    dex
    bne     :-
    sta     poseTimer

    ldy     #STEP_HOLD
    lda     (stepPtr),y
    and     #STEP_SOUND
    beq     :+
    bit     soundImportant
    bmi     :+
    lsr
    lsr
    lsr
    lsr
    tax
    jsr     playSound
:
    ldy     #STEP_POSE
    lda     (stepPtr),y
    ; fall through
.endproc

;-----------------------------------------------------------------------------
; findPose
;
; A = pose number (STEP_SWAP is ignored). Point posePtr at it
;-----------------------------------------------------------------------------
.assert POSE_SIZE = 27, error, "findPose multiplies by 27"
.assert POSE_COUNT <= 85, error, "pose * 3 doesn't fit in a byte"

.proc   findPose
    and     #<~STEP_SWAP
    sta     tempZP
    asl
    adc     tempZP              ; * 3 (carry clear)
    sta     tempZP
    ldx     #0
    stx     posePtr+1
    .repeat 3                   ; * 24
    asl
    rol     posePtr+1
    .endrepeat
    adc     tempZP              ; * 27 (carry clear)
    bcc     :+
    inc     posePtr+1
    clc
:
    adc     #<poses
    sta     posePtr
    lda     posePtr+1
    adc     #>poses
    sta     posePtr+1
    rts
.endproc

;-----------------------------------------------------------------------------
; fall
;
; One game frame in the air: move forward by airSpeed, speed up, move by
; fallSpeed (negative on the way up), and land on any floor he reaches
;-----------------------------------------------------------------------------
.proc   fall
    lda     runnerY             ; highest point since leaving the floor
    cmp     fallTop
    lda     runnerY+1
    sbc     fallTop+1
    bcs     :+
    lda     runnerY
    sta     fallTop
    lda     runnerY+1
    sta     fallTop+1
:
    lda     runnerX
    sta     prevX
    lda     runnerX+1
    sta     prevX+1
    lda     airSpeed            ; (signed: backward during the wall kick's Push)
    beq     moveY
    bit     facing
    bpl     :+
    eor     #$ff                ; facing left: the other way
    clc
    adc     #1
:
    ldx     #0                  ; sign extend
    cmp     #$80
    bcc     :+
    dex
:
    clc
    adc     runnerX
    sta     runnerX
    txa
    adc     runnerX+1
    sta     runnerX+1
    jsr     checkSides

moveY:
    lda     runnerY
    sta     prevY
    lda     runnerY+1
    sta     prevY+1
    lda     fallSpeed
    bmi     :+
    cmp     #MAX_FALL
    bcs     fastest
:
    clc
    adc     #GRAVITY
    sta     fallSpeed
fastest:
    ldx     #0                  ; sign extend
    cmp     #$80
    bcc     :+
    dex
:
    clc
    adc     runnerY
    sta     runnerY
    txa
    adc     runnerY+1
    sta     runnerY+1

    lda     airSpeed
    beq     :+
    lda     #0
    jsr     limitBoxes
    beq     :+
    ldx     boxHitIndex
    jsr     noteWall            ; it might be kicked off (kick.asm)
    lda     #0                  ; ran into the side of a box: straight down
    sta     airSpeed
:
    bit     fallSpeed
    bmi     done                ; going up
    jsr     findFloor
    bcc     done
    bit     playing
    jmi     landed              ; tail call
    lda     #DROP_LANDED
    sta     dropState
    ldx     #MOVE_LAND
    jmp     changeMove          ; tail call
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; prepareFrame
;
; Work out where everything in the pose at posePtr goes on page drawPage,
; with the root at runnerX, runnerY: joints and head in zero page for
; drawRunner, and the box to erase next time this page is drawn.
;
; Facing left negates every x offset: EOR #$FF, and the + 1 goes into
; anchorMod once. (jointX is left without it: only differences are used.)
; The head is symmetric about its joint
;-----------------------------------------------------------------------------
.proc   prepareFrame

    ; Dither the far limbs, or the near ones if this step swaps the sides
    ldx     #0
    stx     ditherNear
    stx     ditherFar
    ldy     #POSE_FLAGS
    lda     (posePtr),y
    tax                         ; FLAG_DITHER is bit 7
    ldy     #STEP_POSE
    lda     (stepPtr),y
    bmi     :+                  ; STEP_SWAP
    stx     ditherFar
    bpl     :++                 ; always
:
    stx     ditherNear
:

    ; Whole pixels from 12.4
    lda     runnerY+1
    sta     tempZP
    lda     runnerY
    .repeat 4
    lsr     tempZP
    ror
    .endrepeat
    sta     anchorRow

    lda     runnerX+1
    sta     tempZP
    lda     runnerX
    .repeat 4
    lsr     tempZP
    ror
    .endrepeat

    ; Divide x (A, high byte in tempZP) by 14, taking out the 256s first:
    ; 256 = 18 * 14 + 4
    ldx     #0
    ldy     tempZP
    beq     divide
hundreds:
    clc
    adc     #4
    bcc     :+
    iny                         ; carried into another 256
:
    pha
    txa
    clc
    adc     #18
    tax
    pla
    dey
    bne     hundreds
divide:
    tay
    txa
    clc
    adc     byteDiv14,y
    sta     anchorCol
    lda     facing
    sta     flipX
    cmp     #FACE_LEFT          ; carry = the + 1 for negating
    lda     byteMod14,y
    adc     #DIV_BIAS
    sta     anchorMod

    ; Joints
    ldx     #JOINT_COUNT-1
jointLoop:
    txa
    tay
    lda     (posePtr),y         ; POSE_X
    eor     flipX
    sta     jointX,x
    jsr     columnOf
    sta     jointCol,x
    lda     byteMod14,y
    sta     jointMod,x

    txa
    clc
    adc     #POSE_Y
    tay
    lda     (posePtr),y
    clc
    adc     anchorRow
    sta     jointRow,x
    tay
    lda     rowLo,y
    sta     jointLo,x
    lda     rowHi,y
    clc
    adc     drawPage
    sta     jointHi,x
    cpx     #PADDLE_JOINT
    bne     :+
    jsr     paddleTap
:
    dex
    bpl     jointLoop

    ; Head: top left is 3 pixels left and 1 row above its joint
    lda     jointX+JOINT_HEAD
    sec
    sbc     #3
    jsr     columnOf
    sta     headCol
    lda     byteMod14,y
    sta     headMod
    ldy     jointRow+JOINT_HEAD
    dey
    lda     rowLo,y
    sta     headPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     headPtr+1

    ; Box, remembered for this page
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    ldy     #POSE_TOP
    lda     (posePtr),y
    sta     tempZP
    iny                         ; POSE_BOTTOM
    lda     (posePtr),y
    sec
    sbc     tempZP
    sta     pageRows,x
    inc     pageRows,x

    lda     flipX               ; facing left, the sides change places
    and     #1
    eor     #POSE_LEFT          ; POSE_LEFT or POSE_RIGHT
    pha
    tay
    lda     (posePtr),y
    eor     flipX
    jsr     columnOf
    sta     temp2ZP
    pla
    eor     #1                  ; the other one
    tay
    lda     (posePtr),y
    eor     flipX
    jsr     columnOf
    sec
    sbc     temp2ZP
    sta     pageLast,x

    lda     tempZP
    clc
    adc     anchorRow
    tay
    lda     rowLo,y
    clc
    adc     temp2ZP             ; (a row never crosses a page)
    sta     pagePtrLo,x
    lda     rowHi,y
    adc     drawPage            ; (carry clear)
    sta     pagePtrHi,x
    rts

; A = x offset from the root (EOR flipX done): returns A = byte column, Y = index for
; byteMod14. Keeps X
columnOf:
    clc
    adc     anchorMod
    tay
    lda     byteDiv14,y
    clc
    adc     anchorCol
    sec
    sbc     #DIV_BIAS/14
    rts

.endproc

;-----------------------------------------------------------------------------
; loadBox
;
; Set up restoreBox with the box last drawn on page drawPage
;-----------------------------------------------------------------------------
.proc   loadBox
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    lda     pagePtrLo,x
    sta     boxPtr
    lda     pagePtrHi,x
    sta     boxPtr+1
    lda     pageLast,x
    sta     boxLast
    lda     pageRows,x
    sta     boxRows
    rts
.endproc

;-----------------------------------------------------------------------------
; initMonochrome (from MonoEdit)
;
; Full screen double hi-res, monochrome, showing page 1
;-----------------------------------------------------------------------------
.proc   initMonochrome
    ; // GS B&W
    lda     machineType
    cmp     #MACHINE_IIGS
    bne     :+
    lda     #$21
    sta     NEWVIDEO
:
    ; // E B&W
    sta     MIXCLR
    sta     HIRES
    sta     TXTCLR
    sta     LOWSCR
    ldx     #2
:
    sta     SET80COL
    sta     SET80VID
    sta     CLR80VID
    sta     DHIRESON
    sta     DHIRESOFF
    sta     SET80VID
    sta     DHIRESON
    dex
    bne     :-
    sta     CLR80COL            ; or HISCR would pick aux instead of page 2
    rts
.endproc

;-----------------------------------------------------------------------------
; initMachine (from HalfByteHero)
;
; Detect IIe / IIc / IIgs (sets machineType) and set up for waitVBL
;   IIgs: slow to 1MHz
;   IIc:  enable the VBL interrupt so RDVBLBAR latches it. CPU
;         interrupts are masked so it is never actually taken.
;-----------------------------------------------------------------------------
.proc   initMachine

    ; ID routine clears carry on a IIgs, is an RTS on 8-bit machines
    sec
    jsr     IDROUTINE
    bcs     notGS

    lda     #MACHINE_IIGS
    sta     machineType
    lda     CYAREG
    and     #%01111111          ; bit 7 = 0 for 1MHz
    sta     CYAREG
    rts

notGS:
    lda     ROMID_FBC0
    bne     done                ; IIe (machineType defaults to MACHINE_IIE)

    lda     #MACHINE_IIC
    sta     machineType
    sei                         ; latch the VBL interrupt, never take it
    sta     IOUDISOFF           ; enable access to IOU
    sta     ENVBL               ; enable VBL interrupt
    sta     IOUDISON            ; disable access to IOU
    bit     PTRIG               ; clear any pending VBL flag
done:
    rts

.endproc

;-----------------------------------------------------------------------------
; waitVBL (from HalfByteHero)
;
; Wait for the start of vertical blank, playing the current sound meanwhile
; (soundStep), then advance it one tick (soundTick)
;   IIe:  RDVBLBAR bit 7 is 0 during vertical blank
;   IIgs: RDVBLBAR bit 7 is 1 during vertical blank (inverted)
;   IIc:  RDVBLBAR bit 7 is set by the VBL interrupt and cleared by
;         reading PTRIG
;-----------------------------------------------------------------------------
.proc   waitVBL

    lda     machineType
    beq     iie
    cmp     #MACHINE_IIGS
    beq     iigs

iic:
    bit     PTRIG               ; clear an old flag
:
    jsr     soundStep
    lda     RDVBLBAR
    bpl     :-                  ; wait for VBL interrupt flag
    jmp     soundTick           ; tail call

iie:
    lda     RDVBLBAR
    bpl     iie                 ; in blank, wait for it to end
::vblWaitIIe:                   ; (testRunner.py skips to the blank from here)
    jsr     soundStep
    lda     RDVBLBAR
    bmi     vblWaitIIe          ; drawing, wait for blank to start
    jmp     soundTick           ; tail call

iigs:
    lda     RDVBLBAR
    bmi     iigs                ; in blank, wait for it to end
:
    jsr     soundStep
    lda     RDVBLBAR
    bpl     :-                  ; drawing, wait for blank to start
    jmp     soundTick           ; tail call

.endproc

;-----------------------------------------------------------------------------
; checkFrameTime (development builds only: from HalfByteHero)
;
; Called just before each waitVBL in the main loop (X = 0 for the first half
; of a game frame, 1 for the second): was the work longer than 1/60 s, so the
; wait will run on to the next vertical blank and the game frame is late?
; Each half starts at the start of a blank, so being in a blank now is the
; next one, unless the work was shorter than the blank (the first half can
; be: about 3,500 cycles against 4,550). So NotePicture samples it during
; the work: being in a blank now after the picture has been seen is a spill.
; Spills are counted in missedFrames (the first half, then the second: watch
; them in the debugger; testRunner.py checks they stay 0) and flash a mark
; at the top left of the screen (drawSpillFlash). Halves that are slow on
; purpose (SkipFrameCheck) aren't counted. On a IIc the flag is a latch that
; the wait leaves set, so it isn't checked there. Changes A
;-----------------------------------------------------------------------------

.if ::DEVELOPMENT
.proc   checkFrameTime
    bit     skipCheck
    bmi     done
    lda     machineType
    cmp     #MACHINE_IIC
    beq     done
    lda     RDVBLBAR
    eor     blankBit
    bmi     done                ; in the picture: in time
    bit     sawPicture
    bpl     done                ; still the blank it started in
    inc     missedFrames,x
    bne     :+
    dec     missedFrames,x      ; stop at 255
:
    lda     #SPILL_FLASH
    sta     spillFlash
done:
    lda     #0
    sta     sawPicture
    sta     skipCheck
    rts
.endproc

; Bit 7 of sawPicture set if the picture is being drawn (not the blank)
.proc   notePicture
    lda     RDVBLBAR
    eor     blankBit
    ora     sawPicture
    sta     sawPicture
    rts
.endproc

; RDVBLBAR's bit 7 is 0 in the blank on a IIe, 1 on a IIgs
.proc   initFrameCheck
    lda     machineType
    cmp     #MACHINE_IIGS
    bne     :+
    lda     #$80
    sta     blankBit
:
    rts
.endproc

; While spillFlash counts down, a mark at the top left of the page being drawn
; (rooms with a time keep the rows there clear: not the title or the viewer)
.proc   drawSpillFlash
    ldy     #0
    lda     spillFlash
    beq     :+
    dec     spillFlash
    ldy     #$7f
:
    bit     onTitle
    bmi     done
    bit     playing
    bpl     done
    sty     flashPixels
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    tya
    cmp     pageFlash,x
    beq     done                ; as it is
    sta     pageFlash,x
    ldy     #FLASH_ROW
    jsr     setRow
    lda     #0                  ; the first column (aux)
    ldy     flashPixels
    jmp     drawPixels          ; tail call
done:
    rts
.endproc

missedFrames:   .byte   0, 0    ; halves that ran over 1/60 s (stop at 255)
spillFlash:     .byte   0       ; game frames left to show the mark
sawPicture:     .byte   0       ; bit 7: the picture seen in this half
skipCheck:      .byte   0       ; bit 7: don't check this half
blankBit:       .byte   0       ; RDVBLBAR's bit 7 in the picture, EOR $80
pageFlash:      .byte   0, 0    ; the mark on each page
flashPixels:    .byte   0
.endif

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

machineType:    .byte   MACHINE_IIE
runnerX:        .word   START_X*16      ; 12.4
runnerY:        .word   FLOOR_ROW*16    ; 12.4
moveIndex:      .byte   0               ; MOVE_*
stepIndex:      .byte   0
poseTimer:      .byte   0               ; game frames left
facing:         .byte   FACE_RIGHT
playing:        .byte   $80             ; bit 7: playing, clear: move viewer
moving:         .byte   0               ; bit 7
dropState:      .byte   DROP_NONE
fallSpeed:      .byte   0               ; 1/16 rows a game frame, signed
airSpeed:       .byte   0               ; forward in the air, 1/16 pixels a game frame

; Box last drawn on each page (pageRows = 0: none)
pagePtrLo:      .byte   0,0
pagePtrHi:      .byte   0,0
pageLast:       .byte   0,0
pageRows:       .byte   0,0

;-----------------------------------------------------------------------------
; Tables
;-----------------------------------------------------------------------------

; Added to signed offsets before dividing by 14 (a multiple of 14)
DIV_BIAS        = 126

.align 256
byteDiv14:
    .repeat 256, I
    .byte   I / 14
    .endrepeat
byteMod14:
    .repeat 256, I
    .byte   I .mod 14
    .endrepeat

; Screen address of each row (page 1)
rowLo:
    .repeat 192, I
    .byte   <($2000 + (I & 7) * $400 + ((I / 8) & 7) * $80 + (I / 64) * $28)
    .endrepeat
.align 256
rowHi:
    .repeat 192, I
    .byte   >($2000 + (I & 7) * $400 + ((I / 8) & 7) * $80 + (I / 64) * $28)
    .endrepeat

.include "poseData.asm"
.assert POSE_RIGHT = (POSE_LEFT ^ 1), error, "prepareFrame swaps them with EOR #1"

;-----------------------------------------------------------------------------
; Playing, sound, the room, and drawing (mirrored in aux)
;-----------------------------------------------------------------------------

.include "player.asm"
.include "sound.asm"
.include "room.asm"
.include "rope.asm"
.include "ledge.asm"
.include "bar.asm"
.include "kick.asm"
.include "title.asm"
.include "course.asm"
.include "font.asm"
.include "fontData.asm"
.include "levelData.asm"
.include "line.asm"
.include "play.asm"
.include "menu.asm"
.include "save.asm"
.include "draw.asm"
