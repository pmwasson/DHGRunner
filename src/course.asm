;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The course (the first level): a floor plate that opens the exit and starts the timer, the time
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

COURSE_TIME     = 30            ; seconds

PLATE_ROW       = 184           ; row of the line it's on
PLATE_COL       = 18            ; first of 2 columns
EXIT_ROW        = 62
EXIT_COL        = 8             ; first of 3 columns
EXIT_HEIGHT     = 28            ; rows

BAR_COLUMNS     = 80            ; the whole width
BAR_ROWS        = 3             ; (drawn by barColumn)
TIME_FRAMES     = COURSE_TIME*30

; Pixels (1/256) the bar loses each game frame
BAR_SPEED       = BAR_COLUMNS*7*256/(COURSE_TIME*30)

; pageDirty bits
DIRTY_PLATE     = %00000001
DIRTY_EXIT      = %00000010
DIRTY_TITLE     = %00000100     ; the viewer's move name (game.asm)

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
    jsr     changePlate
    lda     #0
    jmp     setExit             ; tail call
.endproc

;-----------------------------------------------------------------------------
; updateCourse
;
; Every game frame while playing, after he has moved
;-----------------------------------------------------------------------------
.proc   updateCourse

    ; Plate
    ldx     #0                  ; new plateDown
    lda     runnerY
    cmp     #<((PLATE_ROW-1)*16)
    bne     :+
    lda     runnerY+1
    cmp     #>((PLATE_ROW-1)*16)
    bne     :+
    lda     runnerX
    sec
    sbc     #<(PLATE_COL*7*16)
    tay
    lda     runnerX+1
    sbc     #>(PLATE_COL*7*16)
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
    lda     #<TIME_FRAMES
    sta     timeLeft
    lda     #>TIME_FRAMES
    sta     timeLeft+1
    lda     #$80
    sta     timerOn
    jsr     setExit
    ldx     #SND_OPEN
    jmp     playImportant       ; tail call
plateDone:

    bit     timerOn
    bmi     :+
    rts
:
    ; Reached the exit? (It's always open while the timer is on)
    lda     runnerY
    cmp     #<((EXIT_ROW-1)*16)
    bne     notThere
    lda     runnerY+1
    cmp     #>((EXIT_ROW-1)*16)
    bne     notThere
    lda     runnerX
    sec
    sbc     #<((EXIT_COL*7+3)*16)
    tay
    lda     runnerX+1
    sbc     #>((EXIT_COL*7+3)*16)
    bne     notThere
    cpy     #15*16              ; the middle 15 pixels
    bcs     notThere
    lda     #0
    sta     timerOn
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
    sbc     #<BAR_SPEED
    sta     barFraction
    lda     barPixels
    sbc     #>BAR_SPEED
    bcs     :+
    adc     #7                  ; into the next column (BAR_SPEED is < 7 pixels)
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
.assert BAR_SPEED < 7*256, error, "updateCourse can only lose one column at a time"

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
    bcc     done
    jmp     redrawTitle         ; tail call
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawExit
;
; A doorway: an outline, with a shutter (every other row) if it's shut. Only
; the shutter's rows unless exitAll has bit 7 set
;-----------------------------------------------------------------------------
.proc   drawExit
    ldy     #EXIT_ROW-EXIT_HEIGHT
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
    lda     #EXIT_COL
    jsr     drawPixels
    lda     exitPixels+1,x
    tay
    lda     #EXIT_COL+1
    jsr     drawPixels
    lda     exitPixels+2,x
    tay
    lda     #EXIT_COL+2
    jsr     drawPixels
    ldy     temp2ZP
next:
    iny
    cpy     #EXIT_ROW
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
    ldx     #$7f
    bit     plateDown
    bpl     :+
    ldx     #0
:
    ldy     #PLATE_ROW-2
    jsr     plateRow
    ldx     #$7f
    ldy     #PLATE_ROW-1
    ; fall through

; X = pixels, Y = row
plateRow:
    jsr     setRow
    txa
    tay
    lda     #PLATE_COL
    jsr     drawPixels
    txa
    tay
    lda     #PLATE_COL+1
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
    rts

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
exitAll:        .byte   0               ; bit 7: drawExit draws all of it,
                                        ; clear: only the rows that change
pageBar:        .byte   0,0             ; columns lit on each page
barPage:        .byte   0               ; drawBar
barEnd:         .byte   0
