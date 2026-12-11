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
; ledges (ledge.asm). A wall one column wide is a thin wall: a single line down
; the middle of its column (THIN_PIXEL), and its sides and corners are there
;-----------------------------------------------------------------------------

WALK_MARGIN     = 8             ; pixels from an edge that the walk stops
BOX_HEIGHT      = 6             ; rows: the vault is drawn for this
BOX_MARGIN      = 4             ; pixels
THIN_PIXEL      = 3             ; a thin wall's line, in its column

; Distances to a box are to BOX_MARGIN from its side
BOX_WALK        = 6*16          ; 12.4: as close as he can go on the floor
BOX_RUN         = 20*16         ; he stops running here

; The room in use, unpacked by loadRoom from the level data (levelData.asm,
; from tools/levels.json) into free main memory. Floors, boxes and walls are
; parallel arrays indexed by X, boxes first and walls last, ending with a row
; of 0. Ropes are rope.asm's records
MAX_FLOORS      = 32            ; exportLevels.py checks
MAX_ROPES       = 8
ROOM_RAM        = $0800

floorRow        = ROOM_RAM                      ; the line (a box's or wall's top)
floorFirst      = floorRow+MAX_FLOORS+1         ; first and last column of 7 pixels
floorLast       = floorFirst+MAX_FLOORS
floorBase       = floorLast+MAX_FLOORS          ; box or wall: the row it stands on. 0 = a floor
floorTopLo      = floorBase+MAX_FLOORS          ; 12.4: where his feet go
floorTopHi      = floorTopLo+MAX_FLOORS
floorLeftLo     = floorTopHi+MAX_FLOORS         ; ends (a box's and wall's are
floorLeftHi     = floorLeftLo+MAX_FLOORS        ; BOX_MARGIN out from the sides)
floorRightLo    = floorLeftHi+MAX_FLOORS
floorRightHi    = floorRightLo+MAX_FLOORS
floorWalkLeftLo = floorRightHi+MAX_FLOORS       ; how far the walk goes
floorWalkLeftHi = floorWalkLeftLo+MAX_FLOORS
floorWalkRightLo= floorWalkLeftHi+MAX_FLOORS
floorWalkRightHi= floorWalkRightLo+MAX_FLOORS
ropes           = floorWalkRightHi+MAX_FLOORS
lbars           = ropes+(MAX_ROPES+1)*ROPE_SIZE ; bar.asm's records
ROOM_RAM_END    = lbars+(MAX_LBARS+1)*LBAR_SIZE
AUX_COPY        = $1900         ; auxCopy: a room's level data, a name or text
.assert ROOM_RAM_END <= AUX_COPY, error, "the room runs into AUX_COPY"

; Elements in the level data (exportLevels.py)
ROOM_FLOOR      = 1
ROOM_BOX        = 2
ROOM_WALL       = 3
ROOM_ROPE       = 4
ROOM_BAR        = 5

; Compare two 12.4 values: carry set if first >= second. Changes A
.macro  Compare16 first, second
    lda     first
    cmp     second
    lda     1+first
    sbc     1+second
.endmacro

; The same, with the low and high bytes given apart (for the floor arrays)
.macro  CompareLoHi firstLo, firstHi, secondLo, secondHi
    lda     firstLo
    cmp     secondLo
    lda     firstHi
    sbc     secondHi
.endmacro

.segment "CODE"

;-----------------------------------------------------------------------------
; setUpScene
;
; Draw the floors on both pages and keep a copy for restoreBox. Takes a few
; tenths of a second. Page 2 is the next to be drawn on afterward
;-----------------------------------------------------------------------------
.proc   setUpScene
    SkipFrameCheck
    sta     LOWSCR
    lda     #$00
    sta     newScene
    sta     pageRows            ; nobody to erase
    sta     pageRows+1
    sta     pageDirty
    sta     pageDirty+1
    sta     pageBar
    sta     pageBar+1
    lda     #$ff                ; no best time's tick (course.asm)
    sta     pageTick
    sta     pageTick+1
    lda     #0
    sta     drawPage
    jsr     newPages            ; the bottom line starts again (line.asm)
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
    jsr     drawLBars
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
    ldx     #0
floorLoop:
    ldy     floorRow,x
    beq     done
    jsr     setRow
    jsr     isThin
    bne     :+
    ldy     floorRow,x          ; a thin wall: the line from the row below
    jmp     sideLoop            ; its top (drawPixels would cut a floor there)
:
    lda     floorFirst,x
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
    cmp     floorLast,x
    bne     columnLoop

    lda     floorBase,x
    beq     nextFloor
    ldy     floorRow,x
sideLoop:
    iny
    tya
    cmp     floorBase,x
    beq     nextFloor
    sty     temp2ZP
    jsr     setRow
    jsr     isThin
    beq     thin
    lda     floorFirst,x
    ldy     #$01                ; leftmost pixel
    jsr     drawPixels
    lda     floorLast,x
    ldy     #$40                ; rightmost
    jsr     drawPixels
    ldy     temp2ZP
    bne     sideLoop            ; always
thin:
    lda     floorFirst,x
    ldy     #1<<THIN_PIXEL
    jsr     drawPixels
    ldy     temp2ZP
    bne     sideLoop            ; always

nextFloor:
    inx
    bne     floorLoop           ; always
done:
    bit     onTitle
    bpl     :+
    jmp     drawTitleScreen     ; tail call
:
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

; Z set if block X is a thin wall (a box or wall one column wide: boxes are
; always 2). Keeps X and Y
.proc   isThin
    lda     floorBase,x
    beq     no
    lda     floorFirst,x
    cmp     floorLast,x
    rts
no:
    lda     #1                  ; Z clear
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
    ldx     #0
floorLoop:
    lda     floorRow,x
    beq     none
    CompareLoHi runnerY, runnerY+1, {floorTopLo,x}, {floorTopHi,x}
    bcc     next                ; still above it
    CompareLoHi {floorTopLo,x}, {floorTopHi,x}, prevY, prevY+1
    bcc     next                ; was already below it
    jsr     overFloor
    bcc     found
next:
    inx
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
    lda     floorTopLo,x
    sta     runnerY
    lda     floorTopHi,x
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
    CompareLoHi {floorRightLo,x}, {floorRightHi,x}, runnerX, runnerX+1
    bcc     off
    CompareLoHi runnerX, runnerX+1, {floorLeftLo,x}, {floorLeftHi,x}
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
    lda     floorWalkRightLo,x
    sta     limitX
    lda     floorWalkRightHi,x
    sta     limitX+1
    jsr     limitRight
    lda     floorWalkLeftLo,x
    sta     limitX
    lda     floorWalkLeftHi,x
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

    ldx     #0
boxLoop:
    lda     floorRow,x
    beq     done
    lda     tempZP
    cmp     floorBase,x
    bcs     next                ; not a box, or he's below it
    CompareLoHi {floorTopLo,x}, {floorTopHi,x}, prevY, prevY+1
    bcs     next                ; above it
    CompareLoHi {floorLeftLo,x}, {floorLeftHi,x}, prevX, prevX+1
    bcc     rightSide

    lda     floorLeftLo,x
    sec
    sbc     boxMargin
    sta     limitX
    lda     floorLeftHi,x
    sbc     #0
    sta     limitX+1
    jsr     limitRight
    jmp     check
rightSide:
    lda     floorRightLo,x
    clc
    adc     boxMargin
    sta     limitX
    lda     floorRightHi,x
    adc     #0
    sta     limitX+1
    jsr     limitLeft
check:
    bcc     next
    inc     boxHit
    stx     boxHitIndex         ; (the wall kick)
next:
    inx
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
    ldx     #0
boxLoop:
    lda     floorRow,x
    beq     done
    lda     floorBase,x
    cmp     floorRow,y
    bne     next                ; not a box, or not on this floor
    sec
    bit     facing
    bmi     left
    lda     floorLeftLo,x
    sbc     runnerX
    sta     tempZP
    lda     floorLeftHi,x
    sbc     runnerX+1
    jmp     :+
left:
    lda     runnerX
    sbc     floorRightLo,x
    sta     tempZP
    lda     runnerX+1
    sbc     floorRightHi,x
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
    inx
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
    CompareLoHi runnerX, runnerX+1, {floorWalkRightLo,y}, {floorWalkRightHi,y}
    rts
left:
    CompareLoHi {floorWalkLeftLo,y}, {floorWalkLeftHi,y}, runnerX, runnerX+1
    rts
.endproc

;-----------------------------------------------------------------------------
; loadRoom
;
; Unpack room A (ROOM_*) from the level data: the floors, boxes, walls and
; ropes, and the header (start, plate, exit, time)
;-----------------------------------------------------------------------------
.proc   loadRoom
    sta     roomIndex
    tax
    lda     roomLo,x            ; its level data, from aux (it's under 256 bytes:
    ldy     roomHi,x            ; exportLevels.py checks)
    jsr     auxCopy
    lda     #<AUX_COPY
    sta     roomPtr
    lda     #>AUX_COPY
    sta     roomPtr+1
    ldy     #0
:
    lda     (roomPtr),y
    sta     roomHeader,y
    iny
    cpy     #ROOM_HEADER_SIZE
    bne     :-
    lda     #0
    sta     ropeOffset
    sta     lbarOffset
    ldx     #0                  ; floors so far

elementLoop:
    lda     (roomPtr),y
    iny
    cmp     #ROOM_FLOOR
    beq     floor
    cmp     #ROOM_BOX
    beq     box
    cmp     #ROOM_WALL
    beq     wall
    cmp     #ROOM_ROPE
    jeq     rope
    cmp     #ROOM_BAR
    jeq     bar
    ; The end
    lda     #0
    sta     floorRow,x
    ldx     ropeOffset
    sta     ropes+ROPE_BOTTOM,x
    ldx     lbarOffset
    sta     lbars+LBAR_ROW,x
    jmp     loadCourse          ; tail call

floor:
    lda     (roomPtr),y
    iny
    sta     floorRow,x
    lda     #0
    sta     floorBase,x
    sta     endMargin
    jsr     columns
    jsr     ends
    jsr     walkToEnds
    jmp     next

box:
    lda     (roomPtr),y         ; the row it stands on
    iny
    sta     floorBase,x
    sec
    sbc     #BOX_HEIGHT
    sta     floorRow,x
    lda     #BOX_MARGIN*16
    sta     endMargin
    jsr     columns
    jsr     ends
narrow:
    lda     endL                ; too narrow to walk on: both walk limits in
    clc                         ; the middle
    adc     endR
    sta     tempZP
    lda     endL+1
    adc     endR+1
    lsr
    ror     tempZP
    sta     floorWalkLeftHi,x
    sta     floorWalkRightHi,x
    lda     tempZP
    sta     floorWalkLeftLo,x
    sta     floorWalkRightLo,x
    jmp     next

wall:
    lda     (roomPtr),y         ; top
    iny
    sta     floorRow,x
    lda     (roomPtr),y         ; base
    iny
    sta     floorBase,x
    lda     #BOX_MARGIN*16
    sta     endMargin
    jsr     columns
    jsr     isThin
    bne     wide
    lda     endL                ; thin: one pixel, its line
    clc
    adc     #THIN_PIXEL*16
    sta     endL
    bcc     :+
    inc     endL+1
:
    lda     endL
    clc
    adc     #16
    sta     endR
    lda     endL+1
    adc     #0
    sta     endR+1
    jsr     ends
    jmp     narrow
wide:
    jsr     ends
    jsr     walkToEnds

next:
    lda     floorRow,x          ; his feet: (row - 1) * 16
    sec
    sbc     #1
    sta     tempZP
    lda     #0
    .repeat 4
    asl     tempZP
    rol
    .endrepeat
    sta     floorTopHi,x
    lda     tempZP
    sta     floorTopLo,x
    inx
    jmp     elementLoop

rope:
    stx     floorCount
    ldx     ropeOffset
    lda     (roomPtr),y         ; column
    iny
    sta     ropes+ROPE_COL,x
    jsr     times112            ; x: the middle of the column
    clc
    lda     t112
    adc     #3*16
    sta     ropes+ROPE_X,x
    lda     t112+1
    adc     #0
    sta     ropes+ROPE_X+1,x
    lda     (roomPtr),y         ; top: his higher hand is 25 rows down from it
    iny
    sta     ropes+ROPE_TOP,x
    clc
    adc     #25
    jsr     rowTo124
    sta     ropes+ROPE_MINY+1,x
    lda     tempZP
    sta     ropes+ROPE_MINY,x
    lda     (roomPtr),y         ; bottom: the lower hand 18 rows up from it
    iny
    sta     ropes+ROPE_BOTTOM,x
    clc
    adc     #18
    jsr     rowTo124
    sta     ropes+ROPE_MAXY+1,x
    lda     tempZP
    sta     ropes+ROPE_MAXY,x
    txa
    clc
    adc     #ROPE_SIZE
    sta     ropeOffset
    ldx     floorCount
    jmp     elementLoop

bar:
    stx     floorCount
    ldx     lbarOffset
    lda     (roomPtr),y         ; row
    iny
    sta     lbars+LBAR_ROW,x
    jsr     rowTo124
    sta     lbars+LBAR_Y+1,x
    lda     tempZP
    sta     lbars+LBAR_Y,x
    lda     (roomPtr),y         ; column: his hands on the middle pixel
    iny
    sta     lbars+LBAR_COL,x
    jsr     times112
    clc
    lda     t112
    adc     #3*16
    sta     lbars+LBAR_X,x
    lda     t112+1
    adc     #0
    sta     lbars+LBAR_X+1,x
    txa
    clc
    adc     #LBAR_SIZE
    sta     lbarOffset
    ldx     floorCount
    jmp     elementLoop

; floorFirst/Last from the next two bytes: endL = first * 112, endR = (last +
; 1) * 112
columns:
    lda     (roomPtr),y
    iny
    sta     floorFirst,x
    jsr     times112
    lda     t112
    sta     endL
    lda     t112+1
    sta     endL+1
    lda     (roomPtr),y
    iny
    sta     floorLast,x
    clc
    adc     #1
    jsr     times112
    lda     t112
    sta     endR
    lda     t112+1
    sta     endR+1
    rts

; The ends, endMargin past endL and endR
ends:
    lda     endL                ; left = endL - endMargin
    sec
    sbc     endMargin
    sta     floorLeftLo,x
    lda     endL+1
    sbc     #0
    sta     floorLeftHi,x
    lda     endR                ; right = endR - 1 + endMargin
    clc
    adc     endMargin
    sta     tempZP
    lda     endR+1
    adc     #0
    sta     temp2ZP
    lda     tempZP
    sec
    sbc     #1
    sta     floorRightLo,x
    lda     temp2ZP
    sbc     #0
    sta     floorRightHi,x
    rts

; The walk stops WALK_MARGIN in from the column ends
walkToEnds:
    lda     endL
    clc
    adc     #WALK_MARGIN*16
    sta     floorWalkLeftLo,x
    lda     endL+1
    adc     #0
    sta     floorWalkLeftHi,x
    lda     endR
    sec
    sbc     #WALK_MARGIN*16
    sta     floorWalkRightLo,x
    lda     endR+1
    sbc     #0
    sta     floorWalkRightHi,x
    rts
.endproc
.assert WALK_MARGIN*16 < 256 && BOX_MARGIN*16 < 256, error, "loadRoom adds these as bytes"

; t112 = A * 112 (a column's left pixel, 12.4). Keeps X and Y
.proc   times112
    sta     tempA
    sta     t112
    lda     #0
    sta     t112+1
    .repeat 3                   ; * 8
    asl     t112
    rol     t112+1
    .endrepeat
    lda     t112                ; - itself: * 7
    sec
    sbc     tempA
    sta     t112
    bcs     :+
    dec     t112+1
:
    .repeat 4                   ; * 16
    asl     t112
    rol     t112+1
    .endrepeat
    rts
.endproc

; A:tempZP = row A * 16 (12.4). Keeps X and Y
.proc   rowTo124
    sta     tempZP
    lda     #0
    .repeat 4
    asl     tempZP
    rol
    .endrepeat
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

; The room's header (exportLevels.py)
roomHeader:
roomStartX:     .word   0               ; 12.4
roomStartRow:   .byte   0               ; the floor line he starts on
roomFacing:     .byte   0               ; FACE_*
plateRow:       .byte   0               ; 0: none
plateCol:       .byte   0
exitRow:        .byte   0               ; 0: none
exitCol:        .byte   0
timeFrames:     .word   0               ; game frames
barSpeed:       .word   0               ; 1/256 pixels a game frame
roomFlags:      .byte   0               ; bit 7: the bottom line of text is free
ROOM_HEADER_SIZE = * - roomHeader

roomIndex:      .byte   0               ; loadRoom: the room in use
ropeOffset:     .byte   0
floorCount:     .byte   0
endMargin:      .byte   0
lbarOffset:     .byte   0               ; loadRoom
endL:           .word   0               ; a floor's column ends
endR:           .word   0
t112:           .word   0               ; times112
tempA:          .byte   0

toScene:        .byte   0               ; bit 7: drawPixels
newScene:       .byte   0               ; not 0: call setUpScene
floorIndex:     .byte   0               ; floor he's on (playing)
prevX:          .word   0               ; before the last move
prevY:          .word   0
limitX:         .word   0               ; limitRight, limitLeft
boxMargin:      .byte   0               ; limitBoxes
boxHit:         .byte   0
boxHitIndex:    .byte   0               ; the last box or wall that stopped him
boxDist:        .word   0               ; findBox
boxFound:       .byte   0
