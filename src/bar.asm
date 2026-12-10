;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Bars: the lache
;
;   (in the air)    a bar his hands reach is caught, and he swings through
;   Button 0        let go: early (under the bar), on time (sweeping up) or
;                   late (at the top), each on its own fixed arc
;   Down            held in the air: don't catch lbars
;
; The swing is MOVE_LACHE: the steps' own motion keeps his hands on the bar.
; With no press he swings back and drops. A bar he has let go of can't be
; caught again until he lands, so a row of lbars is caught one after another
;-----------------------------------------------------------------------------

; A bar (the room's: loadRoom makes these from its row and column)
LBAR_ROW         = 0             ; 0 = end of the list
LBAR_COL         = 1
LBAR_X           = 2             ; 12.4: his hands (the middle pixel)
LBAR_Y           = 4             ; 12.4: the bar's row
LBAR_SIZE        = 6
MAX_LBARS        = 8             ; exportLevels.py checks

; Steps of MOVE_LACHE
LACHE_CATCH     = 0
LACHE_UNDER     = 1             ; early
LACHE_SWEEP     = 2             ; on time
LACHE_TOP       = 3             ; late; after this, swinging back

; Where he is with his hands on the bar at Catch (the pose's own offsets:
; testRunner checks them against poses.json and the editor)
CATCH_X         = 21            ; pixels from the root forward to his hands
CATCH_Y         = 25            ; rows from his hands down to the root
LBAR_REACH       = 8*16          ; 12.4: how far off he can be sideways
LBAR_NEAR        = 3*16          ; and up or down

.segment "CODE"

;-----------------------------------------------------------------------------
; drawLBars
;
; Draw them on page drawPage: a column's 7 pixels, with a cap under each end
;-----------------------------------------------------------------------------
.proc   drawLBars
    ldx     #0
barLoop:
    ldy     lbars+LBAR_ROW,x
    beq     done
    jsr     setRow
    lda     lbars+LBAR_COL,x
    ldy     #$7f
    jsr     drawPixels
    ldy     lbars+LBAR_ROW,x
    iny
    jsr     setRow
    lda     lbars+LBAR_COL,x
    ldy     #$41                ; the end pixels
    jsr     drawPixels
    txa
    clc
    adc     #LBAR_SIZE
    tax
    bne     barLoop             ; always
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; tryBar
;
; In the air: if his hands reach a bar (and down isn't held), catch it and
; return carry set
;-----------------------------------------------------------------------------
.proc   tryBar
    lda     inputState
    and     #INPUT_DOWN
    bne     no
    ldx     #0
barLoop:
    lda     lbars+LBAR_ROW,x
    beq     no
    cpx     lastBar
    beq     next
    jsr     catchPosition

    ; Sideways: where his hips go with his hands on it
    lda     runnerX
    sec
    sbc     hangX
    tay
    lda     runnerX+1
    sbc     hangX+1
    jsr     tryLedge::near
    bcs     next
    cmp     #LBAR_REACH
    bcs     next

    ; Up and down: near it, or went past it since the last game frame
    lda     runnerY
    sec
    sbc     hangY
    tay
    lda     runnerY+1
    sbc     hangY+1
    sta     temp2ZP             ; sign of where he is now
    jsr     tryLedge::near
    bcs     :+
    cmp     #LBAR_NEAR
    bcc     catch
:
    lda     prevY
    cmp     hangY
    lda     prevY+1
    sbc     hangY+1
    eor     temp2ZP
    bmi     catch               ; on the other side of it before
next:
    txa
    clc
    adc     #LBAR_SIZE
    tax
    bne     barLoop             ; always
no:
    clc
    rts

catch:
    stx     lastBar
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
    ldx     #MOVE_LACHE
    jsr     changeMove          ; (Catch plays the hand sound)
    sec
    rts
.endproc

; hangX, hangY = where he is (12.4) with his hands on bar X at Catch. Keeps X
.proc   catchPosition
    lda     lbars+LBAR_Y,x
    clc
    adc     #<(CATCH_Y*16)
    sta     hangY
    lda     lbars+LBAR_Y+1,x
    adc     #>(CATCH_Y*16)
    sta     hangY+1
    bit     facing
    bmi     left
    lda     lbars+LBAR_X,x
    sec
    sbc     #<(CATCH_X*16)
    sta     hangX
    lda     lbars+LBAR_X+1,x
    sbc     #>(CATCH_X*16)
    sta     hangX+1
    rts
left:
    lda     lbars+LBAR_X,x
    clc
    adc     #<(CATCH_X*16)
    sta     hangX
    lda     lbars+LBAR_X+1,x
    adc     #>(CATCH_X*16)
    sta     hangX+1
    rts
.endproc

;-----------------------------------------------------------------------------
; swing
;
; Every game frame in MOVE_LACHE: a jump press lets go, on the arc for the
; step he's at. Not at Catch (a press then waits for Under), and not once he's
; swinging back
;-----------------------------------------------------------------------------
.proc   swing
    lda     jumpBuffer
    beq     done
    ldx     stepIndex
    beq     done
    cpx     #LACHE_TOP+1
    bcs     done
    lda     #0
    sta     jumpBuffer
    lda     releaseUp-1,x
    sta     fallSpeed
    lda     releaseForward-1,x
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
    ldx     #SND_JUMP
    jsr     playSound
    ldx     #MOVE_LETGO
    jmp     changeMove          ; tail call
done:
    rts
.endproc

; 1/16 rows and pixels a game frame, for Under, Sweep and Top (the editor's
; reach preview has the same: testRunner checks)
releaseUp:      .byte   <-16, <-40, <-56
releaseForward: .byte   56, 64, 24

;-----------------------------------------------------------------------------
; dropOff
;
; The swing ended with no press: let go and drop
;-----------------------------------------------------------------------------
.proc   dropOff
    lda     #0
    sta     fallSpeed
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
    ldx     #MOVE_LETGO
    jmp     changeMove          ; tail call
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

lastBar:        .byte   $ff             ; offset of the bar let go of ($ff: none)
