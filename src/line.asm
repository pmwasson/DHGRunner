;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The bottom line of text: the font's bottom row of cells, which game rooms
; leave free (nothing in them below row LINE_ROW: exportLevels.py checks). The
; title's PRESS [ TO START, a course room's number and name, and PRESS ESC TO
; END in practice. A room's own text (the tutorial's) can be two lines: the
; room then leaves the row of cells above free too.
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
LINES_TOP       = LINE_TOP-24   ; the same for two lines
LINE_MAX        = 20            ; cells across

.segment "CODE"

;-----------------------------------------------------------------------------
; startLine
;
; Type out the string at A (low), X (high), centered. Anything already there
; is cleared first. startLines: one or two lines, each ending with 0, then a
; 0 (a room's text, from exportLevels.py)
;-----------------------------------------------------------------------------
.proc   startLines
    ldy     #0
start:
    sty     oneLine
    sta     textPtr
    stx     textPtr+1
    ldy     #0
    jsr     copy
    sty     firstLength
    bit     oneLine
    bmi     :+
    jsr     nextPtr             ; past the 0
    jsr     copy                ; the second line, if any
:
    sty     lineLength

    ldx     #LINE_CELL_ROW      ; where each line starts
    lda     firstLength
    cmp     lineLength
    beq     :+
    dex                         ; two lines: the first one row of cells up
    lda     #LINES_TOP          ; (and clear from there until a new room)
    sta     clearTop
:
    stx     firstRow
    lda     firstLength
    jsr     centered
    sta     firstCol
    lda     lineLength
    sec
    sbc     firstLength
    jsr     centered
    sta     secondCol

    lda     #0
    sta     lineShown
    lda     #LINE_RATE
    sta     lineTick
    jmp     clearPages          ; tail call

; Add the line at textPtr to lineBuffer at Y
copy:
    sty     tempZP
:
    ldy     #0
    lda     (textPtr),y
    beq     copied
    ldy     tempZP
    sta     lineBuffer,y
    inc     tempZP
    jsr     nextPtr
    jmp     :-
copied:
    ldy     tempZP
    rts

nextPtr:
    inc     textPtr
    bne     :+
    inc     textPtr+1
:
    rts

; The cell to start A letters in, centered
centered:
    sta     tempZP
    lda     #LINE_MAX
    sec
    sbc     tempZP
    lsr
    rts
.endproc

.proc   startLine
    ldy     #$80                ; one line
    jmp     startLines::start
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
    lda     #LINE_TOP
    sta     clearTop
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
    cmp     firstLength
    bcs     second
    adc     firstCol            ; (carry clear)
    sta     textCol
    lda     firstRow
    bne     got                 ; always
second:
    sbc     firstLength         ; (carry set)
    clc
    adc     secondCol
    sta     textCol
    lda     #LINE_CELL_ROW
got:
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
; (from clearTop: two lines' rows if the room has shown two)
;-----------------------------------------------------------------------------
.proc   clearLineRow
    lda     #0
    sta     clearFirst
    lda     #40
    sta     clearEnd
    lda     clearTop
    sta     fontRow
    lda     #192
    sec
    sbc     clearTop
    sta     penRows
    jmp     clearText::rowLoop  ; tail call
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

lineBuffer:     .res    LINE_MAX*2      ; the line, or both
lineLength:     .byte   0               ; letters in it (0: none)
lineShown:      .byte   0               ; letters typed so far
firstLength:    .byte   0               ; letters in the first line (all of
                                        ; them if there's one)
firstCol:       .byte   0               ; the cell it starts in,
firstRow:       .byte   0               ; and its row of cells
secondCol:      .byte   0               ; the second line's (on the bottom)
clearTop:       .byte   LINE_TOP        ; clearLineRow
oneLine:        .byte   0               ; startLine
lineTick:       .byte   0               ; game frames to the next letter
pageLine:       .byte   0,0             ; letters drawn on each page
linePage:       .byte   0
