;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Drawing the runner
;
; The MIRROR segment exists at the same addresses in main and aux memory, so
; it can switch banks at any point and execution carries on in the other
; copy. A line is walked once: every 7 pixels it crosses into the other bank
; (CrossBank) and keeps going. The code is identical in both banks; only
; nextBank differs, which is how a copy knows where it is.
;
; While drawing, Y = byte column (x / 14) and X = 1..7, the pixel in this
; bank's byte. bitMask is 0 for X = 0 and 8, which means: cross first.
;
; Variables are in zero page (shared). There is no clipping.
;-----------------------------------------------------------------------------

;-----------------------------------------------------------------------------
; NextRow: move screenPtr down a row. Changes A, keeps X and Y
;
; Carry must be clear, and it still is afterward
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
; Main and aux memory
;=============================================================================

.segment "MIRROR"

;-----------------------------------------------------------------------------
; auxCopy
;
; Copy the 256 bytes at A (low), Y (high) in aux to AUX_COPY in main: level
; data (LEVELS, at aux $0800). With RAMRD on, the code carries on in the aux
; copy of this, which is the same
;-----------------------------------------------------------------------------
.proc   auxCopy
    sta     srcPtr
    sty     srcPtr+1
    ldy     #0
    sta     RAMRDON
:
    lda     (srcPtr),y
    sta     AUX_COPY,y
    iny
    bne     :-
    sta     RAMRDOFF
    rts
.endproc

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
; Scenery
;
; A clean copy of the screen without the runner, all in aux: what belongs in
; main at SCENE_MAIN and in aux at SCENE_AUX, each laid out like a page
;-----------------------------------------------------------------------------
SCENE_MAIN      = $8000
SCENE_AUX       = $a000
.assert __MIRROR_LOAD__ + __MIRROR_SIZE__ <= SCENE_MAIN, lderror, "MIRROR overlaps the scenery in aux"

;-----------------------------------------------------------------------------
; saveBackground
;
; Copy page 1 to the scenery. Call from main, returns in main
;-----------------------------------------------------------------------------
.proc   saveBackground
    sta     RAMWRTON
    lda     #>SCENE_MAIN
    jsr     copy                ; from main
    sta     RAMRDON             ; (carries on in aux)
    lda     #>SCENE_AUX
    jsr     copy                ; from aux
    sta     RAMRDOFF
    sta     RAMWRTOFF
    rts

copy:
    sta     scenePtr+1
    lda     #$20
    sta     screenPtr+1
    tax                         ; $20 pages
    ldy     #0
    sty     scenePtr
    sty     screenPtr
:
    lda     (screenPtr),y
    sta     (scenePtr),y
    iny
    bne     :-
    inc     screenPtr+1
    inc     scenePtr+1
    dex
    bne     :-
    rts
.endproc

;-----------------------------------------------------------------------------
; restoreBox
;
; Erase the runner: copy boxRows rows of boxLast+1 bytes at boxPtr back from
; the scenery, in both banks. Runs in aux, to read it. One unrolled loop per
; width. Call from main, returns in main
;-----------------------------------------------------------------------------

BOX_WIDTHS      = 6             ; widest box in bytes (exportPoses.py checks)

.macro  RestoreRows width
    .local  rowLoop
rowLoop:
    lda     screenPtr
    sta     scenePtr
    lda     screenPtr+1
    and     #$1f
    ora     #>SCENE_MAIN
    sta     scenePtr+1
    ldy     #width-1
    lda     (scenePtr),y
    sta     (screenPtr),y
    .repeat width-1
    dey
    lda     (scenePtr),y
    sta     (screenPtr),y
    .endrepeat
    lda     scenePtr+1
    ora     #>(SCENE_MAIN ^ SCENE_AUX)
    sta     scenePtr+1
    sta     RAMWRTON            ; aux
    lda     (scenePtr),y
    sta     (screenPtr),y
    .repeat width-1
    iny
    lda     (scenePtr),y
    sta     (screenPtr),y
    .endrepeat
    sta     RAMWRTOFF           ; main
    NextRow
    dex
    bne     rowLoop
    sta     RAMRDOFF
    rts
.endmacro

.proc   restoreBox
    ldx     boxRows
    beq     done
    lda     boxPtr
    sta     screenPtr
    lda     boxPtr+1
    sta     screenPtr+1
    sta     RAMRDON             ; (carries on in aux)
    ldy     boxLast
    lda     rowsHi,y            ; jump to rows1..rows6
    pha
    lda     rowsLo,y
    pha
    clc                         ; for NextRow
done:
    rts

rows1:  RestoreRows 1
rows2:  RestoreRows 2
rows3:  RestoreRows 3
rows4:  RestoreRows 4
rows5:  RestoreRows 5
rows6:  RestoreRows 6

rowsLo:
    .byte   <(rows1-1), <(rows2-1), <(rows3-1)
    .byte   <(rows4-1), <(rows5-1), <(rows6-1)
rowsHi:
    .byte   >(rows1-1), >(rows2-1), >(rows3-1)
    .byte   >(rows4-1), >(rows5-1), >(rows6-1)
.assert * - rowsHi = BOX_WIDTHS, error, "one loop per width"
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
;
; Dither is every other pixel along the line, starting with the first, so it
; doesn't depend on where he is and can't flicker as he moves. lineMask is the
; pixels allowed: every other column for a flat line (the other pattern after
; crossing, 7 pixels on), every other row for a steep one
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

.macro  StepY flip
    NextRow
.if flip
    lda     lineMask
    eor     #$7f
    sta     lineMask
.endif
.endmacro

; Off the side of this bank's byte: carry on at the near side of the next
; byte, in the other bank
.macro  CrossBank left, flip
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
.if flip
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
    StepY   0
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
    CrossBank left, 0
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
    txa
    lsr                         ; carry = odd, pixels 1, 3, 5, 7
    lda     #$55
    bcs     :+
    lda     #$2a
:
    sta     lineMask
    clc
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
    lda     #$7f
    sta     lineMask
    bit     lineLeft
    bmi     steepDitherLeft
    SteepLine 0, 1
steepDitherLeft:
    SteepLine 1, 1


.endproc

;-----------------------------------------------------------------------------
; plotPixel
;
; OR A into byte Y of the row at screenPtr, in aux if plotBank has bit 7 set.
; For font.asm: called from main, it switches to aux and back here, where the
; code is the same in both banks
;-----------------------------------------------------------------------------
.proc   plotPixel
    bit     plotBank
    bpl     :+
    sta     RAMRDON
    sta     RAMWRTON            ; now in the aux copy
:
    ora     (screenPtr),y
    sta     (screenPtr),y
    sta     RAMRDOFF
    sta     RAMWRTOFF           ; back in main
    rts
.endproc

; The same, but EOR A in (menu.asm's frame: drawing it again takes it away)
.proc   xorPixel
    bit     plotBank
    bpl     :+
    sta     RAMRDON
    sta     RAMWRTON            ; now in the aux copy
:
    eor     (screenPtr),y
    sta     (screenPtr),y
    sta     RAMRDOFF
    sta     RAMWRTOFF           ; back in main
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

.segment "AUXDATA"
auxTables:
                .byte   0
AUX_TABLES_SIZE = * - auxTables
