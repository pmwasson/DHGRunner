;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Ledges: the top corners of walls (see room.asm)
;
;   Up              facing a wall on the floor: jump at it and grab its top.
;                   In the air, held: grab a ledge his hands reach
;   Up (hanging)    climb up onto the top. Held all along, he doesn't stop
;   Down / button 0 let go
;   Button 0        running at a wall: run up it and grab the top (up does the
;                   same on one he could jump to)
;   Up / button 0   facing a low wall: mantle it (hands on top, knee up, stand).
;                   In the air, up held: mantle one his hands reach
;   Down            standing on a wall with his back to its edge: lower himself
;                   over it into the hang (the climb backward)
;
; Hanging and climbing are MOVE_CLIMB, from its Grab step: the steps' own
; motion takes him up and over, and hang keeps him at the Hang step until up
; is held
;-----------------------------------------------------------------------------

LEDGE_MIN       = 27            ; rows: lowest wall to hang from (his feet are
                                ; 25 rows below the top)
LEDGE_MAX       = 42            ; highest he can jump to from the floor
LEDGE_RANGE     = 40*16         ; 12.4 distance (findBox) to jump at a wall from
LEDGE_GLIDE     = 64            ; 1/16 pixels a game frame: fastest jump at a wall
LEDGE_REACH     = 8*16          ; 12.4: how far off his hands can be sideways
LEDGE_NEAR      = 3*16          ; and up or down
HANG_X          = 6             ; his hand from the root at the Grab step
HANG_Y          = 26            ; rows from his hand on the top to the root
CLIMB_GRAB      = 1             ; steps of MOVE_CLIMB
CLIMB_HANG      = 2

; Mantle: low walls. From the floor, during Reach he moves evenly to where his
; hand is on the corner at Hands down; from there the steps' own motion takes
; him up and onto the top. His feet are MANTLE_Y below the top at Hands down,
; so the lowest wall leaves them on the floor, and the tallest is as high as
; he jumps. Ledges start just above that
MANTLE_MIN      = 10            ; rows
MANTLE_MAX      = LEDGE_MIN-1
MANTLE_RANGE    = 32*16         ; 12.4 distance (findBox) to start from
MANTLE_X        = 11            ; his hand from the root at Hands down
MANTLE_Y        = 10
MANTLE_REACH    = 1             ; steps. The first is the run's Contact: skip it
MANTLE_HANDS    = 2
MANTLE_FRAMES   = 8             ; game frames of Reach

; Wall run. During Plant he moves to where his foot is on the wall, and after
; that the steps' own sideways motion takes him to the top. Upward, he moves the
; same amount every game frame from Plant to Grab, to where he hangs from the
; top, however tall the wall is. Then he goes into the climb at its Grab, which
; is the same pose
WALLRUN_MAX     = 48            ; rows: tallest wall (it's drawn for 39)
WALLRUN_RANGE   = 40*16         ; 12.4 distance (findBox) to start from
WALLRUN_PLANT   = 1             ; steps. The first is the run's Contact: skip it
WALLRUN_GRAB    = 4
WALLRUN_FRAMES  = 12            ; game frames from Plant to Grab (testRunner checks)
PLANT_FRAMES    = 4             ; game frames of Plant

; Lowering himself over an edge (MOVE_LOWER, the climb backward). During its
; first step he moves evenly to where it starts, LOWER_X in front of where he
; would grab the corner behind him (hangPosition), which is where the climb
; leaves him; its steps take him down, and at the end he hangs at the climb's
; Hang
LOWER_X         = 237           ; 1/16 pixels (testRunner checks)
LOWER_RANGE     = 15*16         ; 12.4: how far off he can start
LOWER_FRAMES    = 8             ; game frames of its first step
HANG_MOTION     = 16            ; 1/16 pixels: the climb's Grab to Hang, backward

.segment "CODE"

;-----------------------------------------------------------------------------
; tryLedge
;
; In the air: if up is held (or he jumped at a wall) and his hands reach the
; top corner of a wall he's facing, grab it and return carry set
;-----------------------------------------------------------------------------
.proc   tryLedge
    lda     grabDelay
    bne     no
    lda     inputState
    and     #INPUT_UP
    ora     ledgeJump
    beq     no
    ldx     #0
wallLoop:
    lda     floorRow,x
    beq     no
    jsr     wallHeight
    cmp     #MANTLE_MIN
    bcc     next
    cmp     #LEDGE_MIN
    bcs     ledge
    jsr     mantlePosition      ; low: mantle it
    lda     #MOVE_MANTLE
    ldy     #MANTLE_HANDS
    bne     :+                  ; always
ledge:
    jsr     hangPosition        ; hang from it
    lda     #MOVE_CLIMB
    ldy     #CLIMB_GRAB
:
    sta     grabMove
    sty     grabStep

    ; Sideways: where his hips go with his hands on the corner
    lda     runnerX
    sec
    sbc     hangX
    tay
    lda     runnerX+1
    sbc     hangX+1
    jsr     near
    bcs     next
    cmp     #LEDGE_REACH
    bcs     next

    ; Up and down: near it, or went past it since the last game frame
    lda     runnerY
    sec
    sbc     hangY
    tay
    lda     runnerY+1
    sbc     hangY+1
    sta     temp2ZP             ; sign of where he is now
    jsr     near
    bcs     :+
    cmp     #LEDGE_NEAR
    bcc     grab
:
    lda     prevY
    cmp     hangY
    lda     prevY+1
    sbc     hangY+1
    eor     temp2ZP
    bmi     grab                ; on the other side of it before
next:
    inx
    bne     wallLoop            ; always
no:
    clc
    rts

grab:
    stx     ledgeIndex
    lda     hangX
    sta     runnerX
    lda     hangX+1
    sta     runnerX+1
    lda     hangY
    sta     runnerY
    lda     hangY+1
    sta     runnerY+1
    lda     #DROP_NONE
    sta     dropState
    sta     lateJump
    sta     ledgeJump
    ldx     grabMove
    lda     grabStep
    jsr     joinMove
    sec
    rts

; A:Y = a signed distance: carry clear if it's under 256, with A = how far
near:
    beq     positive
    cmp     #$ff
    bne     far
    tya
    eor     #$ff                ; negate
    clc
    adc     #1
    beq     far                 ; (-256)
    clc
    rts
positive:
    tya
    clc
    rts
far:
    sec
    rts
.endproc

; A = height of block X in rows, 0 if it's a floor. Keeps X
.proc   wallHeight
    lda     floorBase,x
    beq     done
    sec
    sbc     floorRow,x
done:
    rts
.endproc

; hangX, hangY = where he is (12.4) hanging from the corner of wall X that
; he's facing / with his hands on it at the mantle's Hands down. Keeps X
.proc   hangPosition
    lda     #HANG_X
    ldy     #HANG_Y
    bne     cornerPosition      ; always
.endproc

.proc   mantlePosition
    lda     #MANTLE_X
    ldy     #MANTLE_Y
    ; fall through
.endproc

; The same with his hand A pixels in front of the root and Y rows above it
.proc   cornerPosition
    asl                         ; * 16 (A < 16)
    asl
    asl
    asl
    sta     handX
    lda     #0
    sta     hangY+1
    tya
    .repeat 4
    asl
    rol     hangY+1
    .endrepeat
    clc
    adc     floorTopLo,x
    sta     hangY
    lda     hangY+1
    adc     floorTopHi,x
    sta     hangY+1
    bit     facing
    bmi     left
    ; Hand on the left side's top pixel (FLOOR_LEFT is BOX_MARGIN out from it)
    lda     floorLeftLo,x
    clc
    adc     #BOX_MARGIN*16
    tay
    lda     floorLeftHi,x
    adc     #0
    sta     hangX+1
    tya
    sec
    sbc     handX
    sta     hangX
    bcs     :+
    dec     hangX+1
:
    rts
left:
    ; Or the right side's (FLOOR_RIGHT + 1 is BOX_MARGIN + 1 out)
    lda     floorRightLo,x
    clc
    adc     handX
    tay
    lda     floorRightHi,x
    adc     #0
    sta     hangX+1
    tya
    sec
    sbc     #(BOX_MARGIN+1)*16-1
    sta     hangX
    bcs     :+
    dec     hangX+1
:
    rts
.endproc
.assert HANG_X < 16 && MANTLE_X < 16, error, "cornerPosition: x * 16 must fit in a byte"

;-----------------------------------------------------------------------------
; tryLedgeJump
;
; On the floor: if up is held and he's facing a wall close enough, with a top
; he can reach, jump at it (grabbing it on the way) and return carry set.
; Keeps X when it returns carry clear
;-----------------------------------------------------------------------------
.proc   tryLedgeJump
    lda     inputState
    and     #INPUT_UP
    beq     no
    lda     grabDelay
    bne     no
    jsr     tryMantle           ; a low wall? (keeps X if not)
    bcc     :+
    rts
:
    jsr     findBox             ; (keeps X)
    lda     boxDist
    cmp     #<LEDGE_RANGE
    lda     boxDist+1
    sbc     #>LEDGE_RANGE
    bcs     no
    lda     #LEDGE_MAX+1        ; running: he can run up taller ones
    cpx     #MOVE_RUN
    bne     :+
    lda     #WALLRUN_MAX+1
:
    sta     temp2ZP
    stx     tempZP
    ldx     boxFound
    jsr     wallHeight
    ldx     tempZP
    cmp     #LEDGE_MIN
    bcc     no
    cmp     temp2ZP
    bcs     no

    ; Glide there in 4 game frames, so he can grab it on the way up, but no
    ; faster than LEDGE_GLIDE. limitBoxes stops him at the wall
    lda     boxDist+1
    sta     temp2ZP
    lda     boxDist
    .repeat 2
    lsr     temp2ZP
    ror
    .endrepeat
    cmp     #LEDGE_GLIDE
    bcc     :+
    lda     #LEDGE_GLIDE
:
    pha
    jsr     startJump           ; (clears ledgeGlide)
    pla
    sta     ledgeGlide
    lda     #$80
    sta     ledgeJump
    sec
    rts
no:
    clc
    rts
.endproc

;-----------------------------------------------------------------------------
; tryMantle
;
; X = the current move. If he's facing a low wall close enough, mantle it and
; return carry set. Keeps X when it returns carry clear
;-----------------------------------------------------------------------------
.proc   tryMantle
    jsr     findBox             ; (keeps X)
    lda     boxDist
    cmp     #<MANTLE_RANGE
    lda     boxDist+1
    sbc     #>MANTLE_RANGE
    bcs     no
    txa
    pha
    ldx     boxFound
    jsr     wallHeight
    cmp     #MANTLE_MIN
    bcc     notLow
    cmp     #MANTLE_MAX+1
    bcs     notLow
    stx     ledgeIndex
    jsr     mantlePosition
    pla

    ; An eighth of the way to Hands down each game frame of Reach
    lda     hangX
    sec
    sbc     runnerX
    sta     tempZP
    lda     hangX+1
    sbc     runnerX+1
    sta     temp2ZP
    ldy     #3
    jsr     shiftRight
    lda     tempZP
    sta     wallSpeedX
    lda     hangY
    sec
    sbc     runnerY
    sta     tempZP
    lda     hangY+1
    sbc     runnerY+1
    sta     temp2ZP
    ldy     #3
    jsr     shiftRight
    lda     tempZP
    sta     wallSpeedY

    lda     #0
    sta     jumpBuffer
    sta     ledgeJump
    ldx     #MOVE_MANTLE
    lda     #MANTLE_REACH
    jsr     joinMove
    lda     #MANTLE_FRAMES
    sta     poseTimer
    sec
    rts
notLow:
    pla
    tax
no:
    clc
    rts
.endproc
.assert MANTLE_FRAMES = 8, error, "tryMantle divides by 8"
.assert (MANTLE_RANGE+MANTLE_X*16)/8 < 128, error, "tryMantle: the glide must fit in a signed byte"

;-----------------------------------------------------------------------------
; mantleStep
;
; The end of a mantle step. Reach: put him exactly at Hands down (he has
; moved there already). The others move by their own motion
;-----------------------------------------------------------------------------
.proc   mantleStep
    lda     stepIndex
    cmp     #MANTLE_REACH
    jne     animate::move
    lda     hangX
    sta     runnerX
    lda     hangX+1
    sta     runnerX+1
    lda     hangY
    sta     runnerY
    lda     hangY+1
    sta     runnerY+1
    jmp     animate::nextStep   ; tail call
.endproc

;-----------------------------------------------------------------------------
; hang
;
; Every game frame in MOVE_CLIMB. At the Hang step: stay there unless up is
; held, or let go. Carry set if animate has nothing more to do
;-----------------------------------------------------------------------------
.proc   hang
    lda     stepIndex
    cmp     #CLIMB_HANG
    bne     go
    bit     hangWait            ; lowered with down held: not until it's let go
    bpl     :+
    lda     inputState
    and     #INPUT_DOWN
    bne     hangOn
    sta     hangWait
:
    lda     jumpBuffer
    bne     letGo
    lda     inputState
    and     #INPUT_DOWN
    bne     letGo
    lda     inputState
    and     #INPUT_UP
    bne     go
hangOn:
    sec
    rts
go:
    clc
    rts

letGo:
    lda     #0
    sta     jumpBuffer
    sta     fallSpeed
    sta     airSpeed
    lda     #GRAB_DELAY
    sta     grabDelay
    lda     #DROP_FALLING
    sta     dropState
    ldx     #MOVE_LETGO
    jsr     changeMove
    sec
    rts
.endproc

;-----------------------------------------------------------------------------
; climbed
;
; The climb has finished: stand on the top (or the floor along it)
;-----------------------------------------------------------------------------
.proc   climbed
    ldx     ledgeIndex
    lda     floorTopLo,x
    sta     runnerY
    sec
    sbc     #1
    sta     prevY
    lda     floorTopHi,x
    sta     runnerY+1
    sbc     #0
    sta     prevY+1
    jsr     findFloor           ; the first one in the list
    bcs     :+
    ldx     ledgeIndex
    jsr     standOnFloor
:
    jmp     stand               ; tail call
.endproc

;-----------------------------------------------------------------------------
; tryLower
;
; X = the current move, on the floor. If down is held and he's on top of a
; wall he could hang from, with its corner behind him close enough, lower
; himself into the hang and return carry set. Keeps X when it returns carry
; clear
;-----------------------------------------------------------------------------
.proc   tryLower
    lda     inputState
    and     #INPUT_DOWN
    beq     no
    lda     grabDelay
    bne     no
    cpx     #MOVE_RUN
    beq     no
    stx     lowerMove
    ldx     #0
wallLoop:
    lda     floorRow,x
    beq     none
    jsr     wallHeight
    cmp     #LEDGE_MIN
    bcc     next
    lda     runnerY             ; standing on its top's row
    cmp     floorTopLo,x
    bne     next
    lda     runnerY+1
    cmp     floorTopHi,x
    bne     next
    jsr     hangPosition        ; the corner he'd hang from facing this way
    ldy     #LOWER_X            ; where lowering starts: in front of that
    jsr     forwardY
    lda     hangX               ; close enough?
    sec
    sbc     runnerX
    sta     tempZP
    tay
    lda     hangX+1
    sbc     runnerX+1
    sta     temp2ZP
    jsr     tryLedge::near
    bcs     next
    cmp     #LOWER_RANGE
    bcc     lower
next:
    inx
    bne     wallLoop            ; always
none:
    ldx     lowerMove
no:
    clc
    rts

lower:
    stx     ledgeIndex
    ldy     #3                  ; an eighth of the way each game frame
    jsr     shiftRight
    lda     tempZP
    sta     wallSpeedX
    lda     #0
    sta     wallSpeedY
    sta     jumpBuffer
    ldx     #MOVE_LOWER
    jsr     changeMove
    lda     #LOWER_FRAMES
    sta     poseTimer
    sec
    rts
.endproc
.assert LOWER_FRAMES = 8, error, "tryLower divides by 8"
.assert LOWER_X < 256, error, "forwardY adds a byte"

; hangX += Y (1/16 pixels) the way he faces. Keeps X
.proc   forwardY
    tya
    bit     facing
    bmi     left
    clc
    adc     hangX
    sta     hangX
    bcc     :+
    inc     hangX+1
:
    rts
left:
    sta     tempA
    lda     hangX
    sec
    sbc     tempA
    sta     hangX
    bcs     :+
    dec     hangX+1
:
    rts
.endproc

;-----------------------------------------------------------------------------
; lowerStep
;
; The end of a step of MOVE_LOWER. The first: put him exactly where it starts
; (he has moved there already). Then the steps' own motion
;-----------------------------------------------------------------------------
.proc   lowerStep
    lda     stepIndex
    bne     :+
    lda     hangX
    sta     runnerX
    lda     hangX+1
    sta     runnerX+1
:
    jmp     animate::move       ; tail call
.endproc

;-----------------------------------------------------------------------------
; lowered
;
; MOVE_LOWER has finished: hang exactly at the climb's Hang (its steps leave
; him within a fraction of a pixel of it), until down is let go and pressed
; again
;-----------------------------------------------------------------------------
.proc   lowered
    ldx     ledgeIndex
    jsr     hangPosition        ; at Grab
    ldy     #HANG_MOTION
    jsr     backY
    lda     hangX
    sta     runnerX
    lda     hangX+1
    sta     runnerX+1
    lda     hangY
    sta     runnerY
    lda     hangY+1
    sta     runnerY+1
    lda     #$80
    sta     hangWait
    ldx     #MOVE_CLIMB
    lda     #CLIMB_HANG
    jmp     joinMove            ; tail call

; hangX -= Y the way he faces
backY:
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    jsr     forwardY
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    rts
.endproc

;-----------------------------------------------------------------------------
; tryWallRun
;
; X = the current move. If he's running at a wall close enough, with a top
; he can reach, run up it and return carry set. Keeps X when it returns carry
; clear
;-----------------------------------------------------------------------------
.proc   tryWallRun
    cpx     #MOVE_RUN
    jne     no
    jsr     findBox             ; (keeps X)
    lda     boxDist
    cmp     #<WALLRUN_RANGE
    lda     boxDist+1
    sbc     #>WALLRUN_RANGE
    jcs     no
    txa
    pha
    ldx     boxFound
    jsr     wallHeight
    cmp     #LEDGE_MIN
    jcc     notWall
    cmp     #WALLRUN_MAX+1
    jcs     notWall
    stx     ledgeIndex
    jsr     hangPosition
    pla

    ; Sideways: to where Plant is drawn, back from the hang by the steps'
    ; motion, in PLANT_FRAMES game frames
    clc
    lda     wallrunSteps+WALLRUN_PLANT*STEP_SIZE+STEP_DX
    adc     wallrunSteps+(WALLRUN_PLANT+1)*STEP_SIZE+STEP_DX
    sta     tempZP
    lda     wallrunSteps+WALLRUN_PLANT*STEP_SIZE+STEP_DX+1
    adc     wallrunSteps+(WALLRUN_PLANT+1)*STEP_SIZE+STEP_DX+1
    sta     temp2ZP
    clc
    lda     tempZP
    adc     wallrunSteps+(WALLRUN_PLANT+2)*STEP_SIZE+STEP_DX
    sta     tempZP
    lda     temp2ZP
    adc     wallrunSteps+(WALLRUN_PLANT+2)*STEP_SIZE+STEP_DX+1
    sta     temp2ZP
    bit     facing
    bmi     left
    lda     hangX               ; plant = hangX - motion - runnerX
    sec
    sbc     tempZP
    tay
    lda     hangX+1
    sbc     temp2ZP
    tax
    jmp     :+
left:
    lda     hangX               ; or hangX + motion - runnerX
    clc
    adc     tempZP
    tay
    lda     hangX+1
    adc     temp2ZP
    tax
:
    tya
    sec
    sbc     runnerX
    sta     tempZP
    txa
    sbc     runnerX+1
    pha
    eor     facing              ; already past it? Go straight there, or his
    bpl     :+                  ; foot would be in the wall
    sty     runnerX
    stx     runnerX+1
    pla
    lda     #0
    sta     tempZP
    pha
:
    pla
    .repeat 2
    cmp     #$80                ; keep the sign
    ror
    ror     tempZP
    .endrepeat
    lda     tempZP
    sta     wallSpeedX

    ; Up: a twelfth of the way each game frame
    lda     hangY
    sec
    sbc     runnerY
    sta     tempZP
    lda     hangY+1
    sbc     runnerY+1
    sta     temp2ZP
    jsr     twelfth
    sta     wallSpeedY

    ldx     #MOVE_WALLRUN
    lda     #WALLRUN_PLANT
    jsr     joinMove
    sec
    rts
notWall:
    pla
    tax
no:
    clc
    rts
.endproc
.assert WALLRUN_FRAMES = 12, error, "tryWallRun divides by 12"
.assert PLANT_FRAMES = 4, error, "tryWallRun divides by 4"

; A = the signed word at tempZP / 12 (about: 1/16 + 1/64 + 1/256), as a signed
; byte. Changes tempZP
.proc   twelfth
    ldy     #4
    jsr     shiftRight
    lda     tempZP
    sta     sum
    ldy     #2
    jsr     shiftRight
    lda     tempZP
    clc
    adc     sum
    sta     sum
    ldy     #2
    jsr     shiftRight
    lda     tempZP
    clc
    adc     sum
    rts

sum:    .byte   0
.endproc

; Arithmetic shift right the word at tempZP Y times
.proc   shiftRight
    lda     temp2ZP
    cmp     #$80                ; keep the sign
    ror     temp2ZP
    ror     tempZP
    dey
    bne     shiftRight
    rts
.endproc

;-----------------------------------------------------------------------------
; moveWallRun
;
; Every game frame: if he's in the wall run, move him toward the top, or when
; he gets there, put him on it at the climb's Grab
;-----------------------------------------------------------------------------
.proc   moveWallRun
    lda     moveIndex
    cmp     #MOVE_MANTLE
    beq     mantle
    cmp     #MOVE_LOWER
    beq     lower
    cmp     #MOVE_WALLRUN
    bne     done
    lda     stepIndex
    cmp     #WALLRUN_GRAB
    bcs     grab
    cmp     #WALLRUN_PLANT
    bne     up

sideways:
    lda     wallSpeedX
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

up:
    lda     wallSpeedY
    ldx     #0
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
done:
    rts

mantle:
    lda     stepIndex           ; the mantle's Reach moves both ways
    cmp     #MANTLE_REACH
    beq     sideways
    rts
lower:
    lda     stepIndex           ; lowering: sideways during the first step
    jeq     sideways            ; (wallSpeedY is 0)
    rts

grab:
    lda     hangX               ; exactly
    sta     runnerX
    lda     hangX+1
    sta     runnerX+1
    lda     hangY
    sta     runnerY
    lda     hangY+1
    sta     runnerY+1
    lda     #0
    sta     ledgeJump
    ldx     #MOVE_CLIMB
    lda     #CLIMB_GRAB
    jmp     joinMove            ; tail call
.endproc

;-----------------------------------------------------------------------------
; wallRunStep
;
; The end of a wall run step: move by its dx (but not dy: moveWallRun does
; that), then on to the next
;-----------------------------------------------------------------------------
.proc   wallRunStep
    ldy     #STEP_DX
    bit     facing
    bmi     left
    clc
    lda     (stepPtr),y
    adc     runnerX
    sta     runnerX
    iny
    lda     (stepPtr),y
    adc     runnerX+1
    sta     runnerX+1
    jmp     animate::nextStep   ; tail call
left:
    sec
    lda     runnerX
    sbc     (stepPtr),y
    sta     runnerX
    iny
    lda     runnerX+1
    sbc     (stepPtr),y
    sta     runnerX+1
    jmp     animate::nextStep   ; tail call
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

ledgeIndex:     .byte   0               ; wall he's on
hangWait:       .byte   0               ; bit 7: hanging after lowering, down still held
lowerMove:      .byte   0               ; tryLower
ledgeJump:      .byte   0               ; bit 7: jumped at a wall, so grab it
ledgeGlide:     .byte   0               ; airSpeed for that jump
hangX:          .word   0               ; hangPosition, mantlePosition
hangY:          .word   0
handX:          .byte   0               ; cornerPosition
grabMove:       .byte   0               ; tryLedge: MOVE_CLIMB or MOVE_MANTLE
grabStep:       .byte   0               ; and its step
wallSpeedX:     .byte   0               ; 1/16 pixels and rows a game frame, signed
wallSpeedY:     .byte   0
