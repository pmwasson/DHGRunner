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
    lda     soundPitch
    clc
    adc     soundSlide
    sta     soundPitch
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables and tables
;-----------------------------------------------------------------------------

soundTicks:     .byte   0               ; left to play, 0 = silent
soundPitch:     .byte   0
soundSlide:     .byte   0
soundNoise:     .byte   0

; step: soft tick, walking. runstep: a bit louder (longer) and sharper.
; skid: a scrape that drops as he slows down. land: ~800Hz falling thud.
; jump: ~1.4KHz rising. hand: a short slap, hands on something solid.
; rope: a soft rub for each hand, repeated while sliding
;                       step    runstep skid    land    jump    hand    rope
soundPitchTable:.byte   150,    110,    30,     120,    60,     90,     70
soundSlideTable:.byte   0,      10,     5,      8,      <-3,    12,     10
soundTicksTable:.byte   1,      2,      14,     4,      10,     3,      3
soundNoiseTable:.byte   31,     31,     63,     0,      0,      15,     63
.assert * - soundNoiseTable = SOUND_COUNT, error, "sound tables don't match exportPoses.py"
