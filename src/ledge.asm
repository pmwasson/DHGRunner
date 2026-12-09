;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Ledges: the top corners of walls (see room.asm)
;
;   Up              facing a wall on the floor: jump at it and grab its top.
;                   In the air, held: grab a ledge his hands reach
;   Up (hanging)    climb up onto the top. Held all along, he doesn't stop
;   Down / button 0 let go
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
    ldx     firstFloor
wallLoop:
    lda     floors+FLOOR_ROWNUM,x
    beq     no
    jsr     wallHeight
    cmp     #LEDGE_MIN
    bcc     next

    ; Sideways: where his hips go with his hands on the corner
    jsr     hangPosition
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
    txa
    clc
    adc     #FLOOR_SIZE
    tax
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
    ldx     #MOVE_CLIMB
    lda     #CLIMB_GRAB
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
    lda     floors+FLOOR_BASE,x
    beq     done
    sec
    sbc     floors+FLOOR_ROWNUM,x
done:
    rts
.endproc

; hangX, hangY = where he is (12.4) hanging from the corner of wall X that
; he's facing. Keeps X
.proc   hangPosition
    lda     floors+FLOOR_TOP,x
    clc
    adc     #<(HANG_Y*16)
    sta     hangY
    lda     floors+FLOOR_TOP+1,x
    adc     #>(HANG_Y*16)
    sta     hangY+1
    bit     facing
    bmi     left
    ; Hand on the left side's top pixel (FLOOR_LEFT is BOX_MARGIN out from it)
    lda     floors+FLOOR_LEFT,x
    sec
    sbc     #<((HANG_X-BOX_MARGIN)*16)
    sta     hangX
    lda     floors+FLOOR_LEFT+1,x
    sbc     #>((HANG_X-BOX_MARGIN)*16)
    sta     hangX+1
    rts
left:
    ; Or the right side's (FLOOR_RIGHT + 1 is BOX_MARGIN + 1 out)
    lda     floors+FLOOR_RIGHT,x
    clc
    adc     #<((HANG_X-BOX_MARGIN-1)*16+1)
    sta     hangX
    lda     floors+FLOOR_RIGHT+1,x
    adc     #>((HANG_X-BOX_MARGIN-1)*16+1)
    sta     hangX+1
    rts
.endproc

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
    jsr     findBox             ; (keeps X)
    lda     boxDist
    cmp     #<LEDGE_RANGE
    lda     boxDist+1
    sbc     #>LEDGE_RANGE
    bcs     no
    stx     tempZP
    ldx     boxFound
    jsr     wallHeight
    ldx     tempZP
    cmp     #LEDGE_MIN
    bcc     no
    cmp     #LEDGE_MAX+1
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
; hang
;
; Every game frame in MOVE_CLIMB. At the Hang step: stay there unless up is
; held, or let go. Carry set if animate has nothing more to do
;-----------------------------------------------------------------------------
.proc   hang
    lda     stepIndex
    cmp     #CLIMB_HANG
    bne     go
    lda     jumpBuffer
    bne     letGo
    lda     inputState
    and     #INPUT_DOWN
    bne     letGo
    lda     inputState
    and     #INPUT_UP
    bne     go
    sec                         ; hang on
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
    lda     floors+FLOOR_TOP,x
    sta     runnerY
    sec
    sbc     #1
    sta     prevY
    lda     floors+FLOOR_TOP+1,x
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
; Variables
;-----------------------------------------------------------------------------

ledgeIndex:     .byte   0               ; wall he's on
ledgeJump:      .byte   0               ; bit 7: jumped at a wall, so grab it
ledgeGlide:     .byte   0               ; airSpeed for that jump
hangX:          .word   0               ; hangPosition
hangY:          .word   0
