;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Drawing code that exists in both main and aux memory
;
; Each routine does its work in main, switches banks and does the same work
; again: execution carries on in the aux copy at the same address. The code
; is identical in both banks; only the tables at the end (BankTables) differ.
;
; Screen x is kept as a byte column (Y = x / 14) and a pixel in the 14 pixel
; aux + main pair (X = x mod 14). bankMask,x is 0 for the 7 pixels that
; belong to the other bank, so each pass plots only its own pixels.
;
; Variables are in zero page (shared). There is no clipping.
;-----------------------------------------------------------------------------

.segment "MIRROR"

;-----------------------------------------------------------------------------
; NextRow: move screenPtr down a row. Changes A and carry, keeps X and Y
;-----------------------------------------------------------------------------
.macro  NextRow
    .local  done
    clc
    lda     screenPtr+1
    adc     #4
    sta     screenPtr+1
    and     #$1c
    bne     done                ; still in the same group of 8 rows
    jsr     nextGroup
done:
.endmacro

;-----------------------------------------------------------------------------
; drawRunner
;
; Draw the figure set up by prepareFrame, in both banks
;-----------------------------------------------------------------------------
.proc   drawRunner
    jsr     drawFigure          ; main
    sta     RAMWRTON
    sta     RAMRDON
    jsr     drawFigure          ; AUX
    sta     RAMWRTOFF           ; AUX
    sta     RAMRDOFF            ; AUX
    rts
.endproc

;-----------------------------------------------------------------------------
; eraseBox
;
; Clear boxRows rows of boxLast+1 bytes from boxPtr, in both banks
;-----------------------------------------------------------------------------
.proc   eraseBox
    lda     boxRows
    beq     done
    jsr     clearBox            ; main
    sta     RAMWRTON
    sta     RAMRDON
    jsr     clearBox            ; AUX
    sta     RAMWRTOFF           ; AUX
    sta     RAMRDOFF            ; AUX
done:
    rts
.endproc

.proc   clearBox
    lda     boxPtr
    sta     screenPtr
    lda     boxPtr+1
    sta     screenPtr+1
    ldx     boxRows
rowLoop:
    ldy     boxLast
    lda     #0
:
    sta     (screenPtr),y
    dey
    bpl     :-
    NextRow
    dex
    bne     rowLoop
    rts
.endproc

;-----------------------------------------------------------------------------
; nextGroup
;
; Finish NextRow when it leaves a group of 8 rows. The low byte of screenPtr
; can include a column. Keeps X and Y
;-----------------------------------------------------------------------------
.proc   nextGroup
    lda     screenPtr+1
    sec
    sbc     #$20                ; back to the first row of the group
    sta     screenPtr+1
    lda     screenPtr
    clc
    adc     #$80                ; next group
    sta     screenPtr
    bcc     done
    inc     screenPtr+1
    lda     screenPtr+1
    and     #$04
    beq     done
    lda     screenPtr+1         ; next third of the screen
    and     #$fb
    sta     screenPtr+1
    lda     screenPtr
    clc
    adc     #$28
    sta     screenPtr
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawFigure
;
; Draw this bank's pixels of every bone, then the head
;-----------------------------------------------------------------------------
.proc   drawFigure
    ldx     #BONE_COUNT-1
boneLoop:
    stx     boneIdx
    jsr     drawBone
    ldx     boneIdx
    dex
    bpl     boneLoop
    ; fall through
.endproc

;-----------------------------------------------------------------------------
; drawHead
;
; Solid head, 7 pixels wide and 4 rows: 5, 7, 7, 5 pixels
;-----------------------------------------------------------------------------
.macro  HeadRow byte0, byte1
    lda     byte0,x
    ora     (screenPtr),y
    sta     (screenPtr),y
    iny
    lda     byte1,x
    ora     (screenPtr),y
    sta     (screenPtr),y
    dey
.endmacro

.proc   drawHead
    lda     headPtr
    sta     screenPtr
    lda     headPtr+1
    sta     screenPtr+1
    ldx     headMod
    ldy     headCol
    HeadRow headNarrow0, headNarrow1
    NextRow
    HeadRow headWide0, headWide1
    NextRow
    HeadRow headWide0, headWide1
    NextRow
    HeadRow headNarrow0, headNarrow1
    rts
.endproc

;-----------------------------------------------------------------------------
; drawBone
;
; X = bone. Bresenham line between its two joints, always drawn downward.
; One of 4 loops: mostly horizontal or mostly vertical, going right or left.
;
; lineErr holds the (negative) error, so carry out of the add means step
;-----------------------------------------------------------------------------

.macro  Plot
    .local  skip
    lda     bankMask,x
    beq     skip                ; other bank's pixel
    and     lineMask
    ora     (screenPtr),y
    sta     (screenPtr),y
skip:
.endmacro

.macro  StepX left
    .local  done
.if left
    dex
    bpl     done
    ldx     #13
    dey
.else
    inx
    cpx     #14
    bne     done
    ldx     #0
    iny
.endif
done:
.endmacro

.macro  StepY
    NextRow
    lda     lineMask
    eor     lineFlip
    sta     lineMask
.endmacro

; Mostly horizontal: x every pixel, y when the error overflows
.macro  FlatLine left
    .local  loop, noStep, done
loop:
    Plot
    dec     lineCount
    beq     done
    StepX   left
    clc
    lda     lineErr
    adc     lineDY
    bcc     noStep
    sbc     lineDX
    sta     lineErr
    StepY
    jmp     loop
noStep:
    sta     lineErr
    jmp     loop
done:
    rts
.endmacro

; Mostly vertical: y every pixel, x when the error overflows
.macro  SteepLine left
    .local  loop, noStep, done
loop:
    Plot
    dec     lineCount
    beq     done
    StepY
    clc
    lda     lineErr
    adc     lineDX
    bcc     noStep
    sbc     lineDY
    sta     lineErr
    StepX   left
    jmp     loop
noStep:
    sta     lineErr
    jmp     loop
done:
    rts
.endmacro

.proc   drawBone

    ; Solid, or dithered for far limbs in side view
    lda     #$7f
    sta     lineMask
    ldy     #0
    cpx     #FAR_BONES
    bcs     :+
    bit     frameFlags          ; FLAG_DITHER
    bpl     :+
    tay                         ; $7f
:
    sty     lineFlip

    ; X = top joint, Y = bottom joint
    ldy     boneEnd,x
    lda     boneStart,x
    tax
    lda     jointRow,y
    sec
    sbc     jointRow,x
    bcs     :+
    eor     #$ff                ; upside down: swap
    adc     #1                  ; (carry clear)
    sta     lineDY
    stx     tempZP
    tya
    tax
    ldy     tempZP
    lda     lineDY
:
    sta     lineDY

    ; Horizontal distance and direction
    lda     jointX,y
    sec
    sbc     jointX,x
    sta     lineLeft
    bpl     :+
    eor     #$ff
    clc
    adc     #1
:
    sta     lineDX

    ; Dither is the pixels where x + y is even, which is one pattern per
    ; row in each bank
    lda     lineFlip
    beq     :+
    lda     jointRow,x
    and     #1
    tay
    lda     ditherRow,y
    sta     lineMask
:
    lda     jointLo,x
    sta     screenPtr
    lda     jointHi,x
    sta     screenPtr+1
    ldy     jointCol,x
    lda     jointMod,x
    tax

    ; Pick the loop
    lda     lineDX
    cmp     lineDY
    bcs     :+
    jmp     steep
:
    jsr     initLine
    bit     lineLeft
    bmi     flatLeft
    FlatLine 0
flatLeft:
    FlatLine 1

steep:
    lda     lineDY
    jsr     initLine
    bit     lineLeft
    bmi     steepLeft
    SteepLine 0
steepLeft:
    SteepLine 1

; A = longest side: lineCount = A + 1, lineErr = -((A + 1) / 2)
initLine:
    clc
    adc     #1
    sta     lineCount
    lsr
    eor     #$ff
    clc
    adc     #1
    sta     lineErr
    rts

.endproc

;-----------------------------------------------------------------------------
; Tables that are the same in both banks
;-----------------------------------------------------------------------------

; Bones as joint pairs. The far limbs are first (X < FAR_BONES)
FAR_BONES       = 4
BONE_COUNT      = 10

boneStart:
    .byte   JOINT_HIP, JOINT_F_KNEE, JOINT_SHOULDER, JOINT_F_ELBOW
    .byte   JOINT_HIP, JOINT_N_KNEE, JOINT_SHOULDER, JOINT_N_ELBOW
    .byte   JOINT_HIP, JOINT_SHOULDER
boneEnd:
    .byte   JOINT_F_KNEE, JOINT_F_FOOT, JOINT_F_ELBOW, JOINT_F_HAND
    .byte   JOINT_N_KNEE, JOINT_N_FOOT, JOINT_N_ELBOW, JOINT_N_HAND
    .byte   JOINT_SHOULDER, JOINT_HEAD

;-----------------------------------------------------------------------------
; Tables that differ: the main version is here and the aux version is in
; AUXDATA, which copyToAux copies over this one in aux memory
;-----------------------------------------------------------------------------

; Bits of a head row (pixels first..last of 7) in one byte, for each x mod 14
.macro  HeadBits bank, column, first, last
    .repeat 14, M
        headAcc .set 0
        .repeat last-first+1, P
            headX .set M + first + P
            .if (headX / 14 = column) .and ((headX .mod 14) / 7 = bank)
                headAcc .set headAcc | (1 << (headX .mod 7))
            .endif
        .endrepeat
        .byte   headAcc
    .endrepeat
.endmacro

.macro  BankTables bank         ; 0 = aux, 1 = main
    .repeat 14, I
        .if I / 7 = bank
        .byte   1 << (I .mod 7)
        .else
        .byte   0
        .endif
    .endrepeat
    HeadBits bank, 0, 1, 5      ; narrow
    HeadBits bank, 1, 1, 5
    HeadBits bank, 0, 0, 6      ; wide
    HeadBits bank, 1, 0, 6
    .if bank = 0
    .byte   $55, $2a            ; dither: even row, odd row
    .else
    .byte   $2a, $55
    .endif
.endmacro

.align 128
bankTables:
    BankTables 1

bankMask        := bankTables
headNarrow0     := bankTables + 14
headNarrow1     := bankTables + 28
headWide0       := bankTables + 42
headWide1       := bankTables + 56
ditherRow       := bankTables + 70

.segment "AUXDATA"
auxTables:
    BankTables 0
AUX_TABLES_SIZE = * - auxTables
