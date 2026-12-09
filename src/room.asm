;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The test room (and the move viewer's two lines): drawing it, and where the
; floors are
;
; A floor is a line he can stand on. He goes through them on the way up and
; lands on them on the way down. He is on one while his hips are between its
; ends
;
; A box is a floor (its top) with solid sides down to the floor it stands on.
; Its top reaches BOX_MARGIN past the sides, and that's as close as he can get
; to it lower down, so he's always on it or beside it. A wall is the same, but
; taller (so he can't vault it) and wide enough to walk on. Its top corners are
; ledges (ledge.asm)
;-----------------------------------------------------------------------------

WALK_MARGIN     = 8             ; pixels from an edge that the walk stops
BOX_HEIGHT      = 6             ; rows: the vault is drawn for this
BOX_MARGIN      = 4             ; pixels

; Distances to a box are to BOX_MARGIN from its side
BOX_WALK        = 6*16          ; 12.4: as close as he can go on the floor
BOX_RUN         = 20*16         ; he stops running here

; Floor row, left, right: row of the line, and its first and last column of 7
; pixels (0..79)
.macro  Floor row, left, right
    .byte   row, left, right
    .word   (row-1)*16                          ; 12.4 from here
    .word   left*7*16, (right+1)*7*16-1
    .word   (left*7+WALK_MARGIN)*16, ((right+1)*7-WALK_MARGIN)*16
    .byte   0
.endmacro

; Box row, left, right: the same, where row is the line it stands on
.macro  Box row, left, right
    .byte   row-BOX_HEIGHT, left, right
    .word   (row-BOX_HEIGHT-1)*16
    .word   (left*7-BOX_MARGIN)*16, ((right+1)*7+BOX_MARGIN)*16-1
    .word   (left+right+1)*7*8, (left+right+1)*7*8  ; too narrow to walk on
    .byte   row
.endmacro

; Wall top, base, left, right: the row of its top line and of the floor it
; stands on, and its first and last column
.macro  Wall top, base, left, right
    .byte   top, left, right
    .word   (top-1)*16
    .word   (left*7-BOX_MARGIN)*16, ((right+1)*7+BOX_MARGIN)*16-1
    .word   (left*7+WALK_MARGIN)*16, ((right+1)*7-WALK_MARGIN)*16
    .byte   base
.endmacro
FLOOR_ROWNUM    = 0             ; 0 = end of the list
FLOOR_COLS      = 1
FLOOR_TOP       = 3             ; where his feet go
FLOOR_LEFT      = 5
FLOOR_RIGHT     = 7
FLOOR_WALKLEFT  = 9
FLOOR_WALKRIGHT = 11
FLOOR_BASE      = 13            ; box or wall: row of the line it stands on. 0 = a floor
FLOOR_SIZE      = 14

; Compare two 12.4 values: carry set if first >= second. Changes A
.macro  Compare16 first, second
    lda     first
    cmp     second
    lda     1+first
    sbc     1+second
.endmacro

.segment "CODE"

;-----------------------------------------------------------------------------
; setUpScene
;
; Draw the floors on both pages and keep a copy for restoreBox. Takes a few
; tenths of a second. Page 2 is the next to be drawn on afterward
;-----------------------------------------------------------------------------
.proc   setUpScene
    sta     LOWSCR
    lda     #$00
    sta     newScene
    sta     pageRows            ; nobody to erase
    sta     pageRows+1
    sta     pageDirty
    sta     pageDirty+1
    sta     pageBar
    sta     pageBar+1
    sta     drawPage
    jsr     drawScene
    jsr     saveBackground
    lda     #$20
    sta     drawPage
    ; fall through
.endproc

;-----------------------------------------------------------------------------
; drawScene
;
; Clear page drawPage in both banks and draw the floors. Runs in main and
; only writes to aux
;-----------------------------------------------------------------------------
.proc   drawScene
    jsr     clear               ; main
    sta     RAMWRTON
    jsr     clear               ; aux
    sta     RAMWRTOFF

    bit     playing
    bpl     viewer
    jsr     drawRopes
    lda     #$80                ; all of it
    sta     exitAll
    jsr     drawExit
    lda     #0
    sta     exitAll
    jsr     drawPlate
    jmp     drawFloors
viewer:
    jsr     drawTitle
drawFloors:
    ldx     firstFloor
floorLoop:
    ldy     floors+FLOOR_ROWNUM,x
    beq     done
    jsr     setRow
    lda     floors+FLOOR_COLS,x
    sta     tempZP
columnLoop:
    lda     tempZP
    lsr                         ; even columns are in aux
    tay
    lda     #$7f
    bcs     :+
    sta     RAMWRTON
:
    sta     (screenPtr),y
    sta     RAMWRTOFF
    lda     tempZP
    inc     tempZP
    cmp     floors+FLOOR_COLS+1,x
    bne     columnLoop

    lda     floors+FLOOR_BASE,x
    beq     nextFloor
    ldy     floors+FLOOR_ROWNUM,x
sideLoop:
    iny
    tya
    cmp     floors+FLOOR_BASE,x
    beq     nextFloor
    sty     temp2ZP
    jsr     setRow
    lda     floors+FLOOR_COLS,x
    ldy     #$01                ; leftmost pixel
    jsr     drawPixels
    lda     floors+FLOOR_COLS+1,x
    ldy     #$40                ; rightmost
    jsr     drawPixels
    ldy     temp2ZP
    bne     sideLoop            ; always

nextFloor:
    txa
    clc
    adc     #FLOOR_SIZE
    tax
    bne     floorLoop           ; always
done:
    rts

clear:
    lda     #0
    sta     screenPtr
    lda     #$20
    clc
    adc     drawPage
    sta     screenPtr+1
    ldx     #$20
    ldy     #0
    tya
:
    sta     (screenPtr),y
    iny
    bne     :-
    inc     screenPtr+1
    dex
    bne     :-
    rts
.endproc

; Point screenPtr at row Y of page drawPage. Keeps X and Y
.proc   setRow
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
    rts
.endproc

; Store Y (pixels) in column A (0..79) of the row at screenPtr, or of the same
; row in the saved scenery if toScene has bit 7 set. Keeps X
.proc   drawPixels
    sty     tempZP
    bit     toScene
    bmi     scene
    lsr                         ; even columns are in aux
    tay
    lda     tempZP
    bcs     :+
    sta     RAMWRTON
:
    sta     (screenPtr),y
    sta     RAMWRTOFF
    rts

; Both halves are in aux
scene:
    lsr
    tay
    lda     screenPtr
    sta     scenePtr
    lda     screenPtr+1
    and     #$1f
    ora     #>SCENE_AUX
    bcc     :+
    eor     #>(SCENE_MAIN ^ SCENE_AUX)
:
    sta     scenePtr+1
    lda     tempZP
    sta     RAMWRTON
    sta     (scenePtr),y
    sta     RAMWRTOFF
    rts
.endproc

;-----------------------------------------------------------------------------
; findFloor
;
; He just moved down from prevY to runnerY: if that reached a floor, return
; carry set, with him on it (runnerY and floorIndex). The first one in the list
; counts, so boxes come before the floors they're on
;-----------------------------------------------------------------------------
.proc   findFloor
    ldx     firstFloor
floorLoop:
    lda     floors+FLOOR_ROWNUM,x
    beq     none
    Compare16 runnerY, {floors+FLOOR_TOP,x}
    bcc     next                ; still above it
    Compare16 {floors+FLOOR_TOP,x}, prevY
    bcc     next                ; was already below it
    jsr     overFloor
    bcc     found
next:
    txa
    clc
    adc     #FLOOR_SIZE
    tax
    bne     floorLoop           ; always
none:
    clc
    rts
found:
    ; fall through
.endproc

; Put him on floor X. Returns carry set
.proc   standOnFloor
    stx     floorIndex
    lda     floors+FLOOR_TOP,x
    sta     runnerY
    lda     floors+FLOOR_TOP+1,x
    sta     runnerY+1
    sec
    rts
.endproc

;-----------------------------------------------------------------------------
; overFloor
;
; Carry clear if runnerX is between the ends of floor X. Keeps X
;-----------------------------------------------------------------------------
.proc   overFloor
    Compare16 {floors+FLOOR_RIGHT,x}, runnerX
    bcc     off
    Compare16 runnerX, {floors+FLOOR_LEFT,x}
    bcc     off
    clc
    rts
off:
    sec
    rts
.endproc

;-----------------------------------------------------------------------------
; checkEdges
;
; He just moved along the floor from prevX to runnerX. Boxes stop him (except
; during the vault). Running: return carry set if he's gone off the edge. Any
; other move stops WALK_MARGIN before it, or if he was already closer than
; that, gets no closer
;-----------------------------------------------------------------------------
.proc   checkEdges
    lda     moveIndex
    cmp     #MOVE_VAULT
    beq     edges
    lda     runnerY
    sta     prevY
    lda     runnerY+1
    sta     prevY+1
    lda     #BOX_WALK
    jsr     limitBoxes
    ldx     floorIndex
    lda     moveIndex
    cmp     #MOVE_RUN
    beq     overFloor
    cmp     #MOVE_RLAND
    beq     overFloor
edges:
    ldx     floorIndex
    lda     floors+FLOOR_WALKRIGHT,x
    sta     limitX
    lda     floors+FLOOR_WALKRIGHT+1,x
    sta     limitX+1
    jsr     limitRight
    lda     floors+FLOOR_WALKLEFT,x
    sta     limitX
    lda     floors+FLOOR_WALKLEFT+1,x
    sta     limitX+1
    jsr     limitLeft
    clc
    rts
.endproc

;-----------------------------------------------------------------------------
; limitRight / limitLeft
;
; He just moved from prevX to runnerX. Stop him at limitX, or if he was
; already past it, get no further. Carry set if that moved him. Keeps X
;-----------------------------------------------------------------------------
.proc   limitRight
    Compare16 limitX, runnerX
    bcs     moveOK
    Compare16 limitX, prevX
    bcs     moveToLimit
    Compare16 prevX, runnerX
    bcs     moveOK              ; moving away
    bcc     moveBack            ; always
.endproc

.proc   limitLeft
    Compare16 runnerX, limitX
    bcs     moveOK
    Compare16 prevX, limitX
    bcs     moveToLimit
    Compare16 runnerX, prevX
    bcs     moveOK
    ; fall through
.endproc

moveBack:
    lda     prevX
    ldy     prevX+1
    jmp     setX
moveToLimit:
    lda     limitX
    ldy     limitX+1
setX:
    sta     runnerX
    sty     runnerX+1
    sec
    rts
moveOK:
    clc
    rts

;-----------------------------------------------------------------------------
; limitBoxes
;
; He just moved from prevX to runnerX, with his feet at prevY: stop him A
; (12.4) from any box that's level with them. Returns A (and Z): 0 = nothing
; in the way
;-----------------------------------------------------------------------------
.proc   limitBoxes
    sta     boxMargin
    lda     #0
    sta     boxHit
    lda     prevY+1             ; whole rows
    sta     temp2ZP
    lda     prevY
    .repeat 4
    lsr     temp2ZP
    ror
    .endrepeat
    sta     tempZP

    ldx     firstFloor
boxLoop:
    lda     floors+FLOOR_ROWNUM,x
    beq     done
    lda     tempZP
    cmp     floors+FLOOR_BASE,x
    bcs     next                ; not a box, or he's below it
    Compare16 {floors+FLOOR_TOP,x}, prevY
    bcs     next                ; above it
    Compare16 {floors+FLOOR_LEFT,x}, prevX
    bcc     rightSide

    lda     floors+FLOOR_LEFT,x
    sec
    sbc     boxMargin
    sta     limitX
    lda     floors+FLOOR_LEFT+1,x
    sbc     #0
    sta     limitX+1
    jsr     limitRight
    jmp     check
rightSide:
    lda     floors+FLOOR_RIGHT,x
    clc
    adc     boxMargin
    sta     limitX
    lda     floors+FLOOR_RIGHT+1,x
    adc     #0
    sta     limitX+1
    jsr     limitLeft
check:
    bcc     next
    inc     boxHit
next:
    txa
    clc
    adc     #FLOOR_SIZE
    tax
    bne     boxLoop             ; always
done:
    lda     boxHit
    rts
.endproc

;-----------------------------------------------------------------------------
; findBox
;
; boxDist = distance (12.4) to the nearest box or wall in front of him on this
; floor, or at least $7f00 if there isn't one, and boxFound = which. Keeps X
;-----------------------------------------------------------------------------
.proc   findBox
    txa
    pha
    lda     #$7f
    sta     boxDist+1
    ldy     floorIndex
    ldx     firstFloor
boxLoop:
    lda     floors+FLOOR_ROWNUM,x
    beq     done
    lda     floors+FLOOR_BASE,x
    cmp     floors+FLOOR_ROWNUM,y
    bne     next                ; not a box, or not on this floor
    sec
    bit     facing
    bmi     left
    lda     floors+FLOOR_LEFT,x
    sbc     runnerX
    sta     tempZP
    lda     floors+FLOOR_LEFT+1,x
    sbc     runnerX+1
    jmp     :+
left:
    lda     runnerX
    sbc     floors+FLOOR_RIGHT,x
    sta     tempZP
    lda     runnerX+1
    sbc     floors+FLOOR_RIGHT+1,x
:
    bmi     next                ; behind him
    sta     temp2ZP
    Compare16 tempZP, boxDist
    bcs     next                ; there's a nearer one
    lda     tempZP
    sta     boxDist
    lda     temp2ZP
    sta     boxDist+1
    stx     boxFound
next:
    txa
    clc
    adc     #FLOOR_SIZE
    tax
    bne     boxLoop             ; always
done:
    pla
    tax
    rts
.endproc
.assert temp2ZP = tempZP+1, error, "findBox uses them as a word"

;-----------------------------------------------------------------------------
; atEdge
;
; Carry set if he's as close as he can walk to the edge he's facing. Keeps X
;-----------------------------------------------------------------------------
.proc   atEdge
    ldy     floorIndex
    bit     facing
    bmi     left
    Compare16 runnerX, {floors+FLOOR_WALKRIGHT,y}
    rts
left:
    Compare16 {floors+FLOOR_WALKLEFT,y}, runnerX
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

toScene:        .byte   0               ; bit 7: drawPixels
newScene:       .byte   0               ; not 0: call setUpScene
firstFloor:     .byte   0               ; list in use: VIEWER_FLOORS, ROOM_FLOORS
floorIndex:     .byte   0               ; floor he's on (playing)
prevX:          .word   0               ; before the last move
prevY:          .word   0
limitX:         .word   0               ; limitRight, limitLeft
boxMargin:      .byte   0               ; limitBoxes
boxHit:         .byte   0
boxDist:        .word   0               ; findBox
boxFound:       .byte   0

;-----------------------------------------------------------------------------
; Floors
;
; Either jump gets him onto a floor up to 16 rows higher. On the level, a
; running jump is 46 pixels long (6 1/2 columns)
;
; Walls: LEDGE_MIN to LEDGE_MAX rows tall to climb, after any floor on their top.
;
; Boxes: 2 columns wide, and first in the list. The vault needs about 7 columns
; of clear floor on both sides. Don't put one where he could jump up into it
; from below
;-----------------------------------------------------------------------------

floors:
VIEWER_FLOORS   = * - floors
    Floor   GROUND_ROW, 0, 79
    Floor   LOWER_ROW,  0, 79
    .byte   0

ROOM_FLOORS     = * - floors
    Box     150, 44, 45
    Box     150, 18, 19
    Box     184, 40, 41
    Box     112, 40, 41
ROOM_START      = * - floors
    Floor   184,  0, 79         ; bottom: he starts here. It must go right across
    Floor   150,  0, 29         ; main floor
    Floor   150, 34, 79         ; across the pit, and along the wall's top
    Floor   138, 56, 65         ; up to the top floor
    Floor   125, 50, 59
    Floor   112, 30, 53         ; top floor, with another gap
    Floor   112,  8, 24
    Floor    62,  6, 22         ; high floors: from the rope
    Floor    62, 31, 50
ROOM_WALLS      = * - floors
    Wall    150, 184, 70, 79    ; way back up at the right: after the floor on its top
    .byte   0
.assert * - floors < 256 - FLOOR_SIZE, error, "too many floors for a byte index"
