;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The bottom line of text: the font's bottom row of cells, which game rooms
; leave free (nothing in them below row LINE_ROW: exportLevels.py checks). The
; title's PRESS [ TO START, a course room's number and name, and PRESS ESC TO
; END in practice.
;
; A line types itself out, centered, a letter every LINE_RATE game frames with
; a click (not for spaces). Letters are slow to draw, so each page catches up
; one a game frame (DIRTY_LINE). He never gets down there, so they're only on
; the pages, not in the saved scenery: setUpScene starts the pages again.
;-----------------------------------------------------------------------------

LINE_RATE       = 4             ; game frames a letter
LINE_CELL_ROW   = 7             ; the bottom row of cells
LINE_TOP        = 170           ; clearLineRow: from here down (a floor can be
                                ; on 168, and the glyphs start on 172)
LINE_MAX        = 20            ; cells across

.segment "CODE"

;-----------------------------------------------------------------------------
; startLine
;
; Type out the string at A (low), X (high), centered. Anything already there
; is cleared first. beginLine: the same for the Y letters already in lineBuffer
;-----------------------------------------------------------------------------
.proc   startLine
    sta     textPtr
    stx     textPtr+1
    ldy     #0
:
    lda     (textPtr),y
    sta     lineBuffer,y
    beq     :+
    iny
    bne     :-                  ; always
:
    ; fall through
.endproc

.proc   beginLine
    sty     lineLength
    lda     #LINE_MAX
    sec
    sbc     lineLength
    lsr
    sta     lineCol
    lda     #0
    sta     lineShown
    lda     #LINE_RATE
    sta     lineTick
    jmp     clearPages          ; tail call
.endproc

;-----------------------------------------------------------------------------
; clearLine
;
; No line, and clear any letters on the pages
;-----------------------------------------------------------------------------
.proc   clearLine
    lda     #0
    sta     lineLength
    sta     lineShown
    ; fall through
.endproc

; Clear any letters on the pages
.proc   clearPages
    ldx     #1
loop:
    lda     pageLine,x          ; letters on this page: clear them
    beq     :+
    lda     pageDirty,x
    ora     #DIRTY_CLEAR
    sta     pageDirty,x
    lda     #0
    sta     pageLine,x
:
    dex
    bpl     loop
    rts
.endproc

;-----------------------------------------------------------------------------
; resetLine
;
; No line, for a new scene (setUpScene clears the pages anyway)
;-----------------------------------------------------------------------------
.proc   resetLine
    lda     #0
    sta     lineLength
    sta     lineShown
    sta     pageLine
    sta     pageLine+1
    rts
.endproc

;-----------------------------------------------------------------------------
; newPages
;
; From setUpScene: the pages are blank, so draw the letters typed so far again
;-----------------------------------------------------------------------------
.proc   newPages
    lda     #0
    sta     pageLine
    sta     pageLine+1
    lda     lineShown
    beq     :+
    lda     #DIRTY_LINE
    jmp     markPages           ; tail call
:
    rts
.endproc

;-----------------------------------------------------------------------------
; lineFrame
;
; Every game frame: the next letter when it's time
;-----------------------------------------------------------------------------
.proc   lineFrame
    lda     lineShown
    cmp     lineLength
    bcs     done
    dec     lineTick
    bne     done
    lda     #LINE_RATE
    sta     lineTick
    inc     lineShown
    ldx     lineShown           ; a click for each letter (not the spaces)
    lda     lineBuffer-1,x
    cmp     #' '
    beq     :+
    ldx     #SND_STEP
    jsr     playSound
:
    lda     #DIRTY_LINE
    jmp     markPages           ; tail call
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawLineLetter
;
; From drawChanges: the next letter on page drawPage (X = 0 for page 1, 1 for
; page 2). One a game frame: marks the page again if it has more to catch up
;-----------------------------------------------------------------------------
.proc   drawLineLetter
    lda     pageLine,x
    cmp     lineShown
    bcs     done
    inc     pageLine,x
    stx     linePage
    tay
    clc
    adc     lineCol
    sta     textCol
    lda     #LINE_CELL_ROW
    sta     textRow
    lda     #0
    sta     textStyle
    lda     lineBuffer,y
    jsr     drawChar
    ldx     linePage
    lda     pageLine,x
    cmp     lineShown
    bcs     done
    lda     pageDirty,x         ; more to come on this page
    ora     #DIRTY_LINE
    sta     pageDirty,x
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; clearLineRow
;
; From drawChanges: clear the line's rows on page drawPage, all the way across
;-----------------------------------------------------------------------------
.proc   clearLineRow
    lda     #0
    sta     clearFirst
    lda     #40
    sta     clearEnd
    lda     #LINE_TOP
    sta     fontRow
    lda     #192-LINE_TOP
    sta     penRows
    jmp     clearText::rowLoop  ; tail call
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

lineBuffer:     .res    LINE_MAX+1      ; the line (0 at the end)
lineLength:     .byte   0               ; letters in it (0: none)
lineShown:      .byte   0               ; letters typed so far
lineCol:        .byte   0               ; the cell it starts in
lineTick:       .byte   0               ; game frames to the next letter
pageLine:       .byte   0,0             ; letters drawn on each page
linePage:       .byte   0
