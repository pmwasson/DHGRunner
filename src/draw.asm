;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Drawing the runner
;
; The MIRROR segment exists at the same addresses in main and aux memory, so
; it can switch banks at any point and execution carries on in the other
; copy. A line is walked once: every 7 pixels it crosses into the other bank
; (CrossBank) and keeps going. The code is identical in both banks; only
; BankTables differ, which is how a copy knows where it is.
;
; While drawing, Y = byte column (x / 14) and X = 1..7, the pixel in this
; bank's byte. bitMask is 0 for X = 0 and 8, which means: cross first.
;
; Variables are in zero page (shared). There is no clipping.
;-----------------------------------------------------------------------------

;-----------------------------------------------------------------------------
; NextRow: move screenPtr down a row. Changes A, keeps X and Y
;
; Carry must be clear, and it still is afterwards
;-----------------------------------------------------------------------------
.macro  NextRow
    .local  done
    lda     screenPtr+1
    adc     #4
    sta     screenPtr+1
    and     #$1c
    bne     done                ; still in the same group of 8 rows
    jsr     nextGroup
done:
.endmacro

;=============================================================================
; Main memory only
;=============================================================================

.segment "CODE"

;-----------------------------------------------------------------------------
; eraseBox
;
; Clear boxRows rows of boxLast+1 bytes from boxPtr, in both banks. It only
; writes, so it can stay in main. One unrolled loop per width
;-----------------------------------------------------------------------------

BOX_WIDTHS      = 6             ; widest box in bytes (exportPoses.py checks)

.macro  ClearRows width
    .local  rowLoop
rowLoop:
    lda     #0
    ldy     #width-1
    sta     (screenPtr),y
    .repeat width-1
    dey
    sta     (screenPtr),y
    .endrepeat
    sta     RAMWRTON            ; aux
    sta     (screenPtr),y
    .repeat width-1
    iny
    sta     (screenPtr),y
    .endrepeat
    sta     RAMWRTOFF           ; main
    NextRow
    dex
    bne     rowLoop
    rts
.endmacro

.proc   eraseBox
    ldx     boxRows
    beq     done
    lda     boxPtr
    sta     screenPtr
    lda     boxPtr+1
    sta     screenPtr+1
    ldy     boxLast
    lda     clearHi,y           ; jump to clear1..clear6
    pha
    lda     clearLo,y
    pha
    clc                         ; for NextRow
done:
    rts

clear1: ClearRows 1
clear2: ClearRows 2
clear3: ClearRows 3
clear4: ClearRows 4
clear5: ClearRows 5
clear6: ClearRows 6

clearLo:
    .byte   <(clear1-1), <(clear2-1), <(clear3-1)
    .byte   <(clear4-1), <(clear5-1), <(clear6-1)
clearHi:
    .byte   >(clear1-1), >(clear2-1), >(clear3-1)
    .byte   >(clear4-1), >(clear5-1), >(clear6-1)
.assert * - clearHi = BOX_WIDTHS, error, "one clear loop per width"
.endproc

;=============================================================================
; Main and aux memory
;=============================================================================

.segment "MIRROR"

;-----------------------------------------------------------------------------
; nextGroup
;
; Finish NextRow when it leaves a group of 8 rows. The low byte of screenPtr
; can include a column. Keeps X and Y, returns carry clear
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
    clc
    inc     screenPtr+1
    lda     screenPtr+1
    and     #$04
    beq     done
    lda     screenPtr+1         ; next third of the screen
    and     #$fb
    sta     screenPtr+1
    lda     screenPtr
    adc     #$28
    sta     screenPtr
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawRunner
;
; Draw the figure set up by prepareFrame: torso, near bones, far bones, then
; the head. In side view one side's limbs are dithered: the far ones, or the
; near ones when the step swaps the sides. Call from main, returns in main
;-----------------------------------------------------------------------------
.proc   drawRunner
    lda     #0
    sta     lineDither
    ldx     #BONE_COUNT-1
boneLoop:
    stx     boneIdx
    jsr     drawBone            ; may come back in either bank
    ldx     boneIdx
    cpx     #LIMB_BONES
    bne     :+
    lda     ditherNear          ; near bones next
    sta     lineDither
:
    cpx     #FAR_BONES
    bne     :+
    lda     ditherFar           ; far bones next
    sta     lineDither
:
    dex
    bpl     boneLoop

    jsr     drawHead
    sta     RAMWRTOFF
    sta     RAMRDOFF
    rts
.endproc

;-----------------------------------------------------------------------------
; SetBank: switch to bank X (0 = main, 1 = aux) and carry on in its copy.
; Keeps everything, flags included
;-----------------------------------------------------------------------------
.macro  SetBank
    sta     RAMWRTOFF,x
    sta     RAMRDOFF,x
.endmacro

;-----------------------------------------------------------------------------
; StartBank: A = x mod 14. Switch to that pixel's bank, A = 0..6 in its byte
;-----------------------------------------------------------------------------
.macro  StartBank
    .local  aux
    ldx     #1
    cmp     #7
    bcc     aux
    sbc     #7
    dex
aux:
    SetBank
.endmacro

;-----------------------------------------------------------------------------
; drawHead
;
; Solid head, 7 pixels wide and 4 rows: 5, 7, 7, 5 pixels. It covers part of
; one byte and the rest of the next one, which is in the other bank
;-----------------------------------------------------------------------------
.proc   drawHead
    ldy     headCol
    lda     headMod
    StartBank
    tax
    beq     headBytes           ; all in one byte (tail call)
    stx     tempZP
    jsr     headBytes

    ldx     nextBank            ; the next byte to the right
    SetBank
    beq     :+                  ; aux to main: same column
    iny
:
    lda     tempZP
    clc
    adc     #7                  ; second half of the tables
    tax
    ; fall through

; X = table index, Y = column
headBytes:
    lda     headPtr
    sta     screenPtr
    lda     headPtr+1
    sta     screenPtr+1
    clc                         ; for NextRow
    lda     headNarrow,x
    ora     (screenPtr),y
    sta     (screenPtr),y
    .repeat 2
    NextRow
    lda     headWide,x
    ora     (screenPtr),y
    sta     (screenPtr),y
    .endrepeat
    NextRow
    lda     headNarrow,x
    ora     (screenPtr),y
    sta     (screenPtr),y
    rts
.endproc

;-----------------------------------------------------------------------------
; Line loops
;
; Bresenham, always downward. FlatLine (mostly horizontal) steps x every
; pixel, SteepLine steps y. lineErr holds the (negative) error, so carry out
; of the add means step the other way too.
;
; Carry is clear all the way around both loops: the add didn't carry, or the
; subtract after it borrowed, and nothing else changes it
;-----------------------------------------------------------------------------

.macro  PlotPixel dither, cross
    .local  skip
    lda     bitMask,x
    beq     cross
.if dither
    and     lineMask
    beq     skip
.endif
    ora     (screenPtr),y
    sta     (screenPtr),y
skip:
.endmacro

.macro  StepX left
.if left
    dex
.else
    inx
.endif
.endmacro

.macro  StepY dither
    NextRow
.if dither
    lda     lineMask
    eor     #$7f
    sta     lineMask
.endif
.endmacro

; Off the side of this bank's byte: carry on at the near side of the next
; byte, in the other bank
.macro  CrossBank left, dither
    .local  sameColumn
    ldx     nextBank
    SetBank
.if left
    bne     sameColumn          ; main to aux
    dey
sameColumn:
    ldx     #7
.else
    beq     sameColumn          ; aux to main
    iny
sameColumn:
    ldx     #1
.endif
.if dither
    lda     lineMask
    eor     #$7f                ; 7 pixels on is the other pattern
    sta     lineMask
.endif
.endmacro

.macro  FlatLine left, dither
    .local  loop, step, cross, done
loop:
    PlotPixel dither, cross
    dec     lineCount
    beq     done
    StepX   left
    lda     lineErr
    adc     lineDY
    bcs     step
    sta     lineErr
    bcc     loop                ; always
step:
    sbc     lineDX
    sta     lineErr
    StepY   dither
    jmp     loop
cross:
    CrossBank left, dither
    jmp     loop
done:
    rts
.endmacro

.macro  SteepLine left, dither
    .local  loop, step, cross, done
loop:
    PlotPixel dither, cross
    dec     lineCount
    beq     done
    StepY   dither
    lda     lineErr
    adc     lineDX
    bcs     step
    sta     lineErr
    bcc     loop                ; always
step:
    sbc     lineDY
    sta     lineErr
    StepX   left
    jmp     loop
cross:
    CrossBank left, dither
    jmp     loop
done:
    rts
.endmacro

; A = longest side: lineCount = A + 1, lineErr = -((A + 1) / 2)
; Returns carry clear
.macro  InitLine
    clc
    adc     #1
    sta     lineCount
    lsr
    sta     lineErr
    lda     #0
    sec
    sbc     lineErr
    sta     lineErr
    clc
.endmacro

;-----------------------------------------------------------------------------
; drawBone
;
; X = bone. Draw the line between its two joints, dithered if lineDither has
; bit 7 set. Returns in either bank
;-----------------------------------------------------------------------------
.proc   drawBone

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
    stx     lineTop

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

    ; First pixel
    lda     jointLo,x
    sta     screenPtr
    lda     jointHi,x
    sta     screenPtr+1
    ldy     jointCol,x
    lda     jointMod,x
    StartBank
    tax
    inx                         ; 1..7

    ; Pick the loop
    lda     lineDX
    cmp     lineDY
    jcc     steep

    InitLine
    bit     lineDither
    jmi     flatDither
    bit     lineLeft
    bmi     flatLeft
    FlatLine 0, 0
flatLeft:
    FlatLine 1, 0

flatDither:
    jsr     initDither
    bit     lineLeft
    bmi     flatDitherLeft
    FlatLine 0, 1
flatDitherLeft:
    FlatLine 1, 1

steep:
    lda     lineDY
    InitLine
    bit     lineDither
    jmi     steepDither
    bit     lineLeft
    bmi     steepLeft
    SteepLine 0, 0
steepLeft:
    SteepLine 1, 0

steepDither:
    jsr     initDither
    bit     lineLeft
    bmi     steepDitherLeft
    SteepLine 0, 1
steepDitherLeft:
    SteepLine 1, 1

; Dither is the pixels where x + y is even, which is one pattern per row in
; each bank. Keeps X and Y, returns carry clear
initDither:
    stx     tempZP
    ldx     lineTop
    lda     jointRow,x
    lsr                         ; carry = odd row
    ldx     tempZP
    lda     ditherEven
    bcc     :+
    eor     #$7f
    clc
:
    sta     lineMask
    rts

.endproc

;-----------------------------------------------------------------------------
; Tables that are the same in both banks
;-----------------------------------------------------------------------------

; Bones as joint pairs, the joint that is usually higher first (saves a
; swap). The far limbs are first (X < FAR_BONES), then the near limbs
; (X < LIMB_BONES), then the torso and neck
FAR_BONES       = 4
LIMB_BONES      = 8
BONE_COUNT      = 10

.align 64
boneStart:
    .byte   JOINT_HIP, JOINT_F_KNEE, JOINT_SHOULDER, JOINT_F_ELBOW
    .byte   JOINT_HIP, JOINT_N_KNEE, JOINT_SHOULDER, JOINT_N_ELBOW
    .byte   JOINT_SHOULDER, JOINT_HEAD
boneEnd:
    .byte   JOINT_F_KNEE, JOINT_F_FOOT, JOINT_F_ELBOW, JOINT_F_HAND
    .byte   JOINT_N_KNEE, JOINT_N_FOOT, JOINT_N_ELBOW, JOINT_N_HAND
    .byte   JOINT_HIP, JOINT_SHOULDER

; Pixels 1..7 of a byte, 0 = off the side
bitMask:
    .byte   0, $01,$02,$04,$08,$10,$20,$40, 0

; Head rows starting at pixel 0..6 of a byte: the part in that byte, then
; the part in the next one
headNarrow:                     ; .#####.
    .repeat 7, I
    .byte   ($3e << I) & $7f
    .endrepeat
    .repeat 7, I
    .byte   ($3e << I) >> 7
    .endrepeat
headWide:                       ; #######
    .repeat 7, I
    .byte   ($7f << I) & $7f
    .endrepeat
    .repeat 7, I
    .byte   ($7f << I) >> 7
    .endrepeat

;-----------------------------------------------------------------------------
; Tables that differ: the main version is here and the aux version is in
; AUXDATA, which copyToAux copies over this one in aux memory
;-----------------------------------------------------------------------------

bankTables:
nextBank:       .byte   1       ; the other bank, for SetBank
ditherEven:     .byte   $2a     ; dither pattern on even rows

.segment "AUXDATA"
auxTables:
                .byte   0
                .byte   $55
AUX_TABLES_SIZE = * - auxTables
