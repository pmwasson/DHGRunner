;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The test room (and the move viewer's two lines): drawing it, and where the
; floors are
;
; Everything is a floor: a line he can stand on. He goes through them on the
; way up and lands on them on the way down. He is on one while his hips are
; between its ends
;-----------------------------------------------------------------------------

WALK_MARGIN     = 8             ; pixels from an edge that the walk stops

; Floor row, left, right: row of the line, and its first and last column of 7
; pixels (0..79)
.macro  Floor row, left, right
    .byte   row, left, right
    .word   (row-1)*16                          ; 12.4 from here
    .word   left*7*16, (right+1)*7*16-1
    .word   (left*7+WALK_MARGIN)*16, ((right+1)*7-WALK_MARGIN)*16
.endmacro
FLOOR_ROWNUM    = 0             ; 0 = end of the list
FLOOR_COLS      = 1
FLOOR_TOP       = 3             ; where his feet go
FLOOR_LEFT      = 5
FLOOR_RIGHT     = 7
FLOOR_WALKLEFT  = 9
FLOOR_WALKRIGHT = 11
FLOOR_SIZE      = 13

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
; tenths of a second. Page 2 is the next to be drawn on afterwards
;-----------------------------------------------------------------------------
.proc   setUpScene
    sta     LOWSCR
    lda     #$00
    sta     newScene
    sta     pageRows            ; nobody to erase
    sta     pageRows+1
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

    ldx     firstFloor
floorLoop:
    ldy     floors+FLOOR_ROWNUM,x
    beq     done
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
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

;-----------------------------------------------------------------------------
; findFloor
;
; He just moved down from prevY to runnerY: if that reached a floor, return
; carry set, with him on it (runnerY and floorIndex)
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
; He just moved along the floor from prevX to runnerX. Running: return carry
; set if he's gone off the edge. Any other move stops WALK_MARGIN before it,
; or if he was already closer than that, gets no closer
;-----------------------------------------------------------------------------
.proc   checkEdges
    ldx     floorIndex
    lda     moveIndex
    cmp     #MOVE_RUN
    beq     overFloor
    cmp     #MOVE_RLAND
    beq     overFloor

    Compare16 {floors+FLOOR_WALKRIGHT,x}, runnerX
    bcs     checkLeft
    Compare16 {floors+FLOOR_WALKRIGHT,x}, prevX
    bcs     stopRight
    Compare16 prevX, runnerX
    bcs     ok                  ; moving away from the edge
    bcc     stay                ; always
stopRight:
    lda     floors+FLOOR_WALKRIGHT,x
    ldy     floors+FLOOR_WALKRIGHT+1,x
    jmp     store

checkLeft:
    Compare16 runnerX, {floors+FLOOR_WALKLEFT,x}
    bcs     ok
    Compare16 prevX, {floors+FLOOR_WALKLEFT,x}
    bcs     stopLeft
    Compare16 runnerX, prevX
    bcs     ok
stay:
    lda     prevX
    ldy     prevX+1
    jmp     store
stopLeft:
    lda     floors+FLOOR_WALKLEFT,x
    ldy     floors+FLOOR_WALKLEFT+1,x
store:
    sta     runnerX
    sty     runnerX+1
ok:
    clc
    rts
.endproc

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

newScene:       .byte   0               ; not 0: call setUpScene
firstFloor:     .byte   0               ; list in use: VIEWER_FLOORS, ROOM_FLOORS
floorIndex:     .byte   0               ; floor he's on (playing)
prevX:          .word   0               ; before the last move
prevY:          .word   0

;-----------------------------------------------------------------------------
; Floors
;
; A standing jump gets him onto a floor up to 16 rows higher, a running jump
; about 10 rows and, on the level, across about 57 pixels (8 columns)
;-----------------------------------------------------------------------------

floors:
VIEWER_FLOORS   = * - floors
    Floor   GROUND_ROW, 0, 79
    Floor   LOWER_ROW,  0, 79
    .byte   0

ROOM_FLOORS     = * - floors
    Floor   150,  0, 29         ; main floor: he starts here
    Floor   150, 36, 69         ; across the pit
    Floor   184,  0, 79         ; bottom. It must go right across
    Floor   171, 70, 79         ; way back up at the right
    Floor   158, 72, 79
    Floor   138, 56, 65         ; up to the top floor
    Floor   125, 50, 59
    Floor   112, 30, 53         ; top floor, with another gap
    Floor   112,  8, 23
    .byte   0
.assert * - floors < 256 - FLOOR_SIZE, error, "too many floors for a byte index"
