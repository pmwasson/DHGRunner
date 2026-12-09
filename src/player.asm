;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Playing: joystick or keyboard, and which move comes next
;
;   Left / right    walk (joystick or arrow keys)
;   Button 1        held: run (or closed-apple)
;
; A move can be interrupted during a step with STEP_EXIT (chooseMove), and
; moveEnded picks what follows when one runs out.
;-----------------------------------------------------------------------------

MIN_X           = 32            ; as close to the sides as he can get (there is
MAX_X           = 527           ; no clipping)

; inputState bits (held, not presses)
INPUT_LEFT      = %00000001
INPUT_RIGHT     = %00000010
INPUT_RUN       = %10000000

; Steps to join a cycle at: the ones that follow on best
WALK_START      = 3             ; from standing (Passing, before it, is like Stand)
RUN_START       = 2             ; from standing
RUN_AFTER_TURN  = 3             ; the turnaround ends on the run's Passing
TURN_START      = 1             ; its first step is the run's Contact: skip it

IDLE_WAIT       = 10            ; times through MOVE_STAND (about 1/4 s each)
                                ; before he turns to the camera

; readDirection results
DIR_NONE        = 0
DIR_FORWARD     = 1
DIR_BACK        = 2

.segment "CODE"

;-----------------------------------------------------------------------------
; startPlaying
;-----------------------------------------------------------------------------
.proc   startPlaying
    lda     #0
    sta     keyDir
    sta     inputState
    sta     idleCount
    ldx     #MOVE_STAND
    jmp     startMove           ; tail call
.endproc

;-----------------------------------------------------------------------------
; detectJoystick (from HalfByteHero)
;
; Call once at startup (after initMachine, so a IIgs is at 1MHz)
; With no joystick plugged in, the paddle 0 timer never ends early and
; reads 255, which the paddle taps would see as "right". So 255 means no
; joystick: clear joystickFound and use the keyboard only.
; (A joystick held fully right at startup also reads 255.)
;-----------------------------------------------------------------------------
.proc   detectJoystick
    ldx     #0                  ; paddle 0 (joystick X)
    jsr     PREAD               ; Y = 0..255
    lda     #$80
    cpy     #255
    bne     found
    lda     #0
found:
    sta     joystickFound
    rts
.endproc

;-----------------------------------------------------------------------------
; paddleTap
;
; Count the taps while the paddle 0 timer is still running, so paddleTaps
; ends as 0 = left, 1 = middle, 2 = right. Keeps X and Y
;
; The main loop starts the timer just before prepareFrame, which taps it
; partway through its joints (PADDLE_JOINT); the main loop taps it again
; after. The timer runs about 11 cycles per paddle unit (0..255)
;-----------------------------------------------------------------------------
.proc   paddleTap
    lda     GC0                 ; bit 7 set while timer still running
    bpl     :+
    inc     paddleTaps
:
    rts
.endproc

;-----------------------------------------------------------------------------
; readInput
;
; Read what is held into inputState
;-----------------------------------------------------------------------------
.proc   readInput
    lda     BUTTON1
    and     #INPUT_RUN          ; bit 7
    ora     keyDir
    bit     joystickFound
    bpl     :+                  ; no joystick: ignore the paddle
    ldx     paddleTaps
    ora     paddleInput,x
:
    sta     inputState
    rts

paddleInput:
    .byte   INPUT_LEFT, 0, INPUT_RIGHT
.endproc

;-----------------------------------------------------------------------------
; readDirection
;
; A = DIR_*: which way he is being pushed, compared to the way he faces.
; Forward is DIR_NONE when he's already at that side of the screen
;-----------------------------------------------------------------------------
.proc   readDirection
    lda     inputState
    and     #INPUT_LEFT|INPUT_RIGHT
    beq     done                ; DIR_NONE
    cmp     #INPUT_LEFT|INPUT_RIGHT
    beq     none                ; both
    bit     facing
    bmi     faceLeft

    cmp     #INPUT_RIGHT
    bne     back
    lda     runnerX
    cmp     #<(MAX_X*16)
    bne     forward
    lda     runnerX+1
    cmp     #>(MAX_X*16)
    bne     forward
none:
    lda     #DIR_NONE
done:
    rts

faceLeft:
    cmp     #INPUT_LEFT
    bne     back
    lda     runnerX
    cmp     #<(MIN_X*16)
    bne     forward
    lda     runnerX+1
    cmp     #>(MIN_X*16)
    beq     none
forward:
    lda     #DIR_FORWARD
    rts
back:
    lda     #DIR_BACK
    rts
.endproc

;-----------------------------------------------------------------------------
; chooseMove
;
; Every game frame: if this step can be interrupted, change to the move the
; player is asking for
;-----------------------------------------------------------------------------
.proc   chooseMove
    jsr     random              ; so it depends on when things are pressed

    ldy     #STEP_HOLD
    lda     (stepPtr),y
    bpl     keep                ; not STEP_EXIT

    jsr     readDirection
    ldx     moveIndex
    cmp     #DIR_FORWARD
    beq     forward
    bcs     back

    ; Nothing held (or at the side): stop
    cpx     #MOVE_WALK
    beq     stand
    cpx     #MOVE_RUN
    bne     keep
    ldx     #MOVE_STOP
    jmp     changeMove
keep:
    rts

back:
    cpx     #MOVE_RUN
    bne     :+
    ldx     #MOVE_TURN
    lda     #TURN_START
    jmp     joinMove
:
    ldx     #MOVE_PIVOT
    jmp     changeMove

forward:
    bit     inputState          ; INPUT_RUN
    bmi     run
    cpx     #MOVE_WALK
    beq     keep
    cpx     #MOVE_RUN
    beq     sameStep
    bne     startWalk           ; always
run:
    cpx     #MOVE_RUN
    beq     keep
    cpx     #MOVE_WALK
    bne     startRun

; Walk and run have the same steps (Contact, Down, Passing, Up), so change
; between them without breaking stride. This step's sound has already played
sameStep:
    txa
    eor     #MOVE_WALK ^ MOVE_RUN
    tax
    lda     stepIndex
    jsr     joinMove
    lda     #0
    sta     soundTicks
    rts
.endproc

.proc   startWalk
    ldx     #MOVE_WALK
    lda     #WALK_START
    bne     joinMove            ; always
.endproc

.proc   startRun
    ldx     #MOVE_RUN
    lda     #RUN_START
    ; fall through
.endproc

;-----------------------------------------------------------------------------
; joinMove
;
; Start move X (MOVE_*) at step A, staying where he is
;-----------------------------------------------------------------------------
.proc   joinMove
    stx     moveIndex
    sta     stepIndex
    jmp     setPose             ; tail call
.endproc

.proc   stand
    lda     #0
    sta     idleCount
    ldx     #MOVE_STAND
    jmp     changeMove          ; tail call
.endproc

;-----------------------------------------------------------------------------
; moveEnded
;
; X = the move that just finished its last step: choose the next one
;-----------------------------------------------------------------------------
.proc   moveEnded
    cpx     #MOVE_TURN
    beq     turned
    cpx     #MOVE_PIVOT
    beq     turned
    cpx     #MOVE_STAND
    beq     standing
    cpx     #MOVE_IDLE
    beq     idle
    cpx     #MOVE_IDLE2
    beq     idle
    cpx     #MOVE_STOP
    beq     stand
    jmp     changeMove          ; walk, run: go round again

; Now facing the other way. Carry on that way if it's still held
turned:
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    jsr     readDirection       ; (keeps X)
    cmp     #DIR_FORWARD
    bne     stand
    bit     inputState          ; INPUT_RUN
    bpl     startWalk
    cpx     #MOVE_TURN
    bne     startRun
    ldx     #MOVE_RUN
    lda     #RUN_AFTER_TURN
    bne     joinMove            ; always

standing:
    inc     idleCount
    lda     idleCount
    cmp     #IDLE_WAIT
    bcs     idle
    jmp     changeMove          ; keep standing

; Either idle at random. Both start standing still: make that last 2 to 6
; seconds
idle:
    ldx     #MOVE_IDLE
    jsr     random
    bpl     :+
    ldx     #MOVE_IDLE2
:
    jsr     changeMove
    jsr     random
    and     #$7f
    clc
    adc     #60
    sta     poseTimer
    rts
.endproc

;-----------------------------------------------------------------------------
; random
;
; A = the next value of an 8-bit Galois LFSR (from HalfByteHero). Keeps X, Y
;-----------------------------------------------------------------------------
.proc   random
    lda     randomSeed
    asl
    bcc     :+
    eor     #$1d
:
    sta     randomSeed
    rts                         ; (flags set from A by the asl or eor)
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

joystickFound:  .byte   0               ; bit 7
paddleTaps:     .byte   0               ; 0 = left, 1 = middle, 2 = right
keyDir:         .byte   0               ; INPUT_LEFT / INPUT_RIGHT
inputState:     .byte   0               ; INPUT_*
idleCount:      .byte   0
randomSeed:     .byte   $a5
