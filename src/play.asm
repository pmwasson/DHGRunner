;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Playing a course or practicing a room, and the times
;
; A course (from the menu) plays its rooms in order. Each starts with its
; number and name on the bottom line. At the exit: the jingle and the cheer,
; then after NEXT_DELAY the next room (a button, Space or Return goes on at
; once). After the last, the results (menu.asm). Practice (from the room
; selection) stays in the room after the exit, with PRESS ESC TO END on the
; bottom line the first time, taken away when he steps on the plate again.
;
; A room's time is the timer's run (from the plate to the exit) in game frames,
; shown in seconds and hundredths (hundredths: a table for the 30 frames of a
; second). Best times, each room's and each course's total, are kept in memory
; (not on disk yet): a course run, practice and the test room all count.
;-----------------------------------------------------------------------------

MODE_FREE       = 0             ; playRoom on its own (the tests, Tab back from
                                ; the viewer): stays after the exit, no line
MODE_COURSE     = 1
MODE_PRACTICE   = 2

NEXT_DELAY      = 30            ; game frames after the cheer
MAX_COURSE_ROOMS = 12           ; exportLevels.py checks

.segment "CODE"

;-----------------------------------------------------------------------------
; startCourse
;
; Play course A from its first room. Doesn't return
;-----------------------------------------------------------------------------
.proc   startCourse
    sta     courseNumber
    jsr     loadCourseList
    lda     #MODE_COURSE
    sta     playMode
    lda     #0
    sta     courseStep
    ; fall through
.endproc

; Play room courseStep of the course, or show the results after the last
.proc   courseRoom
    ldx     courseStep
    cpx     courseCount
    bcc     :+
    jmp     resultsScreen
:
    lda     courseRooms,x
    jsr     enterRoom
    jsr     roomText            ; the room's own text (the tutorial's)
    bne     done
    lda     roomFlags           ; or on the bottom line, its number and name
    bpl     done
    lda     #0
    sta     bufPos
    lda     courseStep
    clc
    adc     #1
    sta     num
    lda     #0
    sta     num+1
    jsr     putNumber
    lda     #' '
    jsr     putChar
    ldx     roomIndex
    jsr     putRoomName
    lda     #<textBuffer
    ldx     #>textBuffer
    jsr     startLine
done:
    jmp     restartLoop
.endproc

;-----------------------------------------------------------------------------
; startPractice
;
; Practice room A. Doesn't return
;-----------------------------------------------------------------------------
.proc   startPractice
    pha
    lda     #MODE_PRACTICE
    sta     playMode
    lda     #0
    sta     escShown
    pla
    jsr     enterRoom
    jsr     roomText            ; the room's own text (the tutorial's)
    jmp     restartLoop
.endproc

;-----------------------------------------------------------------------------
; roomText
;
; Type out the room's own text, if it has some (Z clear if it did)
;-----------------------------------------------------------------------------
.proc   roomText
    ldx     roomIndex
    lda     roomTextLo,x
    ldy     roomTextHi,x
    beq     done
    jsr     auxCopy             ; (from aux)
    lda     #<AUX_COPY
    ldx     #>AUX_COPY
    jsr     startLines
    lda     #1                  ; (Z clear)
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; enterRoom
;
; Start room A, drawn afresh. A button held to get here doesn't count as a jump
;-----------------------------------------------------------------------------
.proc   enterRoom
    sta     playRoom
    pha
    lda     #0
    sta     onTitle
    sta     roomDone
    lda     #$80
    sta     playing
    lda     #1
    sta     newScene
    jsr     resetLine
    pla
    jsr     startRoom
    lda     BUTTON0
    and     #$80
    lsr                         ; INPUT_JUMP: already held
    sta     inputState
    rts
.endproc

;-----------------------------------------------------------------------------
; restartRoom
;
; Space: back to the start of the room (the scenery stays). In a course room
; that's finished, it goes on to the next instead
;-----------------------------------------------------------------------------
.proc   restartRoom
    lda     playMode
    cmp     #MODE_COURSE
    bne     :+
    bit     roomDone
    bpl     :+
    jmp     nextRoom
:
    lda     playRoom
    jmp     startRoom           ; tail call
.endproc

;-----------------------------------------------------------------------------
; courseFrame
;
; Every game frame while playing: after the exit in a course, on to the next
; room when the cheer and NEXT_DELAY are over, or a button is pressed
;-----------------------------------------------------------------------------
.proc   courseFrame
    lda     playMode
    cmp     #MODE_COURSE
    bne     done
    bit     roomDone
    bpl     done
    jsr     freshButton
    bcs     nextRoom
    lda     moveIndex
    cmp     #MOVE_CHEER
    beq     cheering
    bit     cheerPending
    bmi     cheering
    dec     nextWait
    beq     nextRoom
done:
    rts
cheering:
    lda     #NEXT_DELAY
    sta     nextWait
    rts
.endproc

.proc   nextRoom
    inc     courseStep
    jmp     courseRoom
.endproc

;-----------------------------------------------------------------------------
; plateStarted
;
; From updateCourse: the timer has started. In practice, the line goes
;-----------------------------------------------------------------------------
.proc   plateStarted
    lda     playMode
    cmp     #MODE_PRACTICE
    bne     :+
    bit     escShown            ; PRESS ESC TO END away (not a room's text)
    bpl     :+
    jmp     clearLine           ; tail call
:
    rts
.endproc

;-----------------------------------------------------------------------------
; reachedExit
;
; From updateCourse, at the open exit: the time, a best time, and what comes
; next
;-----------------------------------------------------------------------------
.proc   reachedExit
    lda     timeFrames          ; game frames from the plate to here (it
    sec                         ; doesn't count down as it starts, so + 1)
    sbc     timeLeft
    sta     num
    lda     timeFrames+1
    sbc     timeLeft+1
    sta     num+1
    inc     num
    bne     :+
    inc     num+1
:

    ldx     roomIndex           ; a best time?
    ldy     #0
    lda     num
    cmp     bestLo,x
    lda     num+1
    sbc     bestHi,x
    bcs     :+
    lda     num
    sta     bestLo,x
    lda     num+1
    sta     bestHi,x
    lda     #$80
    sta     timesDirty          ; (save.asm)
    jsr     setTick             ; the tick moves to it (course.asm)
    ldy     #$80
:
    lda     playMode
    cmp     #MODE_COURSE
    bne     notCourse
    ldx     courseStep
    lda     num
    sta     runLo,x
    lda     num+1
    sta     runHi,x
    tya
    sta     runRecord,x
    lda     #$80
    sta     roomDone
    jsr     freshButtons        ; a button must be pressed afresh to go on
    lda     #NEXT_DELAY
    sta     nextWait
    rts
notCourse:
    cmp     #MODE_PRACTICE
    bne     done
    bit     escShown            ; only the first time
    bmi     done
    lda     #$80
    sta     escShown
    lda     #<escText
    ldx     #>escText
    jmp     startLine           ; tail call
done:
    rts
.endproc

escText:
    .byte   "PRESS ESC TO END",0

;-----------------------------------------------------------------------------
; loadCourseList
;
; courseRooms = course A's room numbers ($FF after the last), courseCount
;-----------------------------------------------------------------------------
.proc   loadCourseList
    tax
    lda     courseLo,x
    sta     roomPtr
    lda     courseHi,x
    sta     roomPtr+1
    ldy     #0
:
    lda     (roomPtr),y
    sta     courseRooms,y
    cmp     #$ff
    beq     :+
    iny
    bne     :-                  ; always
:
    sty     courseCount
    rts
.endproc

;-----------------------------------------------------------------------------
; Text in textBuffer, from bufPos: putChar (A; keeps Y), putNumber (num in
; decimal), putTime (num game frames as 12.34 seconds; putTime2 as " 2.34"),
; putClock (as 1:02.34),
; putRoomName (room X's name). Each changes num
;-----------------------------------------------------------------------------
.proc   putChar
    stx     putX
    ldx     bufPos
    sta     textBuffer,x
    inc     bufPos
    lda     #0
    sta     textBuffer+1,x      ; (always ended)
    ldx     putX
    rts
.endproc

.proc   putNumber
    lda     #0
    sta     digits
:
    lda     #10
    jsr     divide
    pha
    inc     digits
    lda     num
    ora     num+1
    bne     :-
:
    pla
    ora     #'0'
    jsr     putChar
    dec     digits
    bne     :-
    rts
.endproc

.proc   putTime
    lda     #30                 ; seconds
    jsr     divide
    tax
    lda     hundredths,x
    pha
    jsr     putNumber
point:
    lda     #'.'
    jsr     putChar
    pla
    jmp     putTwo              ; tail call
.endproc

; The same in 2 cells of seconds ( 5.20), for times under 100 seconds (a
; room's: exportLevels.py checks), so they line up
.proc   putTime2
    lda     #30
    jsr     divide
    tax
    lda     hundredths,x
    pha
    lda     num
    cmp     #10
    bcs     :+
    lda     #' '
    jsr     putChar
:
    jsr     putNumber
    jmp     putTime::point      ; tail call
.endproc

.proc   putClock
    lda     #30
    jsr     divide
    tax
    lda     hundredths,x
    pha
    lda     #60
    jsr     divide
    pha                         ; seconds
    jsr     putNumber           ; minutes
    lda     #':'
    jsr     putChar
    pla
    jsr     putTwo
    lda     #'.'
    jsr     putChar
    pla
    ; fall through
.endproc

; A (0..99) as 2 digits
.proc   putTwo
    ldx     #'0'-1
    sec
:
    inx
    sbc     #10
    bcs     :-
    adc     #10+'0'             ; (carry is clear)
    sta     tempZP
    txa
    jsr     putChar
    lda     tempZP
    jmp     putChar             ; tail call
.endproc

; Game frames 0..29 in hundredths of a second, rounded
hundredths:
    .repeat 30, I
    .byte   (I*100+15)/30
    .endrepeat

.proc   putRoomName
    lda     roomNameLo,x        ; (from aux)
    ldy     roomNameHi,x
    jsr     auxCopy
    ldy     #0
:
    lda     AUX_COPY,y
    beq     :+
    jsr     putChar
    iny
    bne     :-                  ; always
:
    rts
.endproc

;-----------------------------------------------------------------------------
; divide
;
; num = num / A, A = the remainder. A is at most 128. Keeps Y
;-----------------------------------------------------------------------------
.proc   divide
    sta     divisor
    lda     #0
    ldx     #16
loop:
    asl     num
    rol     num+1
    rol
    cmp     divisor
    bcc     :+
    sbc     divisor
    inc     num
:
    dex
    bne     loop
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

playMode:       .byte   MODE_FREE
courseNumber:   .byte   0               ; COURSE_* being played
courseStep:     .byte   0               ; its room being played (0 = the first)
courseRooms:    .res    MAX_COURSE_ROOMS+1      ; loadCourseList
courseCount:    .byte   0
roomDone:       .byte   0               ; bit 7: a course room's exit reached
nextWait:       .byte   0               ; game frames to the next room
escShown:       .byte   0               ; bit 7: practice has shown PRESS ESC TO END

bestLo:         .res    ROOM_COUNT, $ff ; game frames ($FFFF: none)
bestHi:         .res    ROOM_COUNT, $ff
courseBestLo:   .res    4, $ff          ; each course's total
courseBestHi:   .res    4, $ff
runLo:          .res    MAX_COURSE_ROOMS        ; this course run's times
runHi:          .res    MAX_COURSE_ROOMS
runRecord:      .res    MAX_COURSE_ROOMS        ; bit 7: a best time

num:            .word   0               ; putNumber, divide
divisor:        .byte   0
digits:         .byte   0
putX:           .byte   0
bufPos:         .byte   0
textBuffer:     .res    LINE_MAX+2      ; (putChar ends it after each)
