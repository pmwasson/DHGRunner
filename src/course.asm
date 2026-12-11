;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The course (each room's): a floor plate that opens the exit and starts the timer, the time
; left as a bar across the top of the screen, and the exit
;
; Stepping on the plate always starts again from the beginning. If time runs
; out the exit slams shut, but he can carry on. Reaching it in time stops the
; timer, with a jingle. Neither the plate nor the exit is solid.
;
; They change while he might be in front of them, so a change is drawn in the
; saved scenery right away, and on each page (pageDirty) when it's next drawn
; on, between erasing him and drawing him again. He can't reach the bar, so
; that is only on the pages.
;-----------------------------------------------------------------------------

; The plate (2 columns), the exit (3 columns) and the time are the room's
; (plateRow, plateCol, exitRow, exitCol, timeFrames, barSpeed in room.asm).
; A room without a plate (the viewer's) has none of them
EXIT_HEIGHT     = 28            ; rows

BAR_COLUMNS     = 80            ; the whole width
BAR_ROWS        = 3             ; (drawn by barColumn)

; pageDirty bits
DIRTY_PLATE     = %00000001
DIRTY_EXIT      = %00000010
DIRTY_TITLE     = %00000100     ; the viewer's move name (game.asm)
DIRTY_CLEAR     = %00001000     ; clear the bottom line (line.asm), then
DIRTY_LINE      = %00010000     ; draw its next letter

TICK_ROW        = BAR_ROWS      ; the tick: 2 rows under the bar

.segment "CODE"

;-----------------------------------------------------------------------------
; resetCourse
;
; Timer stopped, no bar, exit shut
;-----------------------------------------------------------------------------
.proc   resetCourse
    lda     #0
    sta     timerOn
    sta     barCols
    sta     barPixels
    sta     plateDown
    sta     cheerPending
    jsr     changePlate
    jsr     setTick
    lda     #0
    jmp     setExit             ; tail call
.endproc

;-----------------------------------------------------------------------------
; loadCourse
;
; From loadRoom: where he has to be to be on the plate and in the exit
;-----------------------------------------------------------------------------
.proc   loadCourse
    lda     plateRow            ; on the plate: standing on its line, with
    jsr     feetRow             ; his hips over its 14 pixels
    sta     plateTop
    stx     plateTop+1
    lda     plateCol
    jsr     times112
    lda     t112
    sta     plateX
    lda     t112+1
    sta     plateX+1
    lda     exitRow             ; in the exit: on its floor, in its middle 15
    jsr     feetRow             ; pixels
    sta     exitTop
    stx     exitTop+1
    lda     exitCol
    jsr     times112
    lda     t112
    clc
    adc     #3*16
    sta     exitX
    lda     t112+1
    adc     #0
    sta     exitX+1
    rts

; A (low), X (high) = (row A - 1) * 16
feetRow:
    sec
    sbc     #1
    jsr     rowTo124
    tax
    lda     tempZP
    rts
.endproc

;-----------------------------------------------------------------------------
; updateCourse
;
; Every game frame while playing, after he has moved
;-----------------------------------------------------------------------------
.proc   updateCourse

    ; Plate
    lda     plateRow
    bne     :+
    rts                         ; not a course
:
    ldx     #0                  ; new plateDown
    lda     runnerY
    cmp     plateTop
    bne     :+
    lda     runnerY+1
    cmp     plateTop+1
    bne     :+
    lda     runnerX
    sec
    sbc     plateX
    tay
    lda     runnerX+1
    sbc     plateX+1
    bne     :+                  ; (14 pixels is 224, so the high byte is 0)
    cpy     #14*16
    bcs     :+
    bit     dropState
    bmi     :+
    ldx     #$80
:
    cpx     plateDown
    beq     plateDone
    stx     plateDown
    jsr     changePlate
    bit     plateDown
    bpl     plateDone

    ; Start
    lda     #BAR_COLUMNS
    sta     barCols
    lda     #0
    sta     barPixels
    sta     barFraction
    lda     timeFrames
    sta     timeLeft
    lda     timeFrames+1
    sta     timeLeft+1
    lda     #$80
    sta     timerOn
    jsr     setExit
    jsr     plateStarted        ; (play.asm)
    ldx     #SND_OPEN
    jmp     playImportant       ; tail call
plateDone:

    bit     timerOn
    bmi     :+
    rts
:
    ; Reached the exit? (It's always open while the timer is on)
    lda     runnerY
    cmp     exitTop
    bne     notThere
    lda     runnerY+1
    cmp     exitTop+1
    bne     notThere
    lda     runnerX
    sec
    sbc     exitX
    tay
    lda     runnerX+1
    sbc     exitX+1
    bne     notThere
    cpy     #15*16              ; the middle 15 pixels
    bcs     notThere
    lda     #0
    sta     timerOn
    lda     #$80                ; cheer when he can (player.asm)
    sta     cheerPending
    jsr     reachedExit         ; the time (play.asm)
    lda     #TUNE_WIN
    jmp     playTune            ; tail call
notThere:

    ; Count down: dum, dum, then the slam at 0
    lda     timeLeft
    bne     :+
    dec     timeLeft+1
:
    dec     timeLeft
    lda     timeLeft
    ora     timeLeft+1
    beq     timeUp
    lda     timeLeft+1
    bne     shorten
    ldx     #SND_DUM1
    lda     timeLeft
    cmp     #60                 ; 2 seconds left
    beq     :+
    ldx     #SND_DUM2
    cmp     #30
    bne     shorten
:
    jsr     playImportant

    ; Shorten the bar (it can reach 0 a moment early)
shorten:
    lda     barFraction
    sec
    sbc     barSpeed
    sta     barFraction
    lda     barPixels
    sbc     barSpeed+1
    bcs     :+
    adc     #7                  ; into the next column (barSpeed is < 7 pixels:
                                ; exportLevels.py checks)
    dec     barCols
    bpl     :+
    lda     #0
    sta     barCols
:
    sta     barPixels
    rts

timeUp:
    lda     #0
    sta     timerOn
    sta     barCols
    sta     barPixels
    jsr     setExit
    ldx     #SND_SLAM
    jmp     playImportant       ; tail call
.endproc

;-----------------------------------------------------------------------------
; setExit: A = $80 to open the exit, 0 to shut it
; changePlate: plateDown has changed
;-----------------------------------------------------------------------------
.proc   setExit
    cmp     exitOpen
    beq     done
    sta     exitOpen
    lda     #$80
    sta     toScene
    jsr     drawExit
    lda     #DIRTY_EXIT
    bne     markPages           ; always
done:
    rts
.endproc

.proc   changePlate
    lda     #$80
    sta     toScene
    jsr     drawPlate
    lda     #DIRTY_PLATE
    ; fall through
.endproc

.proc   markPages
    tax
    ora     pageDirty
    sta     pageDirty
    txa
    ora     pageDirty+1
    sta     pageDirty+1
    lda     #0
    sta     toScene
    rts
.endproc

;-----------------------------------------------------------------------------
; drawChanges
;
; Draw what has changed on page drawPage since it was last drawn on
;-----------------------------------------------------------------------------
.proc   drawChanges
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    lda     pageDirty,x
    beq     done
    tay
    lda     #0
    sta     pageDirty,x
    tya
    lsr                         ; DIRTY_PLATE
    pha
    bcc     :+
    jsr     drawPlate
:
    pla
    lsr                         ; DIRTY_EXIT
    pha
    bcc     :+
    jsr     drawExit
:
    pla
    lsr                         ; DIRTY_TITLE
    pha
    bcc     :+
    SkipFrameCheck
    jsr     redrawTitle
:
    pla
    lsr                         ; DIRTY_CLEAR
    pha
    bcc     :+
    SkipFrameCheck
    jsr     clearLineRow
:
    pla
    lsr                         ; DIRTY_LINE
    bcc     done
    SkipFrameCheck
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    jmp     drawLineLetter      ; tail call
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; setTick
;
; The tick under the time bar: where the bar ended when he set the room's best
; time (so while the bar is longer, he's ahead of it). Only on the pages, like
; the bar (drawTick, from drawBar). Keeps num (reachedExit's time)
;-----------------------------------------------------------------------------
.proc   setTick
    lda     num
    pha
    lda     num+1
    pha
    lda     #$ff                ; none
    sta     newTick
    lda     timeFrames
    ora     timeFrames+1
    jeq     got                 ; no timer
    ldx     roomIndex
    lda     bestLo,x
    sta     mulA
    and     bestHi,x
    cmp     #$ff
    beq     got                 ; no best time
    lda     bestHi,x
    sta     mulA+1

    lda     #0                  ; product = best * barSpeed (24 bits)
    sta     mulA+2
    sta     product
    sta     product+1
    sta     product+2
    lda     barSpeed
    sta     mulB
    lda     barSpeed+1
    sta     mulB+1
    ldx     #16
mulLoop:
    lsr     mulB+1
    ror     mulB
    bcc     :+
    lda     product
    clc
    adc     mulA
    sta     product
    lda     product+1
    adc     mulA+1
    sta     product+1
    lda     product+2
    adc     mulA+2
    sta     product+2
:
    asl     mulA
    rol     mulA+1
    rol     mulA+2
    dex
    bne     mulLoop

    lda     #<(BAR_COLUMNS*7-1) ; x = the bar's whole width - product / 256
    sec                         ; (one less, so a best of 0 is on the screen)
    sbc     product+1
    sta     num
    lda     #>(BAR_COLUMNS*7-1)
    sbc     product+2
    sta     num+1
    bcs     :+
    lda     #0                  ; (it can't run out before the best, but)
    sta     num
    sta     num+1
:
    lda     #7                  ; its column and pixel
    jsr     divide
    tax
    lda     spanFirst,x         ; 1 << pixel
    sta     newBits
    lda     num
    sta     newTick

got:
    lda     newTick
    sta     tickCol
    lda     newBits
    sta     tickBits
    pla
    sta     num+1
    pla
    sta     num
    rts
.endproc

;-----------------------------------------------------------------------------
; drawTick
;
; Bring the tick on page drawPage up to date (pageTick, pageBits: what's
; there). From drawBar
;-----------------------------------------------------------------------------
.proc   drawTick
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    stx     tickPage
    lda     pageTick,x
    cmp     tickCol
    bne     :+
    lda     pageBits,x
    cmp     tickBits
    beq     done                ; as it is
:
    lda     pageTick,x          ; the old one away
    cmp     #$ff
    beq     :+
    ldy     #0
    jsr     tickColumn
:
    ldx     tickPage
    lda     tickBits
    sta     pageBits,x
    lda     tickCol
    sta     pageTick,x
    cmp     #$ff
    beq     done
    ldy     tickBits
    jmp     tickColumn          ; tail call
done:
    rts
.endproc

; Store Y (pixels) in column A of the tick's rows on page drawPage
.proc   tickColumn
    sta     tickAt
    sty     tickPixels
    ldy     #TICK_ROW
    jsr     setRow
    lda     tickAt
    ldy     tickPixels
    jsr     drawPixels
    ldy     #TICK_ROW+1
    jsr     setRow
    lda     tickAt
    ldy     tickPixels
    jmp     drawPixels          ; tail call
.endproc

;-----------------------------------------------------------------------------
; drawExit
;
; A doorway: an outline, with a shutter (every other row) if it's shut. Only
; the shutter's rows unless exitAll has bit 7 set
;-----------------------------------------------------------------------------
.proc   drawExit
    lda     exitRow
    bne     :+
    rts                         ; none
:
    sec
    sbc     #EXIT_HEIGHT
    tay
    bit     exitAll
    bmi     solid               ; the top
    iny                         ; (which never changes)
rowLoop:
    tya
    lsr
    bcc     shutter
    bit     exitAll             ; an open row: never changes either
    bpl     next
    bmi     open                ; always
shutter:
    bit     exitOpen
    bmi     open
solid:
    ldx     #0
    beq     draw                ; always
open:
    ldx     #3
draw:
    sty     temp2ZP
    jsr     setRow
    lda     exitPixels,x
    tay
    lda     exitCol
    jsr     drawPixels
    lda     exitPixels+1,x
    tay
    lda     exitCol
    clc
    adc     #1
    jsr     drawPixels
    lda     exitPixels+2,x
    tay
    lda     exitCol
    clc
    adc     #2
    jsr     drawPixels
    ldy     temp2ZP
next:
    iny
    cpy     exitRow
    bne     rowLoop
    rts

exitPixels:
    .byte   $7f,$7f,$7f
    .byte   $01,$00,$40
.endproc

;-----------------------------------------------------------------------------
; drawPlate
;
; Two rows high, or one when he's on it
;-----------------------------------------------------------------------------
.proc   drawPlate
    lda     plateRow
    bne     :+
    rts                         ; none
:
    ldx     #$7f
    bit     plateDown
    bpl     :+
    ldx     #0
:
    ldy     plateRow
    dey
    dey
    jsr     drawRow
    ldx     #$7f
    ldy     plateRow
    dey
    ; fall through

; X = pixels, Y = row
drawRow:
    jsr     setRow
    txa
    tay
    lda     plateCol
    jsr     drawPixels
    txa
    tay
    lda     plateCol
    clc
    adc     #1
    jmp     drawPixels          ; tail call
.endproc

;-----------------------------------------------------------------------------
; drawBar
;
; Bring the bar on page drawPage up to date. pageBar is how many columns have
; anything in them there
;-----------------------------------------------------------------------------
.proc   drawBar
    ldx     #0
    lda     drawPage
    beq     :+
    inx
:
    stx     barPage

    ; Longer (it just started): fill in the full columns
    lda     pageBar,x
    tax
    beq     fillLoop
    dex                         ; this one might not be full
fillLoop:
    cpx     barCols
    bcs     filled
    lda     #$7f
    jsr     barColumn
    inx
    bne     fillLoop            ; always
filled:

    ; The column it ends in, then clear the rest
    ldx     barCols
    ldy     barPixels
    beq     clearLoop
    lda     barMask,y
    jsr     barColumn
    inx
clearLoop:
    stx     barEnd
:
    ldy     barPage
    txa
    cmp     pageBar,y
    bcs     cleared
    lda     #0
    jsr     barColumn
    inx
    bne     :-                  ; always
cleared:
    lda     barEnd
    sta     pageBar,y
    jmp     drawTick            ; tail call

barMask:
    .byte   $00,$01,$03,$07,$0f,$1f,$3f
.endproc

; Store A (pixels) in column X of the bar. Keeps X
.proc   barColumn
    pha
    txa
    lsr                         ; even columns are in aux
    tay
    pla
    bcs     :+
    sta     RAMWRTON
:
    pha
    lda     drawPage
    bne     page2
    pla
    sta     $2000,y
    sta     $2400,y
    sta     $2800,y
    sta     RAMWRTOFF
    rts
page2:
    pla
    sta     $4000,y
    sta     $4400,y
    sta     $4800,y
    sta     RAMWRTOFF
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

timerOn:        .byte   0               ; bit 7
exitOpen:       .byte   0               ; bit 7
plateDown:      .byte   0               ; bit 7: he's on it
barCols:        .byte   0               ; time left: full columns,
barPixels:      .byte   0               ; pixels in the next one (0..6)
barFraction:    .byte   0               ; and 1/256 pixels
timeLeft:       .word   0               ; game frames
pageDirty:      .byte   0,0             ; DIRTY_*
plateTop:       .word   0               ; loadCourse: 12.4
plateX:         .word   0
exitTop:        .word   0
exitX:          .word   0
exitAll:        .byte   0               ; bit 7: drawExit draws all of it,
                                        ; clear: only the rows that change
pageBar:        .byte   0,0             ; columns lit on each page
barPage:        .byte   0               ; drawBar
barEnd:         .byte   0
tickCol:        .byte   $ff             ; the tick's column ($FF: none),
tickBits:       .byte   0               ; and its pixel
pageTick:       .byte   $ff,$ff         ; the column it's in on each page,
pageBits:       .byte   0,0             ; and its pixel
newTick:        .byte   0               ; setTick
newBits:        .byte   0
tickPage:       .byte   0               ; drawTick
tickAt:         .byte   0               ; tickColumn
tickPixels:     .byte   0
mulA:           .byte   0,0,0
mulB:           .word   0
product:        .byte   0,0,0
