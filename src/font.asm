;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Line-drawn font for titles, menus and the controls screen (glyphs from
; tools/font.py, in fontData.asm)
;
; Text goes in cells of 28 pixels by 24 rows (20 x 8 on the screen), or at
; double size 56 by 48 (10 x 4). Strings are ASCII (A-Z, 0-9, space and
; . : ! ?), ending with 0. ^ _ < > are the up, down, left and right arrows,
; and [ ] are joystick buttons 0 and 1. textStyle can combine:
;
;   FONT_DOUBLE     double size: every coordinate shifted left once more
;   FONT_THIN       a pen 1 pixel by 1 row instead of 2 by 1 (4 by 2 doubled)
;   FONT_DOTS       every other pixel along each line
;
; FONT_THIN | FONT_DOTS is the one for things that can't be chosen.
;
; It's for screens that don't move, so it's small rather than fast. Cycles
; a character (measured): normal 15,300, thin 15,000, dotted 12,100, thin
; dotted 11,900; double 41,400, 26,800 thin, 20,800 thin dotted. So a line of
; 20 takes about 0.3 s: draw on the page that isn't showing and flip to it.
; It draws on page drawPage, ORing onto what's there: clearText first to
; change some text
;-----------------------------------------------------------------------------

FONT_DOUBLE     = %10000000
FONT_THIN       = %01000000
FONT_DOTS       = %00100000

FONT_X          = 3             ; pixels from the left of a cell to the glyph
FONT_Y          = 4             ; rows from its top (both doubled, plus 1)
FONT_END        = $FF           ; glyph data: the end
FONT_LIFT       = $0F           ; a new polyline starts with the next point

; DrawText string, col, row, style
.macro  DrawText string, col, row, style
    lda     #col
    sta     textCol
    lda     #row
    sta     textRow
    lda     #style
    sta     textStyle
    lda     #<string
    ldx     #>string
    jsr     drawText
.endmacro

.segment "CODE"

;-----------------------------------------------------------------------------
; drawText
;
; Draw the string at A (low), X (high) from cell textCol, textRow, in
; textStyle. Leaves textCol after the last character
;-----------------------------------------------------------------------------
.proc   drawText
    sta     textPtr
    stx     textPtr+1
    ldy     #0
loop:
    lda     (textPtr),y
    beq     done
    sty     textIndex
    jsr     drawChar
    inc     textCol
    ldy     textIndex
    iny
    bne     loop                ; (at most 255 characters)
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawChar
;
; Draw character A in cell textCol, textRow, in textStyle
;-----------------------------------------------------------------------------
.proc   drawChar
    cmp     #FONT_FIRST
    jcc     none
    cmp     #FONT_LAST+1
    jcs     none
    pha
    ldx     #0                  ; the pen: spanFirst/Spill entry and rows
    ldy     #1
    bit     textStyle
    bvs     :+                  ; thin: 1 pixel by 1 row
    ldx     #7                  ; 2 by 1
    bit     textStyle
    bpl     :+
    ldx     #14                 ; 4 by 2
    iny
:
    stx     penBase
    sty     penRows
    pla
    tax
    lda     fontLo-FONT_FIRST,x
    sta     glyphPtr
    lda     fontHi-FONT_FIRST,x
    sta     glyphPtr+1

    ; The cell: x = col * 28 (or 56) + FONT_X (or 7), y = row * 24 (or 48) +
    ; FONT_Y (or 9)
    lda     textCol
    asl
    asl
    asl
    sec
    sbc     textCol             ; * 7
    sta     cellX
    lda     #0
    sta     cellX+1
    ldx     #2                  ; * 4
    bit     textStyle
    bpl     :+
    inx                         ; or * 8
:
    asl     cellX
    rol     cellX+1
    dex
    bne     :-
    lda     textRow
    asl
    adc     textRow             ; * 3 (carry is clear)
    asl
    asl
    asl                         ; * 24
    ldx     #FONT_Y
    bit     textStyle
    bpl     :+
    asl                         ; * 48
    ldx     #FONT_Y*2+1
:
    stx     tempZP
    clc
    adc     tempZP
    sta     cellY
    lda     #FONT_X
    bit     textStyle
    bpl     :+
    lda     #FONT_X*2+1
:
    clc
    adc     cellX
    sta     cellX
    bcc     :+
    inc     cellX+1
:

    ; The points: each one after the first of a polyline ends a line
    lda     #$80
    sta     penUp
    ldy     #0
pointLoop:
    lda     (glyphPtr),y
    iny
    cmp     #FONT_END
    beq     none
    cmp     #FONT_LIFT
    bne     point
    lda     #$80
    sta     penUp
    bne     pointLoop           ; always
point:
    sty     glyphIndex
    pha
    and     #$0f                ; x: 2 pixels a unit (4 doubled)
    asl
    bit     textStyle
    bpl     :+
    asl
:
    clc
    adc     cellX
    sta     toX
    lda     #0
    adc     cellX+1
    sta     toX+1
    pla
    lsr                         ; y: 1 row a unit (2 doubled)
    lsr
    lsr
    lsr
    bit     textStyle
    bpl     :+
    asl
:
    clc
    adc     cellY
    sta     toY
    bit     penUp
    bmi     :+
    jsr     fontLine
:
    lda     #0
    sta     penUp
    lda     toX
    sta     fromX
    lda     toX+1
    sta     fromX+1
    lda     toY
    sta     fromY
    ldy     glyphIndex
    jmp     pointLoop
none:
    rts
.endproc

;-----------------------------------------------------------------------------
; fontLine
;
; Draw a line from fromX, fromY to toX, toY with the pen in textStyle. The
; same steps as line() in font.py: the error is kept for both axes, and a
; step can move along either or both. Everything fits in signed bytes: the
; longest line is 40 pixels across and 30 rows down
;-----------------------------------------------------------------------------
.proc   fontLine
    ; Across: dx = |toX - fromX|, and which way
    lda     toX
    sec
    sbc     fromX
    tay
    lda     toX+1
    sbc     fromX+1             ; (the high byte only gives the sign)
    tya
    ldx     #0                  ; right
    bcs     :+
    eor     #$ff
    adc     #1                  ; (carry is clear)
    ldx     #$80                ; left
:
    sta     fontDX
    stx     fontLeft

    ; Down: dy = -|toY - fromY|, and which way
    lda     toY
    sec
    sbc     fromY
    ldx     #1
    bcs     :+
    eor     #$ff
    adc     #1
    ldx     #$ff
:
    stx     fontSY
    sta     fontCount           ; |dy|
    eor     #$ff
    clc
    adc     #1
    sta     fontDY              ; -|dy|

    ; Pixels: the longer of the two, + 1
    lda     fontDX
    cmp     fontCount
    bcc     :+
    sta     fontCount
:
    inc     fontCount
    lda     fontDX
    clc
    adc     fontDY
    sta     fontErr
    lda     #0
    sta     fontPhase
    lda     #$ff
    sta     ptrRow              ; screenPtr isn't set yet

    lda     fromX
    ldx     fromX+1
    jsr     fontSetX
    lda     fromY
    sta     fontRow

loop:
    lda     textStyle
    and     #FONT_DOTS
    beq     :+
    lda     fontPhase
    lsr
    bcs     skip
:
    jsr     fontPen
skip:
    inc     fontPhase
    dec     fontCount
    beq     done

    lda     fontErr
    asl                         ; e2 = 2 * err
    sta     tempZP
    sec                         ; e2 >= dy: step across
    sbc     fontDY
    bvc     :+
    eor     #$80
:
    bmi     notAcross
    lda     fontErr
    clc
    adc     fontDY
    sta     fontErr
    bit     fontLeft
    bmi     left
    inc     fontPix             ; right
    lda     fontPix
    cmp     #7
    bcc     notAcross
    lda     #0
    sta     fontPix
    lda     fontBank
    eor     #$80
    sta     fontBank
    bpl     notAcross           ; aux to the same byte in main
    inc     fontByte            ; main to the next byte in aux
    bne     notAcross           ; always
left:
    dec     fontPix
    bpl     notAcross
    lda     #6
    sta     fontPix
    lda     fontBank
    eor     #$80
    sta     fontBank
    bmi     notAcross           ; main to the same byte in aux
    dec     fontByte            ; aux to the byte before in main
notAcross:
    lda     fontDX              ; e2 <= dx: step down (or up)
    sec
    sbc     tempZP
    bvc     :+
    eor     #$80
:
    bmi     loop
    lda     fontErr
    clc
    adc     fontDX
    sta     fontErr
    lda     fontRow
    clc
    adc     fontSY
    sta     fontRow
    jmp     loop
done:
    rts
.endproc

; Set fontByte, fontPix and fontBank for pixel A (low), X (high): column =
; x / 7, even columns in aux
.proc   fontSetX
    sta     tempZP
    stx     temp2ZP
    ldx     #0                  ; column
eights:
    lda     tempZP              ; 8 columns (56 pixels) at a time
    sec
    sbc     #56
    tay
    lda     temp2ZP
    sbc     #0
    bcc     ones
    sta     temp2ZP
    sty     tempZP
    txa
    adc     #8-1                ; (carry is set)
    tax
    bne     eights              ; always
ones:
    lda     tempZP              ; then one (under 56 now)
:
    cmp     #7
    bcc     :+
    sbc     #7
    inx
    bne     :-                  ; always
:
    sta     fontPix
    txa
    lsr
    sta     fontByte
    lda     #0
    bcs     :+                  ; odd: main
    lda     #$80
:
    sta     fontBank
    rts
.endproc

;-----------------------------------------------------------------------------
; fontPen
;
; Put the pen down at fontByte, fontPix, fontBank, fontRow: penRows rows of
; the mask for pixel fontPix in spanFirst, and what runs over into the next
; byte (in the other bank) in spanSpill
;-----------------------------------------------------------------------------
.proc   fontPen
    lda     penBase
    clc
    adc     fontPix
    sta     penIndex
    lda     fontRow
    sta     penRow
    lda     penRows
    sta     penCount
rowLoop:
    ldy     penRow
    cpy     ptrRow
    beq     :+
    sty     ptrRow
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
:
    ldy     fontByte
    ldx     penIndex
    bit     fontBank
    bmi     aux
    lda     spanFirst,x         ; in main
    ora     (screenPtr),y
    sta     (screenPtr),y
    lda     spanSpill,x
    beq     next
    iny                         ; the next byte, in aux
    lda     #$80
    sta     plotBank
    lda     spanSpill,x
    jsr     plotPixel
    jmp     next
aux:
    lda     #$80
    sta     plotBank
    lda     spanFirst,x
    jsr     plotPixel
    lda     spanSpill,x
    beq     next
    ora     (screenPtr),y       ; the same byte, in main
    sta     (screenPtr),y
next:
    inc     penRow
    dec     penCount
    bne     rowLoop
    rts
.endproc

; A pen 1, 2 or 4 pixels wide starting at pixel 0..6 of a byte: the part in
; that byte, then the part in the next one
spanFirst:
    .byte   $01,$02,$04,$08,$10,$20,$40,$03,$06,$0C,$18,$30,$60,$40,$0F,$1E,$3C,$78,$70,$60,$40
spanSpill:
    .byte   $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$01,$00,$00,$00,$00,$01,$03,$07

;-----------------------------------------------------------------------------
; clearText
;
; Clear A cells from textCol, textRow (at textStyle's size) on page drawPage.
; Cells are a whole number of bytes (4 or 8 columns of 7 pixels), so this just
; stores zeros
;-----------------------------------------------------------------------------
.proc   clearText
    ldx     #1                  ; bytes per cell in each bank: 2 or 4
    bit     textStyle
    bpl     :+
    inx
:
    stx     tempZP              ; (shift count)
    asl                         ; count * 2
    pha
    lda     textCol
    asl
    ldx     tempZP
    cpx     #2
    bne     :+
    asl                         ; double: col * 4, count * 4
    tay
    pla
    asl
    pha
    tya
:
    sta     clearFirst
    pla
    clc
    adc     clearFirst
    sta     clearEnd

    lda     textRow             ; rows: row * 24 (or 48), 24 (or 48) of them
    asl
    adc     textRow
    asl
    asl
    asl
    ldx     #24
    bit     textStyle
    bpl     :+
    asl
    ldx     #48
:
    sta     fontRow
    stx     penRows
rowLoop:
    ldy     fontRow
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
    lda     #0
    sta     RAMWRTON
    jsr     clear               ; aux
    sta     RAMWRTOFF
    jsr     clear               ; main
    inc     fontRow
    dec     penRows
    bne     rowLoop
    rts

clear:
    ldy     clearFirst
:
    sta     (screenPtr),y
    iny
    cpy     clearEnd
    bne     :-
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

textCol:        .byte   0               ; cell to draw in
textRow:        .byte   0
textStyle:      .byte   0               ; FONT_*
textIndex:      .byte   0               ; drawText
glyphIndex:     .byte   0               ; drawChar
penUp:          .byte   0               ; bit 7: the next point starts a polyline
cellX:          .word   0               ; top left of the glyph
cellY:          .byte   0
fromX:          .word   0               ; fontLine
fromY:          .byte   0
toX:            .word   0
toY:            .byte   0
fontDX:         .byte   0               ; |dx|
fontDY:         .byte   0               ; -|dy|
fontLeft:       .byte   0               ; bit 7: x goes down
fontSY:         .byte   0               ; +1 or -1
fontErr:        .byte   0               ; signed
fontCount:      .byte   0               ; pixels left
fontPhase:      .byte   0               ; for FONT_DOTS
fontRow:        .byte   0               ; pen position
fontByte:       .byte   0
fontPix:        .byte   0               ; 0..6 in fontByte
fontBank:       .byte   0               ; bit 7: fontByte is in aux
penBase:        .byte   0               ; fontPen: 0, 7 or 14 for the pen
penRows:        .byte   0               ; its rows (also clearText)
penIndex:       .byte   0
penRow:         .byte   0
penCount:       .byte   0
ptrRow:         .byte   0               ; the row screenPtr is set for
clearFirst:     .byte   0               ; clearText
clearEnd:       .byte   0
