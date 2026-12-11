;-----------------------------------------------------------------------------
; Wall kick (tic-tac)
;
; In the air, moving into the side of a wall (fall stops him there: noteWall),
; a fresh press of jump plants a foot on it and kicks him back the other way.
; The press counts from KICK_EARLY game frames before he touches the wall to
; KICK_LATE after. The side has to reach KICK_SIDE above his feet (so not
; boxes: low walls are for the mantle or landing on). One kick until he lands
; or catches something (kickUsed), so he can't climb between two walls.
;
; Plant (one tick) holds him still with his foot on the wall. At Push he
; launches, still facing the wall (its pose is already turned away), so he
; moves backward (airSpeed is negative) until the move ends: then facing flips
; and the running jump's Leg cycle carries on, as from running off an edge
;-----------------------------------------------------------------------------

KICK_UP         = 36            ; 1/16 rows a game frame: he rises 9 rows
KICK_AWAY       = 32            ; 1/16 pixels a game frame: the run's speed
KICK_EARLY      = 4             ; game frames a press before the wall counts
KICK_LATE       = 6             ; game frames after touching it a press counts
KICK_SIDE       = 8*16          ; 12.4: the side above his feet it needs
KICK_BACK       = KICK_FOOT_X+1-BOX_MARGIN      ; pixels: from where the wall
                                ; stopped him to his hips with the foot on it

;-----------------------------------------------------------------------------
; noteWall
;
; From fall: he just ran into the side of wall X (limitBoxes) with his feet at
; prevY. Start the window for a kick if it can be kicked off. Keeps A
;-----------------------------------------------------------------------------
.proc   noteWall
    pha
    bit     kickUsed
    bmi     done
    lda     moveIndex
    cmp     #MOVE_KICK
    beq     done
    ; The side above his feet: prevY - top >= KICK_SIDE
    lda     prevY
    sec
    sbc     floorTopLo,x
    sta     tempZP
    lda     prevY+1
    sbc     floorTopHi,x
    bcc     done                ; (above it: can't be)
    bne     :+                  ; 16 rows or more
    lda     tempZP
    cmp     #KICK_SIDE
    bcc     done
:
    lda     #KICK_LATE
    sta     wallTouch
done:
    pla
    rts
.endproc

;-----------------------------------------------------------------------------
; tryKick
;
; From chooseMove, in the air: kick off the wall he touched if jump was just
; pressed. Carry set if he did
;-----------------------------------------------------------------------------
.proc   tryKick
    lda     wallTouch
    beq     no
    dec     wallTouch
    lda     jumpBuffer
    cmp     #JUMP_BUFFER-KICK_EARLY-1
    bcc     no                  ; not pressed lately
    lda     #0
    sta     jumpBuffer
    sta     wallTouch
    sta     fallSpeed
    sta     airSpeed
    sta     dropState           ; DROP_NONE: on the wall
    lda     #$80
    sta     kickUsed
    ; Back from the wall so the Plant's foot is on it
    bit     facing
    bmi     left
    lda     runnerX
    sec
    sbc     #<(KICK_BACK*16)
    sta     runnerX
    lda     runnerX+1
    sbc     #>(KICK_BACK*16)
    sta     runnerX+1
    jmp     plant
left:
    lda     runnerX
    clc
    adc     #<(KICK_BACK*16)
    sta     runnerX
    lda     runnerX+1
    adc     #>(KICK_BACK*16)
    sta     runnerX+1
plant:
    ldx     #MOVE_KICK
    jsr     changeMove
    sec
    rts
no:
    clc
    rts
.endproc

;-----------------------------------------------------------------------------
; moveKick
;
; Every game frame: at Push, launch him (backward: he still faces the wall)
;-----------------------------------------------------------------------------
.proc   moveKick
    lda     moveIndex
    cmp     #MOVE_KICK
    bne     done
    lda     stepIndex
    beq     done                ; Plant: holding still
    bit     dropState
    bmi     done                ; already flying
    lda     #<-KICK_UP
    sta     fallSpeed
    lda     #<-KICK_AWAY
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; kicked
;
; From moveEnded: the Push is over. Turn round and fly on forward, as after
; running off an edge
;-----------------------------------------------------------------------------
.proc   kicked
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    lda     #KICK_AWAY
    sta     airSpeed
    ldx     #MOVE_RJUMP
    lda     #RUNOFF_STEP
    jmp     joinMove            ; tail call
.endproc

;-----------------------------------------------------------------------------
; kickReset
;
; Every game frame he isn't in the air: on the floor, or holding a rope,
; ledge or bar, he can kick again
;-----------------------------------------------------------------------------
.proc   kickReset
    lda     moveIndex
    cmp     #MOVE_KICK
    beq     done                ; on the wall: that's the kick
    lda     #0
    sta     kickUsed
    sta     wallTouch
done:
    rts
.endproc

wallTouch:      .byte   0       ; game frames left to kick off the wall touched
kickUsed:       .byte   0       ; bit 7: kicked since he last landed or caught on
