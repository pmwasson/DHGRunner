;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Hanging ropes
;
;   Up              grab a rope he's next to (on the floor or in the air), climb
;   Down            in the air: grab a rope. Slide down, onto a floor if there is
;                   one
;   Left / right    face that way, on the other side of the rope
;   Button 0        let go, or leap off if left or right is held
;
; On a rope he is in MOVE_ROPEUP, and climb runs instead of the rest of animate
;-----------------------------------------------------------------------------

ROPE_HANDS      = 7*16          ; 12.4: from his hips forward to the rope
GRAB_FLOOR      = 12*16         ; 12.4: how far that can be off and still grab
GRAB_AIR        = 8*16
GRAB_DELAY      = 2             ; game frames before he can grab again after letting
                                ; go, not counting any with up or down still held
ROPE_SLIDE      = 40            ; 1/16 rows a game frame
LEAP_SPEED      = 40            ; like RJUMP_SPEED

; Rope column, top, bottom: in the middle of a column of 7 pixels (0..79), first
; and last row
.macro  Rope column, top, bottom
    .byte   bottom, top, column
    .word   (column*7+3)*16                     ; 12.4 from here
    .word   (top+25)*16, (bottom+18)*16         ; his higher hand is 25 rows up,
.endmacro                                       ; the lower one 18
ROPE_BOTTOM     = 0             ; 0 = end of the list
ROPE_TOP        = 1
ROPE_COL        = 2
ROPE_X          = 3
ROPE_MINY       = 5             ; highest and lowest he can be with both hands on
ROPE_MAXY       = 7
ROPE_SIZE       = 9

.segment "CODE"

;-----------------------------------------------------------------------------
; drawRopes
;
; Draw them on page drawPage, each hanging from a short beam on the row above
; its top. Before the floors, which can cross them
;-----------------------------------------------------------------------------
.proc   drawRopes
    ldx     #0
ropeLoop:
    lda     ropes+ROPE_BOTTOM,x
    beq     done
    ldy     ropes+ROPE_TOP,x
    dey
    jsr     setRow
    lda     ropes+ROPE_COL,x
    ldy     #$7f
    jsr     drawPixels
    ldy     ropes+ROPE_TOP,x
rowLoop:
    sty     temp2ZP
    jsr     setRow
    lda     ropes+ROPE_COL,x
    ldy     #$08                ; middle pixel
    jsr     drawPixels
    ldy     temp2ZP
    tya
    iny
    cmp     ropes+ROPE_BOTTOM,x
    bne     rowLoop
    txa
    clc
    adc     #ROPE_SIZE
    tax
    bne     ropeLoop            ; always
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; tryGrab
;
; If up is held (or down, in the air) and he's next to a rope, grab it and
; return carry set.
; A = how far off his hands can be (12.4)
;-----------------------------------------------------------------------------
.proc   tryGrab
    sta     grabReach
    lda     #INPUT_UP
    bit     dropState
    bpl     :+
    lda     #INPUT_UP|INPUT_DOWN
:
    and     inputState
    beq     no
    lda     grabDelay
    bne     no
    ldx     #0
ropeLoop:
    lda     ropes+ROPE_BOTTOM,x
    beq     no
    Compare16 runnerY, {ropes+ROPE_MINY,x}
    bcc     next
    Compare16 {ropes+ROPE_MAXY,x}, runnerY
    bcc     next
    jsr     ropePosition
    lda     tempZP
    sec
    sbc     runnerX
    tay
    lda     temp2ZP
    sbc     runnerX+1
    beq     positive
    cmp     #$ff
    bne     next                ; nowhere near
    tya
    eor     #$ff                ; negate
    clc
    adc     #1
    beq     next                ; (-256)
    bne     :+                  ; always
positive:
    tya
:
    cmp     grabReach
    bcc     grab
next:
    txa
    clc
    adc     #ROPE_SIZE
    tax
    bne     ropeLoop            ; always
no:
    clc
    rts

grab:
    stx     ropeIndex
    jsr     holdRope
    lda     #DROP_NONE
    sta     dropState
    sta     lateJump
    ldx     #MOVE_ROPEUP
    jsr     changeMove
    sec
    rts
.endproc

; tempZP (word) = runnerX with his hands on rope X. Keeps X
.proc   ropePosition
    lda     ropes+ROPE_X,x
    bit     facing
    bmi     left
    sec
    sbc     #ROPE_HANDS
    sta     tempZP
    lda     ropes+ROPE_X+1,x
    sbc     #0
    sta     temp2ZP
    rts
left:
    clc
    adc     #ROPE_HANDS
    sta     tempZP
    lda     ropes+ROPE_X+1,x
    adc     #0
    sta     temp2ZP
    rts
.endproc

; Put his hands on rope ropeIndex
.proc   holdRope
    ldx     ropeIndex
    jsr     ropePosition
    lda     tempZP
    sta     runnerX
    lda     temp2ZP
    sta     runnerX+1
    rts
.endproc

;-----------------------------------------------------------------------------
; climb
;
; One game frame on a rope
;-----------------------------------------------------------------------------
.proc   climb
    ; Face left or right
    lda     inputState
    and     #INPUT_LEFT|INPUT_RIGHT
    ldy     #FACE_RIGHT
    cmp     #INPUT_RIGHT
    beq     :+
    ldy     #FACE_LEFT
    cmp     #INPUT_LEFT
    bne     faced               ; neither or both
:
    cpy     facing
    beq     faced
    sty     facing
    jsr     holdRope            ; he's on the other side of it now
faced:

    lda     jumpBuffer
    bne     leap
    lda     inputState
    and     #INPUT_UP
    bne     up
    lda     inputState
    and     #INPUT_DOWN
    bne     down
    rts                         ; hang on

leap:
    lda     #0
    sta     jumpBuffer
    lda     #GRAB_DELAY
    sta     grabDelay
    lda     inputState
    and     #INPUT_LEFT|INPUT_RIGHT
    beq     release
    ldx     #MOVE_RJUMP
    ldy     #<-LEAP_SPEED
    lda     #RJUMP_FORWARD
    jmp     leaveFloor          ; tail call

; Let go and drop
release:
    lda     #0
    sta     fallSpeed
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
    ldx     #MOVE_LETGO
    jmp     changeMove          ; tail call

; Hand over hand: the steps' own motion, as far as the top
up:
    dec     poseTimer
    bne     done
    ldy     #STEP_DY
    clc
    lda     (stepPtr),y
    adc     runnerY
    sta     tempZP
    iny
    lda     (stepPtr),y
    adc     runnerY+1
    sta     temp2ZP
    ldx     ropeIndex
    Compare16 tempZP, {ropes+ROPE_MINY,x}
    bcs     :+
    inc     poseTimer           ; no more rope: stay like this
done:
    rts
:
    lda     tempZP
    sta     runnerY
    lda     temp2ZP
    sta     runnerY+1
    ldx     stepIndex
    inx
    cpx     moveSteps+MOVE_ROPEUP
    bcc     :+
    ldx     #0
:
    stx     stepIndex
    jmp     setPose             ; tail call

; Slide, knees clamped on the rope, as far as the end
down:
    lda     stepIndex
    lsr
    bcc     :+
    dec     stepIndex           ; the Reach before this Pull up
    jsr     setPose
:
    lda     runnerY
    sta     prevY
    clc
    adc     #ROPE_SLIDE
    sta     runnerY
    lda     runnerY+1
    sta     prevY+1
    adc     #0
    sta     runnerY+1
    jsr     findFloor
    bcs     onFloor
    ldx     ropeIndex
    Compare16 {ropes+ROPE_MAXY,x}, runnerY
    bcs     :+
    lda     prevY               ; no more rope: hang on at the end
    sta     runnerY
    lda     prevY+1
    sta     runnerY+1
    rts
:
    lda     soundTicks
    bne     :+
    ldx     #SND_ROPE
    jsr     playSound
:
    rts
onFloor:
    ldx     #MOVE_LAND
    jmp     changeMove          ; tail call
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

ropeIndex:      .byte   0               ; rope he's on
grabDelay:      .byte   0               ; game frames left before he can grab
grabReach:      .byte   0               ; tryGrab

;-----------------------------------------------------------------------------
; Ropes. He can climb until his feet are 25 to 32 rows below the top, and reach
; one from a floor up to 19 rows below the bottom
;-----------------------------------------------------------------------------

ropes:
    Rope    27,  22, 110        ; main floor, through the gap, to the high floors
    Rope    32, 113, 168        ; out of the pit
    .byte   0
