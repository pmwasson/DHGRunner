;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Best times on disk: the file RUNNER.DATA, next to the game (the ProDOS prefix)
;
; Read once at the start (loadTimes). Written (saveTimes) when a screen opens
; and when quitting, if a best time has changed since (timesDirty): not while
; he's moving, as the drive would make him stutter.
;
; The file: a count, then that many records of a fingerprint (2 bytes) and a
; time (2 bytes, game frames). The fingerprints are exportLevels.py's: each
; room's from its data, so adding or moving rooms keeps the times, and a room
; that changes starts afresh; each course's from its rooms. Records that match
; nothing are dropped. If anything goes wrong (no file, a write-protected
; disk), the times just aren't kept.
;-----------------------------------------------------------------------------

CMD_CREATE      = $C0
CMD_OPEN        = $C8
CMD_READ        = $CA
CMD_WRITE       = $CB
CMD_CLOSE       = $CC
CMD_SET_EOF     = $D0

TIMES_DATA      = AUX_COPY+$100 ; the file's bytes (main, free: see room.asm)
TIMES_SIZE      = $200
TIMES_BUFFER    = $1C00         ; ProDOS's buffer for it (1K, page aligned)
.assert ROOM_RAM_END <= TIMES_DATA, error, "the room runs into the times"
.assert (ROOM_COUNT+4)*4+1 <= TIMES_SIZE, error, "too many rooms for the times file"

.segment "CODE"

;-----------------------------------------------------------------------------
; loadTimes
;
; The best times from the file, if there is one
;-----------------------------------------------------------------------------
.proc   loadTimes
    jsr     MLI
    .byte   CMD_OPEN
    .word   openParams
    jcs     done
    lda     openRef
    sta     readRef
    sta     closeRef
    jsr     MLI
    .byte   CMD_READ
    .word   readParams
    php
    jsr     MLI
    .byte   CMD_CLOSE
    .word   closeParams
    plp
    jcs     done

    lda     #0                  ; is it all there? 1 + count * 4 bytes
    sta     temp2ZP
    lda     TIMES_DATA
    sta     recordsLeft
    asl
    rol     temp2ZP
    asl
    rol     temp2ZP
    ora     #1
    sta     tempZP
    lda     readCount
    cmp     tempZP
    lda     readCount+1
    sbc     temp2ZP
    bcc     done                ; too short: not ours

    lda     #<(TIMES_DATA+1)
    sta     roomPtr
    lda     #>(TIMES_DATA+1)
    sta     roomPtr+1
recordLoop:
    lda     recordsLeft
    beq     done
    dec     recordsLeft
    ldy     #3
:
    lda     (roomPtr),y
    sta     record,y
    dey
    bpl     :-
    ldx     #ROOM_COUNT-1       ; the rooms it's for (there could be two the same)
roomLoop:
    lda     roomIdLo,x
    cmp     record
    bne     :+
    lda     roomIdHi,x
    cmp     record+1
    bne     :+
    lda     record+2
    sta     bestLo,x
    lda     record+3
    sta     bestHi,x
:
    dex
    bpl     roomLoop
    ldx     #COURSE_COUNT-1     ; or the course
courseLoop:
    lda     courseIdLo,x
    cmp     record
    bne     :+
    lda     courseIdHi,x
    cmp     record+1
    bne     :+
    lda     record+2
    sta     courseBestLo,x
    lda     record+3
    sta     courseBestHi,x
:
    dex
    bpl     courseLoop
    jsr     nextRecord
    jmp     recordLoop
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; saveTimes
;
; Write the file if a best time has changed since it was last written
;-----------------------------------------------------------------------------
.proc   saveTimes
    bit     timesDirty
    bmi     :+
    rts
:
    lda     #0
    sta     timesDirty          ; (even if it fails: no trying every time)
    sta     TIMES_DATA
    lda     #<(TIMES_DATA+1)
    sta     roomPtr
    lda     #>(TIMES_DATA+1)
    sta     roomPtr+1

    ldx     #0                  ; every room with a time
roomLoop:
    lda     bestLo,x
    sta     record+2
    lda     bestHi,x
    sta     record+3
    lda     roomIdLo,x
    sta     record
    lda     roomIdHi,x
    sta     record+1
    jsr     putRecord
    inx
    cpx     #ROOM_COUNT
    bne     roomLoop
    ldx     #0                  ; and every course
courseLoop:
    lda     courseBestLo,x
    sta     record+2
    lda     courseBestHi,x
    sta     record+3
    lda     courseIdLo,x
    sta     record
    lda     courseIdHi,x
    sta     record+1
    jsr     putRecord
    inx
    cpx     #COURSE_COUNT
    bne     courseLoop

    lda     roomPtr             ; its size
    sec
    sbc     #<TIMES_DATA
    sta     writeRequest
    sta     eofSize
    lda     roomPtr+1
    sbc     #>TIMES_DATA
    sta     writeRequest+1
    sta     eofSize+1

    jsr     MLI                 ; (already there is fine)
    .byte   CMD_CREATE
    .word   createParams
    jsr     MLI
    .byte   CMD_OPEN
    .word   openParams
    bcs     done
    lda     openRef
    sta     writeRef
    sta     eofRef
    sta     closeRef
    jsr     MLI
    .byte   CMD_WRITE
    .word   writeParams
    jsr     MLI                 ; (in case it was longer)
    .byte   CMD_SET_EOF
    .word   eofParams
    jsr     MLI
    .byte   CMD_CLOSE
    .word   closeParams
done:
    rts
.endproc

; record (if it has a time) at roomPtr, counted in the file's first byte.
; Keeps X
.proc   putRecord
    lda     record+2
    and     record+3
    cmp     #$ff
    bne     :+
    rts                         ; no time
:
    ldy     #3
:
    lda     record,y
    sta     (roomPtr),y
    dey
    bpl     :-
    inc     TIMES_DATA
    ; fall through
.endproc

.proc   nextRecord
    lda     roomPtr
    clc
    adc     #4
    sta     roomPtr
    bcc     done
    inc     roomPtr+1
done:
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables and MLI parameters
;-----------------------------------------------------------------------------

timesDirty:     .byte   0               ; bit 7: a best time to save
recordsLeft:    .byte   0
record:         .byte   0,0,0,0         ; fingerprint, time

timesName:      .byte   11,"RUNNER.DATA"

createParams:   .byte   7
                .word   timesName
                .byte   $C3             ; read, write, rename, destroy
                .byte   $06             ; BIN
                .word   TIMES_DATA      ; (aux type: its load address)
                .byte   1               ; a seedling file
                .word   0,0             ; date and time: now
openParams:     .byte   3
                .word   timesName
                .word   TIMES_BUFFER
openRef:        .byte   0
readParams:     .byte   4
readRef:        .byte   0
                .word   TIMES_DATA
                .word   TIMES_SIZE
readCount:      .word   0
writeParams:    .byte   4
writeRef:       .byte   0
                .word   TIMES_DATA
writeRequest:   .word   0
                .word   0
eofParams:      .byte   2
eofRef:         .byte   0
eofSize:        .byte   0,0,0
closeParams:    .byte   1
closeRef:       .byte   0
