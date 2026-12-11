;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Playing: joystick or keyboard, and which move comes next
;
;   Left / right    run (joystick or arrow keys)
;   Button 1        held: walk (or closed-apple)
;   Button 0        jump (or open-apple): straight up, forward from a run,
;                   vault when heading for a box, or run up a wall
;   Up / down       grab a rope (see rope.asm), or a ledge (ledge.asm)
;
; A move can be interrupted during a step with STEP_EXIT (chooseMove), and
; moveEnded picks what follows when one runs out.
;-----------------------------------------------------------------------------

MIN_X           = 32            ; as close to the sides as he can get (there is
MAX_X           = 527           ; no clipping)

; inputState bits (held, not presses)
INPUT_LEFT      = %00000001
INPUT_RIGHT     = %00000010
INPUT_UP        = %00000100
INPUT_DOWN      = %00001000
INPUT_JUMP      = %01000000
INPUT_RUN       = %10000000     ; button 1 is NOT held

; Steps to join a cycle at: the ones that follow on best
WALK_START      = 3             ; from standing (Passing, before it, is like Stand)
RUN_START       = 2             ; from standing
RUN_AFTER_LAND  = 1             ; the front foot stays where it landed
RUN_AFTER_TURN  = 3             ; the turnaround ends on the run's Passing
TURN_START      = 1             ; its first step is the run's Contact: skip it

; Jumping. Speeds are per game frame, in 1/16 rows and pixels. The steps in the
; air should last at least as long as the jump does on level ground, which is
; speed / (GRAVITY/2) - 1 game frames: after them he goes to MOVE_FALL
JUMP_SPEED      = 48            ; standing: 23 game frames, about 16 rows high
RJUMP_SPEED     = 48            ; running: the same,
RJUMP_FORWARD   = 32            ; as fast as the run, so 46 pixels long
JUMP_TAKEOFF    = 1             ; steps: both skip what comes before this
RJUMP_LAND      = 5
RUNOFF_FORWARD  = 32            ; running off an edge: as fast as the run
RUNOFF_STEP     = 3             ; of the running jump: Leg cycle

; Vault. Takeoff and dive take him to where his hands are on the box, from
; wherever he started: the same distance every game frame. After that the
; steps' own motion takes over
VAULT_RANGE     = 48*16         ; 12.4 distance to the box (see findBox)
VAULT_PLANT_X   = 218           ; distance to it with his hands on it (13.6)
VAULT_TAKEOFF   = 1             ; steps. The first is the run's Contact: skip it
VAULT_PLANT     = 3
VAULT_FRAMES    = 8             ; game frames before VAULT_PLANT
RUN_AFTER_VAULT = 2             ; it ends on the run's Down

; Landing from a long drop: crouch for a while, or roll (down held) and run on
LONG_DROP       = 20*16         ; 12.4: from the highest point
CROUCH_FRAMES   = 15            ; game frames, at LONG_DROP,
CROUCH_MAX      = 30            ; up to this, one more for every 2 rows further
ROLL_IMPACT     = 1             ; step: the first is still in the air
ROLL_ROOM       = 64*16         ; 12.4: clear floor it needs (it goes 57 pixels):
                                ; without it, he lands as from a short drop

LATE_JUMP       = 4             ; game frames he can still jump after running off
JUMP_BUFFER     = 8             ; game frames a press is remembered for

IDLE_WAIT       = 10            ; times through MOVE_STAND (about 1/4 s each)
                                ; before he turns to the camera

; readDirection results
DIR_NONE        = 0
DIR_FORWARD     = 1
DIR_BACK        = 2

.segment "CODE"

;-----------------------------------------------------------------------------
; startPlaying / startRoom
;
; Stand at the start of the course / of room A, with the timer off and the
; exit shut
;-----------------------------------------------------------------------------
.proc   startPlaying
    lda     #0
    sta     onTitle
    lda     playRoom
    ; fall through
.endproc

.proc   startRoom
    pha
    SkipFrameCheck              ; loadRoom alone is most of a frame
    lda     #0
    sta     keyDir
    sta     inputState
    sta     idleCount
    sta     jumpBuffer
    sta     lateJump
    sta     grabDelay
    sta     ledgeJump
    sta     hangWait
    pla
    jsr     loadRoom
    lda     roomFacing
    sta     facing
    jsr     resetCourse
    ldx     #MOVE_STAND
    jsr     startMove
    ; fall through
.endproc

; Put him at the room's start, standing on the floor there
.proc   toStart
    lda     #$ff
    sta     lastBar
    lda     roomStartX
    sta     runnerX
    lda     roomStartX+1
    sta     runnerX+1
    lda     roomStartRow
    sec
    sbc     #1
    jsr     rowTo124            ; (row - 1) * 16
    sta     runnerY+1
    lda     tempZP
    sta     runnerY
    sec
    sbc     #1                  ; just above it, so findFloor finds it
    sta     prevY
    lda     runnerY+1
    sbc     #0
    sta     prevY+1
    jmp     findFloor           ; tail call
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
; Count the taps while each paddle's timer is still running, so paddleTaps
; ends as 0 = left, 1 = middle, 2 = right, and paddleTapsY as 0 = up, 1 =
; middle, 2 = down. Keeps X and Y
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
    lda     GC1
    bpl     :+
    inc     paddleTapsY
:
    rts
.endproc

;-----------------------------------------------------------------------------
; readInput
;
; Read what is held into inputState. Pressing jump (not holding it) starts
; jumpBuffer, so it still counts if he can't jump until a little later
;-----------------------------------------------------------------------------
.proc   readInput
    lda     jumpBuffer
    beq     :+
    dec     jumpBuffer
:
    bit     onTitle             ; the title screen: the demo's, not the player's
    bpl     player
    lda     demoHeld
    and     #DEMO_INPUTS
    jmp     held
player:
    lda     BUTTON0
    and     #$80
    lsr                         ; INPUT_JUMP
    sta     tempZP
    lda     BUTTON1
    eor     #$80                ; held = walk
    and     #INPUT_RUN          ; bit 7
    ora     tempZP
    ora     keyDir
    bit     joystickFound
    bpl     held                ; no joystick: ignore the paddle
    ldx     paddleTaps
    ora     paddleInput,x
    ldx     paddleTapsY
    ora     paddleInputY,x
held:
    tax
    and     #INPUT_JUMP
    beq     :+
    bit     inputState          ; last time's INPUT_JUMP
    bvs     :+
    lda     #JUMP_BUFFER
    sta     jumpBuffer
:
    stx     inputState
    rts

paddleInput:
    .byte   INPUT_LEFT, 0, INPUT_RIGHT
paddleInputY:
    .byte   INPUT_UP, 0, INPUT_DOWN
.endproc

;-----------------------------------------------------------------------------
; readDirection
;
; A = DIR_*: which way he is being pushed, compared to the way he faces.
; Forward is DIR_NONE when he's already at that side of the screen, too close
; to a box, or walking and at the edge of the floor
; Keeps X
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
    jsr     findBox             ; (keeps X)
    bit     inputState          ; INPUT_RUN
    bmi     run
    jsr     atEdge              ; (keeps X)
    bcs     none
    lda     #BOX_WALK
    cmp     boxDist
    lda     #0
    sbc     boxDist+1
    bcs     none
    bcc     clear               ; always
run:
    lda     boxDist
    cmp     #<BOX_RUN
    lda     boxDist+1
    sbc     #>BOX_RUN
    bcc     none
clear:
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

    lda     lateJump            ; just ran off an edge?
    beq     :+
    dec     lateJump
    ldx     #MOVE_RUN
    lda     jumpBuffer
    jne     startJump
:
    lda     grabDelay           ; let go of a rope?
    beq     :+
    lda     inputState
    and     #INPUT_UP|INPUT_DOWN
    bne     :+                  ; not until these are released
    dec     grabDelay
:
    bit     dropState
    bpl     :+
    lda     moveIndex
    cmp     #MOVE_KICK          ; kicking off a wall: nothing to catch yet
    beq     keep
    jsr     tryBar
    bcs     keep
    lda     #GRAB_AIR
    jsr     tryGrab
    bcs     keep
    jsr     tryLedge
    bcs     keep
    jmp     tryKick             ; tail call: nothing else to do in the air
:
    ldy     #STEP_HOLD
    lda     (stepPtr),y
    bpl     keep                ; not STEP_EXIT

    ldx     moveIndex
    bit     cheerPending        ; reached the exit: stop, then cheer
    bpl     notCheering
    cpx     #MOVE_RUN
    bne     notRunning
    ldx     #MOVE_STOP
    jmp     changeMove
notRunning:
    cpx     #MOVE_WALK
    jeq     stand
    cpx     #MOVE_STAND
    jeq     startCheer
    cpx     #MOVE_IDLE
    jeq     startCheer
    cpx     #MOVE_IDLE2
    jeq     startCheer
    rts                         ; (until this move ends: moveEnded)
notCheering:
    lda     jumpBuffer
    jne     startJump
    lda     #GRAB_FLOOR
    jsr     tryGrab
    bcs     keep
    ldx     moveIndex
    jsr     tryLedgeJump        ; (keeps X if not)
    bcs     keep
    jsr     tryLower            ; (keeps X if not)
    bcs     keep
    jsr     readDirection       ; (keeps X)
    cmp     #DIR_FORWARD
    beq     forward
    bcs     back

    ; Nothing held (or at the side): stop
    cpx     #MOVE_WALK
    jeq     stand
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
    bit     soundImportant
    bmi     :+
    lda     #0
    sta     soundTicks
:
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
    bit     cheerPending
    jmi     startCheer
    lda     #0
    sta     idleCount
    ldx     #MOVE_STAND
    jmp     changeMove          ; tail call
.endproc

;-----------------------------------------------------------------------------
; startJump
;
; X = the current move. Heading for a box: vault it. Running at a wall: run up
; it. Running: take off right away. Otherwise crouch first, then animate calls
; takeOff
;-----------------------------------------------------------------------------
.proc   startJump
    lda     #0
    sta     jumpBuffer
    sta     lateJump
    sta     ledgeGlide
    bit     dropState
    bmi     :+                  ; a late jump
    jsr     checkVault          ; (keeps X)
    bcs     startVault
    jsr     tryWallRun          ; (keeps X if not)
    bcs     done
    jsr     tryMantle           ; (keeps X if not)
    bcc     :+
done:
    rts
:
    cpx     #MOVE_RUN
    beq     running
    ldx     #MOVE_JUMP
    jmp     changeMove          ; tail call
running:
    ldx     #MOVE_RJUMP
    ldy     #<-RJUMP_SPEED
    lda     #RJUMP_FORWARD
    jmp     leaveFloor
.endproc

.proc   takeOff
    ldx     #MOVE_JUMP
    ldy     #<-JUMP_SPEED
    lda     ledgeGlide          ; 0 unless jumping at a wall
    jmp     leaveFloor
.endproc

;-----------------------------------------------------------------------------
; checkVault
;
; Carry set if he's running or being pushed toward a box and it's close
; enough to vault, with boxDist set. X = the current move. Keeps X
;-----------------------------------------------------------------------------
.proc   checkVault
    cpx     #MOVE_RUN
    beq     look
    lda     #INPUT_RIGHT
    bit     facing
    bpl     :+
    lda     #INPUT_LEFT
:
    and     inputState
    beq     no
look:
    jsr     findBox             ; (keeps X)
    ldy     boxFound            ; a box, not a wall?
    lda     floorBase,y
    sec
    sbc     floorRow,y
    cmp     #BOX_HEIGHT
    bne     no
    lda     #<VAULT_RANGE
    cmp     boxDist
    lda     #>VAULT_RANGE
    sbc     boxDist+1
    rts
no:
    clc
    rts
.endproc

;-----------------------------------------------------------------------------
; startVault
;
; boxDist = distance to the box
;-----------------------------------------------------------------------------
.assert VAULT_FRAMES = 8, error, "startVault divides by 8"

.proc   startVault
    lda     boxDist
    sec
    sbc     #VAULT_PLANT_X
    sta     vaultSpeed
    lda     boxDist+1
    sbc     #0                  ; can be negative: he starts closer than that
    .repeat 3
    cmp     #$80                ; keep the sign
    ror
    ror     vaultSpeed
    .endrepeat

    clc                         ; what the skipped step would have done
    lda     vaultSteps+STEP_DY
    adc     runnerY
    sta     runnerY
    lda     vaultSteps+STEP_DY+1
    adc     runnerY+1
    sta     runnerY+1
    ldx     #MOVE_VAULT
    lda     #VAULT_TAKEOFF
    jmp     joinMove            ; tail call
.endproc

;-----------------------------------------------------------------------------
; inVaultDive
;
; Carry clear if he's in the vault but his hands aren't on the box yet
;-----------------------------------------------------------------------------
.proc   inVaultDive
    lda     moveIndex
    cmp     #MOVE_VAULT
    bne     no
    lda     stepIndex
    cmp     #VAULT_PLANT
    rts
no:
    sec
    rts
.endproc

;-----------------------------------------------------------------------------
; moveVault
;
; Every game frame: if he's in the vault's dive, move forward by vaultSpeed
; (signed)
;-----------------------------------------------------------------------------
.proc   moveVault
    jsr     inVaultDive
    bcs     done
    lda     vaultSpeed
    bit     facing
    bpl     :+
    eor     #$ff                ; negate (carry clear)
    adc     #1
:
    ldx     #0
    cmp     #$80
    bcc     :+
    dex
:
    clc
    adc     runnerX
    sta     runnerX
    txa
    adc     runnerX+1
    sta     runnerX+1
done:
    rts
.endproc

; X = move, Y = fallSpeed, A = airSpeed
.proc   leaveFloor
    sta     airSpeed
    sty     fallSpeed
    lda     #DROP_FALLING
    sta     dropState
    lda     #JUMP_TAKEOFF
    jmp     joinMove
.endproc

;-----------------------------------------------------------------------------
; runOff
;
; He just ran off the edge of a floor. If jump was pressed but he wasn't at a
; step that allows it yet, jump now. Otherwise keep going and fall, but he can
; still jump for a moment (chooseMove)
;-----------------------------------------------------------------------------
.proc   runOff
    ldx     #MOVE_RUN
    lda     jumpBuffer
    jne     startJump
    sta     fallSpeed           ; 0
    lda     #LATE_JUMP
    sta     lateJump
    lda     #RUNOFF_FORWARD
    sta     airSpeed
    lda     #DROP_FALLING
    sta     dropState
    ldx     #MOVE_RJUMP
    lda     #RUNOFF_STEP
    jmp     joinMove            ; tail call
.endproc

;-----------------------------------------------------------------------------
; landed
;
; He just reached the floor (from fall). Moving forward he runs on if that's
; still held, or else stops there
;-----------------------------------------------------------------------------
.proc   landed
    lda     #$ff                ; bars can be caught again
    sta     lastBar
    lda     #DROP_NONE
    sta     dropState
    sta     ledgeJump
    sta     crouching

    ; How far? (A = rows past LONG_DROP)
    lda     runnerY
    sec
    sbc     fallTop
    sta     tempZP
    lda     runnerY+1
    sbc     fallTop+1
    sta     temp2ZP
    lda     tempZP
    sec
    sbc     #<LONG_DROP
    sta     tempZP
    lda     temp2ZP
    sbc     #>LONG_DROP
    bcc     short
    .repeat 4
    lsr
    ror     tempZP
    .endrepeat
    lda     tempZP

    ; Long: roll with down held, or crouch
    pha
    lda     inputState
    and     #INPUT_DOWN
    beq     crouch
    jsr     rollRoom
    bcc     noRoom
    pla
    jmp     roll
crouch:
    pla
    lsr                         ; one game frame for every 2 rows
    clc
    adc     #CROUCH_FRAMES
    bcs     :+
    cmp     #CROUCH_MAX
    bcc     :++
:
    lda     #CROUCH_MAX
:
    pha
    lda     #$80
    sta     crouching
    ldx     #MOVE_ROLL
    lda     #ROLL_IMPACT
    jsr     joinMove
    pla
    sta     poseTimer
    ldx     #SND_THUD
    jmp     playSound           ; tail call
roll:
    ldx     #MOVE_ROLL
    lda     #ROLL_IMPACT
    jsr     joinMove
    ldx     #SND_LAND
    jmp     playSound           ; tail call
noRoom:
    pla

short:
    ldx     #MOVE_LAND
    lda     airSpeed
    beq     change
    jsr     readDirection       ; (keeps X)
    cmp     #DIR_FORWARD
    bne     stop
    bit     inputState          ; INPUT_RUN
    bpl     stop
    ldx     #MOVE_RLAND
change:
    jmp     changeMove          ; tail call
stop:
    ldx     #MOVE_RJUMP
    lda     #RJUMP_LAND
    jmp     joinMove
.endproc

;-----------------------------------------------------------------------------
; rollRoom
;
; Carry set if there's ROLL_ROOM of clear floor in front of him: no box and
; no edge
;-----------------------------------------------------------------------------
.proc   rollRoom
    jsr     findBox
    lda     boxDist
    cmp     #<ROLL_ROOM
    lda     boxDist+1
    sbc     #>ROLL_ROOM
    bcc     done
    ldy     floorIndex
    bit     facing
    bmi     left
    lda     floorWalkRightLo,y
    sec
    sbc     runnerX
    tax
    lda     floorWalkRightHi,y
    sbc     runnerX+1
    jmp     compare
left:
    lda     runnerX
    sec
    sbc     floorWalkLeftLo,y
    tax
    lda     runnerX+1
    sbc     floorWalkLeftHi,y
compare:
    bmi     no
    cpx     #<ROLL_ROOM
    sbc     #>ROLL_ROOM
done:
    rts
no:
    clc
    rts
.endproc

;-----------------------------------------------------------------------------
; endCrouch
;
; The crouch after a long drop is over: stand up
;-----------------------------------------------------------------------------
.proc   endCrouch
    lda     #0
    sta     crouching
    ldx     #MOVE_LAND
    lda     #1                  ; its Stand
    jmp     joinMove            ; tail call
.endproc

;-----------------------------------------------------------------------------
; moveEnded
;
; X = the move that just finished its last step: choose the next one
;-----------------------------------------------------------------------------
.proc   moveEnded
    cpx     #MOVE_KICK          ; the Push is over (kick.asm)
    jeq     kicked
    bit     dropState
    bmi     falling
    cpx     #MOVE_LACHE         ; swung back with no press
    jeq     dropOff
    cpx     #MOVE_TURN
    beq     turned
    cpx     #MOVE_PIVOT
    beq     turned
    cpx     #MOVE_STAND
    jeq     standing
    cpx     #MOVE_IDLE
    jeq     idle
    cpx     #MOVE_IDLE2
    jeq     idle
    cpx     #MOVE_RLAND
    beq     runOn
    cpx     #MOVE_VAULT
    beq     vaulted
    cpx     #MOVE_ROLL          ; it ends on the run's Down too
    beq     vaulted
    cpx     #MOVE_CLIMB
    jeq     climbed
    cpx     #MOVE_MANTLE
    jeq     climbed
    cpx     #MOVE_LOWER
    jeq     lowered
    cpx     #MOVE_WALK
    beq     again
    cpx     #MOVE_RUN
    jne     stand               ; stop, land, rjump
again:
    jmp     changeMove          ; go round again

falling:
    ldx     #MOVE_FALL          ; until he lands
    bne     again               ; always

; Carry on if it's still held, or else brake
vaulted:
    jsr     readDirection
    cmp     #DIR_FORWARD
    bne     brake
    bit     inputState          ; INPUT_RUN
    jpl     startWalk
    ldx     #MOVE_RUN
    lda     #RUN_AFTER_VAULT
    jmp     joinMove
brake:
    ldx     #MOVE_STOP
    bne     again               ; always

runOn:
    ldx     #MOVE_RUN
    lda     #RUN_AFTER_LAND
    jmp     joinMove

; Now facing the other way. Carry on that way if it's still held
turned:
    lda     facing
    eor     #FACE_LEFT
    sta     facing
    jsr     readDirection       ; (keeps X)
    cmp     #DIR_FORWARD
    jne     stand
    bit     inputState          ; INPUT_RUN
    jpl     startWalk
    cpx     #MOVE_TURN
    jne     startRun
    ldx     #MOVE_RUN
    lda     #RUN_AFTER_TURN
    jmp     joinMove

standing:
    bit     cheerPending
    jmi     startCheer
    inc     idleCount
    lda     idleCount
    cmp     #IDLE_WAIT
    bcs     idle
    jmp     changeMove          ; keep standing

; Either idle at random. Both start standing still: make that last 2 to 6
; seconds
idle:
    bit     cheerPending
    jmi     startCheer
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
; startCheer
;
; At the exit (cheerPending, set by updateCourse): cheer, then stand. Steps
; that run or walk stop first (chooseMove), and anything else waits until its
; move ends
;-----------------------------------------------------------------------------
.proc   startCheer
    lda     #0
    sta     cheerPending
    ldx     #MOVE_CHEER
    jmp     changeMove          ; tail call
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
playRoom:       .byte   ROOM_PLAY       ; the room to play (ROOM_*: "play" in levels.json)
paddleTaps:     .byte   0               ; 0 = left, 1 = middle, 2 = right
paddleTapsY:    .byte   0               ; 0 = up, 1 = middle, 2 = down
keyDir:         .byte   0               ; INPUT_LEFT / RIGHT / UP / DOWN
inputState:     .byte   0               ; INPUT_*
jumpBuffer:     .byte   0               ; game frames left to use a press
vaultSpeed:     .byte   0               ; 1/16 pixels a game frame, signed
lateJump:       .byte   0               ; game frames left to jump after running off
idleCount:      .byte   0
cheerPending:   .byte   0               ; bit 7: reached the exit, cheer next
crouching:      .byte   0               ; bit 7: after a long drop (MOVE_ROLL)
fallTop:        .word   0               ; highest point (12.4) since leaving the floor
randomSeed:     .byte   $a5
