;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The title screen
;
; D.H.G. (thin) over RUNNER, both double size, in a big box (the room called
; TITLE in levels.json: its top is a floor right across, its sides thin walls,
; with a rope by each). He stands in it under the R. After PRESS_DELAY,
; "PRESS [ TO START" types itself out along the bottom. After DEMO_FIRST he
; shows some moves on his own (demoScript: the real game, played by a list of
; inputs in place of the joystick), ending back under the R, and again every
; DEMO_AGAIN after that.
;
; The joystick doesn't move him. Either button or any key starts the game,
; apart from Esc (quit) and Tab (the move viewer)
;-----------------------------------------------------------------------------

PRESS_DELAY     = 10*30         ; game frames before "PRESS [ TO START"
PRESS_RATE      = 4             ; game frames a letter
PRESS_COL       = 2             ; cell
PRESS_ROW       = 7             ; the bottom row of cells
DEMO_FIRST      = 20*30         ; game frames before he shows off
DEMO_AGAIN      = 15*30         ; and from the end of that to the next time

; demoScript: pairs of game frames (0 = the end) and what's held (INPUT_*),
; with these too, done once at the start of the pair
DEMO_CHEER      = %00010000     ; cheer (as at the exit: a run stops first)
DEMO_WATCH      = %00100000     ; standing: check his watch now (Idle 2)
DEMO_INPUTS     = INPUT_LEFT|INPUT_RIGHT|INPUT_UP|INPUT_DOWN|INPUT_JUMP|INPUT_RUN
.assert (DEMO_CHEER|DEMO_WATCH) & DEMO_INPUTS = 0, error, "demo flags clash with INPUT_*"

WATCH_WAIT      = 10            ; game frames still before checking his watch

.segment "CODE"

;-----------------------------------------------------------------------------
; startTitle
;
; Show the title screen (setUpScene draws it), idling under the R
;-----------------------------------------------------------------------------
.proc   startTitle
    lda     #$80
    sta     onTitle
    sta     playing
    sta     newScene
    sta     titleButtons        ; as if held: they must be let go first
    lda     #0
    sta     pressShown
    sta     pagePress
    sta     pagePress+1
    sta     demoOn
    sta     demoHeld
    lda     #<PRESS_DELAY
    sta     pressWait
    lda     #>PRESS_DELAY
    sta     pressWait+1
    lda     #PRESS_RATE
    sta     pressTick
    lda     #<DEMO_FIRST
    sta     demoWait
    lda     #>DEMO_FIRST
    sta     demoWait+1
    lda     #ROOM_TITLE
    jsr     startRoom
    ldx     #MOVE_IDLE
    jsr     changeMove
    lda     #60                 ; still for 2 seconds first
    sta     poseTimer
    rts
.endproc

;-----------------------------------------------------------------------------
; startGame
;
; From the title: play. A button held to start doesn't count as a jump
;-----------------------------------------------------------------------------
.proc   startGame
    jsr     startPlaying
    lda     #1
    sta     newScene
    lda     BUTTON0
    and     #$80
    lsr                         ; INPUT_JUMP: already held
    sta     inputState
    rts
.endproc

;-----------------------------------------------------------------------------
; titleFrame
;
; Every game frame on the title screen, before readInput: the buttons, the
; typing, and the demo's input (demoHeld, which readInput uses)
;-----------------------------------------------------------------------------
.proc   titleFrame
    lda     BUTTON0             ; a button pressed (not one still held from
    ora     BUTTON1             ; before) starts the game
    and     #$80
    tax                         ; held now
    lda     titleButtons
    eor     #$80                ; and not last time
    stx     titleButtons
    sta     tempZP
    txa
    and     tempZP
    bpl     :+
    jmp     startGame           ; tail call
:
    ; PRESS [ TO START, a letter at a time, after a while
    lda     pressShown
    cmp     #PRESS_LENGTH
    bcs     demo
    lda     pressWait
    ora     pressWait+1
    beq     typing
    lda     pressWait
    bne     :+
    dec     pressWait+1
:
    dec     pressWait
    jmp     demo
typing:
    dec     pressTick
    bne     demo
    lda     #PRESS_RATE
    sta     pressTick
    inc     pressShown
    ldx     pressShown          ; a click for each letter (not the spaces)
    lda     pressText-1,x
    cmp     #' '
    beq     :+
    ldx     #SND_STEP
    jsr     playSound
:
    lda     #DIRTY_PRESS
    jsr     markPages

demo:
    bit     demoOn
    bmi     running
    lda     demoWait            ; waiting to start
    bne     :+
    dec     demoWait+1
:
    dec     demoWait
    lda     demoWait
    ora     demoWait+1
    bne     done
    lda     #$80
    sta     demoOn
    lda     #0
    sta     demoIndex
    sta     demoCount
running:
    lda     demoCount
    bne     count
    ldy     demoIndex           ; the next pair
    lda     demoScript,y
    beq     ended
    sta     demoCount
    lda     demoScript+1,y
    sta     demoHeld
    iny
    iny
    sty     demoIndex
    lda     demoHeld
    and     #DEMO_CHEER
    beq     :+
    lda     #$80
    sta     cheerPending
:
    lda     demoHeld
    and     #DEMO_WATCH
    beq     count
    lda     moveIndex           ; standing (or about to idle): Idle 2 now
    cmp     #MOVE_STAND
    beq     :+
    cmp     #MOVE_IDLE
    bne     count
:
    ldx     #MOVE_IDLE2
    jsr     changeMove
    lda     #WATCH_WAIT
    sta     poseTimer
count:
    dec     demoCount
done:
    rts
ended:
    lda     #0
    sta     demoOn
    sta     demoHeld
    lda     #<DEMO_AGAIN
    sta     demoWait
    lda     #>DEMO_AGAIN
    sta     demoWait+1
    rts
.endproc

;-----------------------------------------------------------------------------
; drawTitleScreen
;
; From drawScene: the name, on page drawPage (the box is the room)
;-----------------------------------------------------------------------------
.proc   drawTitleScreen
    lda     #2                  ; (font.asm's DrawText comes later)
    sta     textCol
    lda     #1
    sta     textRow
    lda     #FONT_DOUBLE|FONT_THIN
    sta     textStyle
    lda     #<nameDHG
    ldx     #>nameDHG
    jsr     drawText
    lda     #2
    sta     textCol
    inc     textRow
    lda     #FONT_DOUBLE
    sta     textStyle
    lda     #<nameRunner
    ldx     #>nameRunner
    jmp     drawText            ; tail call
nameDHG:
    .byte   "D.H.G.",0
nameRunner:
    .byte   "RUNNER",0
.endproc

;-----------------------------------------------------------------------------
; drawPress
;
; From drawChanges: the next letter of "PRESS [ TO START" on page drawPage (X
; = 0 for page 1, 1 for page 2). One a game frame, as they're slow to draw:
; marks the page again if it has more to catch up. He never gets down there,
; so the saved scenery doesn't need them
;-----------------------------------------------------------------------------
.proc   drawPress
    lda     pagePress,x
    cmp     pressShown
    bcs     done
    inc     pagePress,x
    stx     pressPage
    tay
    clc
    adc     #PRESS_COL
    sta     textCol
    lda     #PRESS_ROW
    sta     textRow
    lda     #0
    sta     textStyle
    lda     pressText,y
    jsr     drawChar
    ldx     pressPage
    lda     pagePress,x
    cmp     pressShown
    bcs     done
    lda     pageDirty,x         ; more to come on this page
    ora     #DIRTY_PRESS
    sta     pageDirty,x
done:
    rts
.endproc

pressText:
    .byte   "PRESS [ TO START"
PRESS_LENGTH    = * - pressText

;-----------------------------------------------------------------------------
; The demo: from the idle under the R, run to the right side and cheer; check
; his watch; run back to the left side and up the rope; leap to the corner of
; the box and climb onto its top; run along it to the far end; lower himself
; over the edge into the box, drop, and run back under the R
;-----------------------------------------------------------------------------
DEMO_R          = INPUT_RIGHT|INPUT_RUN
DEMO_L          = INPUT_LEFT|INPUT_RUN
demoScript:
    .byte   200, DEMO_R                 ; run to the right side (he stops by it)
    .byte   10, DEMO_CHEER
    .byte   90, 0
    .byte   250, DEMO_L                 ; back to the left side,
    .byte   10, 0
    .byte   160, INPUT_UP               ; up the rope to the top
    .byte   6, INPUT_JUMP|INPUT_LEFT    ; leap at the corner
    .byte   2, 0                        ; (up let go, or he can't grab)
    .byte   70, INPUT_UP                ; grab it and climb onto the top
    .byte   40, DEMO_WATCH
    .byte   150, DEMO_R                 ; along the top to the far end (the side
    .byte   150, DEMO_R                 ; of the screen stops him)
    .byte   40, 0
    .byte   30, INPUT_DOWN              ; lower himself over the edge
    .byte   10, 0
    .byte   6, INPUT_DOWN               ; let go
    .byte   90, 0                       ; the long drop's crouch
    .byte   183, DEMO_L                 ; back under the R
    .byte   0
.assert * - demoScript < 256, error, "demoScript: too long"

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------
startOnTitle:   .byte   $80             ; bit 7 (the tests start playing)
onTitle:        .byte   0               ; bit 7: the title screen
titleButtons:   .byte   0               ; bit 7: a button was held last time
pressWait:      .word   0               ; game frames before typing
pressTick:      .byte   0               ; game frames to the next letter
pressShown:     .byte   0               ; letters typed
pagePress:      .byte   0,0             ; letters drawn on each page
pressPage:      .byte   0
demoOn:         .byte   0               ; bit 7: playing demoScript
demoWait:       .word   0               ; game frames before it starts
demoIndex:      .byte   0               ; the next pair
demoCount:      .byte   0               ; game frames left in this one
demoHeld:       .byte   0               ; its INPUT_* (and DEMO_*)
