;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Sound (from HalfByteHero)
;
; One sound plays at a time, in the spare time before each vertical blank:
; waitVBL calls soundStep in its wait loop (delay half a period, toggle
; the speaker) so sound never costs a frame. The tone is gated at 60Hz,
; which gives it a buzzy 8 bit sound.
;
; Each sound is a start pitch, a slide added to the pitch every tick (1/60
; s), a length in ticks, and noise: a random amount up to this is added to
; every delay (0 = clean tone, else a power of 2, - 1).
;
; Pitch is a delay count: half period = ~5 * pitch + 60 cycles. Keep pitch
; + noise <= ~200, slide included, so waitVBL notices vertical blank quickly
; enough.
;
; Steps of a move can start a sound ("sound" in the pose data, see setPose).
; The SND_* numbers come from exportPoses.py; 0 is no sound
;-----------------------------------------------------------------------------

.segment "CODE"

;-----------------------------------------------------------------------------
; playSound
;
; Start sound X (SND_*), replacing the current one. Changes A
;-----------------------------------------------------------------------------
.proc   playSound
    lda     soundPitchTable-1,x
    sta     soundPitch
    lda     soundSlideTable-1,x
    sta     soundSlide
    lda     soundNoiseTable-1,x
    sta     soundNoise
    lda     soundTicksTable-1,x
    sta     soundTicks
    rts
.endproc

;-----------------------------------------------------------------------------
; playImportant
;
; The same, but steps can't replace this one until it's finished
;-----------------------------------------------------------------------------
.proc   playImportant
    lda     #$80
    sta     soundImportant
    bne     playSound           ; always
.endproc

;-----------------------------------------------------------------------------
; soundStep
;
; If a sound is playing, wait half a period then toggle the speaker
; Called repeatedly from the waitVBL loops. Changes A and X
;-----------------------------------------------------------------------------
.proc   soundStep
    lda     soundTicks
    beq     done                ; silent
    jsr     random
    and     soundNoise
    clc
    adc     soundPitch
    beq     done                ; a rest
    tax
delay:
    dex                         ; 5 cycles per count
    bne     delay
    sta     SPEAKER             ; toggle
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; soundTick
;
; Once per vertical blank: slide the current sound's pitch and count it
; down. Changes A
;-----------------------------------------------------------------------------
.proc   soundTick
    lda     soundTicks
    beq     done
    dec     soundTicks
    bne     :+
    lda     tuneIndex
    bne     nextNote            ; tail call
    sta     soundImportant      ; 0
:
    lda     soundPitch
    clc
    adc     soundSlide
    sta     soundPitch
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; playTune
;
; A = TUNE_*: play its notes, one after another. Steps can't cut it off
;-----------------------------------------------------------------------------
.proc   playTune
    sta     tuneIndex
    ; fall through
.endproc

; Start note tuneIndex, or end the tune
.proc   nextNote
    ldx     tuneIndex
    lda     tuneTicks,x
    beq     done
    sta     soundTicks
    lda     tunePitch,x
    sta     soundPitch
    lda     #0
    sta     soundSlide
    sta     soundNoise
    lda     #$80
    sta     soundImportant
    inc     tuneIndex
    rts
done:
    sta     tuneIndex           ; 0
    sta     soundImportant
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables and tables
;-----------------------------------------------------------------------------

soundTicks:     .byte   0               ; left to play, 0 = silent
soundImportant: .byte   0               ; bit 7
soundPitch:     .byte   0
soundSlide:     .byte   0
soundNoise:     .byte   0
tuneIndex:      .byte   0               ; next note, 0 = no tune

; step: soft tick, walking. runstep: a bit louder (longer) and sharper.
; skid: a scrape that drops as he slows down. land: ~800Hz falling thud.
; jump: ~1.4KHz rising. hand: a short slap, hands on something solid.
; rope: a soft rub for each hand, repeated while sliding.
; open: rising over 0.6 s (HalfByteHero's switch). Time running out: dum1 (G),
; dum2 (E), then slam: a long, rough C as the exit shuts. thud: landing hard
; from a long drop
;                       step    runstep skid    land    jump    hand    rope    open    slam    dum1    dum2    thud
soundPitchTable:.byte   150,    110,    30,     120,    60,     90,     70,     200,    184,    118,    143,    210
soundSlideTable:.byte   0,      10,     5,      8,      <-3,    12,     10,     <-5,    0,      0,      0,      6
soundTicksTable:.byte   1,      2,      14,     4,      10,     3,      3,      36,     30,     8,      8,      9
soundNoiseTable:.byte   31,     31,     63,     0,      0,      15,     63,     0,      15,     0,      0,      31
.assert * - soundNoiseTable = SOUND_COUNT, error, "sound tables don't match exportPoses.py"

; Tunes: pitch (as above, 0 = a rest) and length in ticks, ending with a length
; of 0. C5 = 184, D5 = 163, E5 = 143, G5 = 118, C6 = 86
tunePitch:
    .byte   0
TUNE_WIN        = * - tunePitch     ; reached the exit: C E G, E G C
    .byte   184,0,  143,0,  118,0,  143,0,  118,0,  86
    .byte   0
tuneTicks:
    .byte   0
    .byte   5,  1,  5,  1,  5,  3,  4,  1,  4,  1,  20
    .byte   0
.assert * - tuneTicks = tuneTicks - tunePitch, error, "tune tables differ in length"
