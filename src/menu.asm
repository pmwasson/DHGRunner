;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; The screens that don't move: the menu, the room selection (practice), a
; course's results and the controls
;
; Each has its own loop (a vertical blank a time, so sounds play) and never
; returns: it ends by starting something, which goes back to the main loop
; (restartLoop) or another screen, with the stack thrown away. They draw on
; page 1 where it can be seen, so text and thumbnails appear one at a time.
;
; Esc goes back a step: game -> menu (a course) or room selection (practice)
; -> menu -> title. On these screens button 1 does the same as Esc. Up/down/
; left/right (arrows or joystick); button 0, Return or Space chooses.
;-----------------------------------------------------------------------------

; menuInput's answers
MENU_UP         = 1
MENU_DOWN       = 2
MENU_LEFT       = 3
MENU_RIGHT      = 4
MENU_SELECT     = 5
MENU_BACK       = 6
MENU_OTHER      = 7             ; any other key

; freshButtons, buttonsHeld
BUTTON_0        = %10000000
BUTTON_1        = %01000000

; The joystick, read by timing both paddles together (readStick): about 27
; cycles a count, so the middle is about 52 and the ends 0 and 104
STICK_LOOPS     = 128
STICK_LOW       = 26            ; below: up or left (about 70 of PREAD's 255)
STICK_HIGH      = 76            ; above: down or right (about 190)
REPEAT_FIRST    = 24            ; vertical blanks held before it repeats
REPEAT_NEXT     = 8             ; and between repeats

; The menu
MENU_COL        = 6             ; cells
MENU_ROW        = 8-MENU_ITEMS  ; the items end on the bottom row
MENU_LINE       = (23+MENU_ROW*24)/2    ; the line across, halfway from the
                                ; title's last row (19) to the items' first
CURSOR_COL      = 4
ACTION_PRACTICE = $80           ; menuAction: these, or a course
ACTION_CONTROLS = $81
ACTION_QUIT     = $82

; The room selection: a page of 3 tiles across, each a thumbnail at 1/4 size
; (140 x 48 at most) inside where the frame round the chosen room goes
PAGE_ROOMS      = 3
TILE_TOP        = 68            ; (rows 2 to 5 of cells)
TILE_STEP       = 161           ; tiles across
TILE_LEFT       = 43
THUMB_X         = 6             ; from the tile's top left
THUMB_Y         = 4
FRAME_W         = 152           ; the frame: the tile's edge
FRAME_H         = 56
TILE_CELL_ROW   = 2             ; the rows of cells the tiles are in
TILE_CELL_ROWS  = 4
PAGE_ARROW_ROW  = 3             ; < and > for more rooms that way
ROOMS_LINE_TOP  = 55            ; the lines across, between the course, its
ROOMS_LINE_BOTTOM = 136         ; rooms and the chosen room (13 rows from the frame)

.segment "CODE"

;-----------------------------------------------------------------------------
; menuScreen
;-----------------------------------------------------------------------------
.proc   menuScreen
    ldx     #$ff
    txs
    jsr     screenStart
    DrawText nameText, 4, 0, 0
    jsr     menuLine
    ldx     #0
itemLoop:
    stx     menuItem
    jsr     itemEnabled
    lda     #FONT_THIN|FONT_DOTS
    bcc     :+
    lda     #0
:
    sta     textStyle
    lda     #MENU_COL
    sta     textCol
    txa
    clc
    adc     #MENU_ROW
    sta     textRow
    lda     itemLo,x
    pha
    lda     itemHi,x
    tax
    pla
    jsr     drawText
    ldx     menuItem
    inx
    cpx     #MENU_ITEMS
    bne     itemLoop

    ldx     menuCursor          ; on something that can be chosen
    jsr     itemEnabled
    bcs     :+
    ldx     #$ff
    jsr     nextItem
    stx     menuCursor
:
    jsr     drawCursor

loop:
    jsr     waitVBL
    jsr     menuInput
    ldx     menuCursor
    cmp     #MENU_UP
    beq     up
    cmp     #MENU_DOWN
    beq     down
    cmp     #MENU_SELECT
    beq     select
    cmp     #MENU_BACK
    bne     loop
    jsr     startTitle
    jmp     restartLoop

up:
    dex
    bmi     loop
    jsr     itemEnabled
    bcc     up
    bcs     move                ; always
down:
    jsr     nextItem
    bcc     loop
move:
    txa
    pha
    lda     #CURSOR_COL         ; take the cursor away
    sta     textCol
    lda     menuCursor
    clc
    adc     #MENU_ROW
    sta     textRow
    lda     #1
    jsr     clearText
    pla
    sta     menuCursor
    jsr     drawCursor
    ldx     #SND_STEP
    jsr     playSound
    jmp     loop

select:
    ldx     #SND_HAND
    jsr     playSound
    ldx     menuCursor
    lda     menuAction,x
    bmi     :+
    jmp     startCourse
:
    cmp     #ACTION_PRACTICE
    bne     :+
    jmp     roomScreen
:
    cmp     #ACTION_CONTROLS
    bne     :+
    jmp     controlsScreen
:
    jmp     quit                ; back to ProDOS

; The cursor at menuCursor (and textCol, textRow there)
drawCursor:
    lda     #CURSOR_COL
    sta     textCol
    lda     menuCursor
    clc
    adc     #MENU_ROW
    sta     textRow
    lda     #0
    sta     textStyle
    lda     #'>'
    jmp     drawChar
.endproc

; X = the next item after X that can be chosen, carry set; carry clear if
; there's none
.proc   nextItem
:
    inx
    cpx     #MENU_ITEMS
    bcs     none
    jsr     itemEnabled
    bcc     :-
    rts
none:
    clc
    rts
.endproc

; Carry set if menu item X can be chosen: a course with rooms, practice if
; any of its courses has some. Keeps X
.proc   itemEnabled
    stx     itemX
    lda     menuAction,x
    bmi     special
    jsr     courseHasRooms
    ldx     itemX
    rts
special:
    cmp     #ACTION_PRACTICE
    bne     yes
    ldy     #PRACTICE_COURSES-1
:
    lda     practiceCourses,y
    jsr     courseHasRooms
    bcs     done
    dey
    bpl     :-
done:
    ldx     itemX
    rts
yes:
    sec
    ldx     itemX
    rts
.endproc

; Carry set if course A has any rooms. Keeps Y
.proc   courseHasRooms
    tax
    lda     courseLo,x
    sta     roomPtr
    lda     courseHi,x
    sta     roomPtr+1
    sty     tempZP
    ldy     #0
    lda     (roomPtr),y
    ldy     tempZP
    cmp     #$ff
    beq     :+
    sec
    rts
:
    clc
    rts
.endproc

nameText:       .byte   "D.H.G.RUNNER",0
itemLo:
    .byte   <tutorialName, <standardName, <expertName, <practiceText, <controlsText, <quitText
.if DEVELOPMENT
    .byte   <testName
.endif
itemHi:
    .byte   >tutorialName, >standardName, >expertName, >practiceText, >controlsText, >quitText
.if DEVELOPMENT
    .byte   >testName
.endif
menuAction:
    .byte   COURSE_TUTORIAL, COURSE_STANDARD, COURSE_EXPERT, ACTION_PRACTICE, ACTION_CONTROLS, ACTION_QUIT
.if DEVELOPMENT
    .byte   COURSE_TEST                 ; development only
.endif
MENU_ITEMS      = * - menuAction
practiceText:   .byte   "PRACTICE",0
controlsText:   .byte   "CONTROLS",0
quitText:       .byte   "QUIT",0

; The courses the room selection goes through, in order
practiceCourses:
    .byte   COURSE_TUTORIAL, COURSE_STANDARD, COURSE_EXPERT
.if DEVELOPMENT
    .byte   COURSE_TEST
.endif
PRACTICE_COURSES = * - practiceCourses

; A line right across the screen under the title (the user's choice)
.proc   menuLine
    lda     #MENU_LINE
    ; fall through
.endproc

; A line right across the screen on row A
.proc   screenLine
    tay
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
    ldy     #39
    lda     #$7f                ; 7 pixels a byte, in both banks
:
    sta     (screenPtr),y
    sta     RAMWRTON
    sta     (screenPtr),y
    sta     RAMWRTOFF
    dey
    bpl     :-
    rts
.endproc

;-----------------------------------------------------------------------------
; roomScreen
;
; Practice: a course's name and best total at the top, a page of 3 of its rooms
; as thumbnails, the chosen one framed, and its number, name and best time at
; the bottom. Left and right go from room to room (and page to page), up and
; down from course to course. < > ^ and the down arrow show where there's more
;-----------------------------------------------------------------------------
.proc   roomScreen
    ldx     #$ff
    txs
    jsr     screenStart
    ldx     selCourse           ; a course with rooms
    lda     practiceCourses,x
    jsr     courseHasRooms
    bcs     cleared
    jsr     courseAfter
    jmp     cleared

drawAll:
    jsr     clearPage1
cleared:
    ldx     selCourse
    lda     practiceCourses,x
    jsr     loadCourseList
    lda     selRoom             ; (it may have been in a longer course)
    cmp     courseCount
    bcc     :+
    ldx     courseCount
    dex
    stx     selRoom
:
    jsr     drawCourse
    jmp     drawPage

newPage:
    jsr     clearTiles
drawPage:
    jsr     drawTiles
    jsr     drawFrame
    jsr     drawInfo

loop:
    jsr     waitVBL
    jsr     menuInput
    ldx     selRoom
    cmp     #MENU_LEFT
    beq     left
    cmp     #MENU_RIGHT
    beq     right
    cmp     #MENU_UP
    beq     up
    cmp     #MENU_DOWN
    beq     down
    cmp     #MENU_SELECT
    beq     select
    cmp     #MENU_BACK
    bne     loop
    jmp     menuScreen

left:
    dex
    bmi     loop                ; the first room
    cpx     pageFirst
    bcs     moveTo
    bcc     turnPage            ; always: the page before
right:
    inx
    cpx     courseCount
    bcs     loop                ; the last room
    txa
    sec
    sbc     pageFirst
    cmp     #PAGE_ROOMS
    bcc     moveTo
turnPage:
    stx     selRoom
    jsr     click
    jmp     newPage
up:
    lda     selCourse
    sta     oldCourse
    jsr     courseBefore
    jmp     :+
down:
    lda     selCourse
    sta     oldCourse
    jsr     courseAfter
:
    lda     selCourse
    cmp     oldCourse
    beq     loop                ; the only course
    lda     #0
    sta     selRoom
    jsr     click
    jmp     drawAll
moveTo:
    txa
    pha
    jsr     drawFrame           ; take the old frame away
    pla
    sta     selRoom
    jsr     drawFrame
    jsr     click
    jsr     drawInfo
    jmp     loop

select:
    ldx     #SND_HAND
    jsr     playSound
    ldx     selRoom
    lda     courseRooms,x
    jmp     startPractice

click:
    ldx     #SND_STEP
    jmp     playSound           ; tail call
.endproc

; selCourse = the next or previous course with rooms (practice is only offered
; if there is one)
.proc   courseAfter
    ldx     selCourse
:
    inx
    cpx     #PRACTICE_COURSES
    bcc     :+
    ldx     #0
:
    stx     selCourse
    lda     practiceCourses,x
    jsr     courseHasRooms
    ldx     selCourse
    bcc     :--
    rts
.endproc

.proc   courseBefore
    ldx     selCourse
:
    dex
    bpl     :+
    ldx     #PRACTICE_COURSES-1
:
    stx     selCourse
    lda     practiceCourses,x
    jsr     courseHasRooms
    ldx     selCourse
    bcc     :--
    rts
.endproc

; The top: the course's name in the middle, ^ and the down arrow in the
; corners if there's another course, and its best total below (thin)
.proc   drawCourse
    lda     #0
    sta     bufPos
    ldx     selCourse
    lda     practiceCourses,x
    tax
    jsr     putCourseName
    jsr     centerText
    lda     #0
    sta     textRow
    jsr     drawBuffer

    lda     selCourse           ; another course to go to?
    pha
    jsr     courseAfter
    pla
    cmp     selCourse
    sta     selCourse
    beq     :+
    lda     #0
    ldx     #'^'
    jsr     drawSign
    lda     #LINE_MAX-1
    ldx     #'_'
    jsr     drawSign
:
    ldx     selCourse           ; the best total
    ldy     practiceCourses,x
    lda     courseBestLo,y
    sta     num
    and     courseBestHi,y
    cmp     #$ff
    beq     done                ; none yet
    lda     courseBestHi,y
    sta     num+1
    jsr     putBest
    jsr     putClock
    lda     #1
    jmp     drawThin            ; tail call
done:
    rts
.endproc

; Draw character X in cell A of the top row
.proc   drawSign
    ldy     #0
    sty     textRow             ; (and on into drawSignAt)
.endproc

; Draw character X in cell A of row textRow
.proc   drawSignAt
    sta     textCol
    lda     #0
    sta     textStyle
    txa
    jmp     drawChar            ; tail call
.endproc

; textBuffer = "BEST "
.proc   putBest
    lda     #0
    sta     bufPos
    ldx     #0
:
    lda     bestText,x
    beq     :+
    jsr     putChar
    inx
    bne     :-                  ; always
:
    rts
bestText:
    .byte   "BEST ",0
.endproc

; textBuffer in the middle of row A, thin
.proc   drawThin
    sta     textRow
    jsr     centerText
    lda     #FONT_THIN
    sta     textStyle
    lda     #<textBuffer
    ldx     #>textBuffer
    jmp     drawText            ; tail call
.endproc

; Clear the rows of cells the tiles and the page's arrows are in
.proc   clearTiles
    lda     #TILE_CELL_ROW
:
    sta     textRow
    lda     #0
    sta     textCol
    sta     textStyle
    lda     #LINE_MAX
    jsr     clearText
    lda     textRow
    clc
    adc     #1
    cmp     #TILE_CELL_ROW+TILE_CELL_ROWS
    bcc     :-
    rts
.endproc

; The page selRoom is on: pageFirst, its thumbnails, the lines above and
; below, and < and > if there are rooms before or after it
.proc   drawTiles
    lda     selRoom             ; pageFirst = selRoom less selRoom mod 3
:
    cmp     #PAGE_ROOMS
    bcc     :+
    sbc     #PAGE_ROOMS
    bcs     :-                  ; always
:
    eor     #$ff                ; selRoom - A
    sec
    adc     selRoom
    sta     pageFirst
    lda     #0
    sta     thumbTile
thumbLoop:
    lda     thumbTile
    clc
    adc     pageFirst
    cmp     courseCount
    bcs     thumbsDone
    tax
    lda     courseRooms,x
    jsr     loadRoom
    jsr     drawThumb
    inc     thumbTile
    lda     thumbTile
    cmp     #PAGE_ROOMS
    bcc     thumbLoop
thumbsDone:
    lda     #ROOMS_LINE_TOP     ; the lines (clearTiles clears their rows)
    jsr     screenLine
    lda     #ROOMS_LINE_BOTTOM
    jsr     screenLine
    lda     #PAGE_ARROW_ROW
    sta     textRow
    lda     pageFirst           ; rooms before
    beq     :+
    lda     #0
    ldx     #'<'
    jsr     drawSignAt
:
    lda     pageFirst           ; and after
    clc
    adc     #PAGE_ROOMS
    cmp     courseCount
    bcs     :+
    lda     #LINE_MAX-1
    ldx     #'>'
    jmp     drawSignAt          ; tail call
:
    rts
.endproc

; The chosen room's number and name at the bottom (as in a course), and its
; best time below (thin)
.proc   drawInfo
    lda     #0
    sta     textCol
    sta     textStyle
    lda     #LINE_CELL_ROW-1
    sta     textRow
    lda     #LINE_MAX
    jsr     clearText
    inc     textRow
    lda     #LINE_MAX
    jsr     clearText
    ldx     selRoom             ; "5: MANTLE", as in a course
    lda     courseRooms,x
    jsr     putNumberName
    jsr     centerText
    lda     #LINE_CELL_ROW-1
    sta     textRow
    jsr     drawBuffer

    ldx     selRoom             ; the best time
    ldy     courseRooms,x
    lda     bestLo,y
    sta     num
    and     bestHi,y
    cmp     #$ff
    beq     done                ; none yet
    lda     bestHi,y
    sta     num+1
    jsr     putBest
    jsr     putTime
    lda     #LINE_CELL_ROW
    jmp     drawThin            ; tail call
done:
    rts
.endproc

; X = course: its name onto textBuffer
.proc   putCourseName
    lda     courseNameLo,x
    sta     textPtr
    lda     courseNameHi,x
    sta     textPtr+1
    ldy     #0
:
    lda     (textPtr),y
    beq     :+
    jsr     putChar
    iny
    bne     :-                  ; always
:
    rts
.endproc

;-----------------------------------------------------------------------------
; drawThumb
;
; The room just loaded (loadRoom), at 1/4 size in tile thumbTile: floors,
; boxes and walls, ropes, bars and the exit. Lines with the font's thin pen
;-----------------------------------------------------------------------------
.proc   drawThumb
    lda     thumbTile
    jsr     tileOrigin
    lda     tileX
    clc
    adc     #THUMB_X
    sta     originX
    lda     tileX+1
    adc     #0
    sta     originX+1
    lda     tileY
    clc
    adc     #THUMB_Y
    sta     originY

    ldx     #0
floorLoop:
    stx     thumbIndex
    lda     floorRow,x
    beq     floorsDone
    sta     tRow
    lda     floorFirst,x
    sta     tFirst
    lda     floorLast,x
    sta     tLast
    lda     floorBase,x
    beq     floor
    sta     tBase
    lda     tFirst
    cmp     tLast
    bne     wide
    jsr     colMiddle           ; a thin wall: a line down its middle
    jsr     downFromTop
    jmp     nextFloor
wide:
    jsr     across              ; a box or wall: the top and both sides
    ldy     tFirst
    lda     colQuarter,y
    jsr     downFromTop
    ldy     tLast
    lda     colQuarter+1,y
    sec
    sbc     #1
    jsr     downFromTop
    jmp     nextFloor
floor:
    jsr     across
nextFloor:
    ldx     thumbIndex
    inx
    bne     floorLoop           ; always
floorsDone:

    ldx     #0                  ; ropes
ropeLoop:
    stx     thumbIndex
    lda     ropes+ROPE_BOTTOM,x
    beq     ropesDone
    sta     tBase
    lda     ropes+ROPE_TOP,x
    sta     tRow
    lda     ropes+ROPE_COL,x
    jsr     colMiddle
    jsr     downFromTop
    lda     thumbIndex
    clc
    adc     #ROPE_SIZE
    tax
    bne     ropeLoop            ; always
ropesDone:

    ldx     #0                  ; bars
barLoop:
    stx     thumbIndex
    lda     lbars+LBAR_ROW,x
    beq     barsDone
    sta     tRow
    lda     lbars+LBAR_COL,x
    sta     tFirst
    sta     tLast
    jsr     across
    lda     thumbIndex
    clc
    adc     #LBAR_SIZE
    tax
    bne     barLoop             ; always
barsDone:

    lda     exitRow             ; the exit: a doorway
    beq     done
    sta     tBase
    sec
    sbc     #EXIT_HEIGHT
    sta     tRow
    lda     exitCol
    sta     tFirst
    clc
    adc     #2
    sta     tLast
    jsr     across
    ldy     tFirst
    lda     colQuarter,y
    jsr     downFromTop
    ldy     tLast
    lda     colQuarter+1,y
    sec
    sbc     #1
    jmp     downFromTop         ; tail call
done:
    rts

; A line across row tRow from column tFirst to tLast
across:
    ldy     tFirst
    lda     colQuarter,y
    sta     tempZP
    ldy     tLast
    lda     colQuarter+1,y
    sec
    sbc     tempZP
    sta     segLen
    lda     tempZP
    jsr     thumbX
    lda     tRow
    lsr
    lsr
    clc
    adc     originY
    sta     segY
    jmp     hLine

; A line down from row tRow to tBase at A pixels across the thumbnail
downFromTop:
    jsr     thumbX
    lda     tRow
    lsr
    lsr
    sta     tempZP
    clc
    adc     originY
    sta     segY
    lda     tBase
    lsr
    lsr
    sec
    sbc     tempZP
    clc
    adc     #1
    sta     segLen
    jmp     vLine

; segX = originX + A
thumbX:
    clc
    adc     originX
    sta     segX
    lda     originX+1
    adc     #0
    sta     segX+1
    rts

; A = the middle of column A (in tFirst for a thin wall), across the thumbnail
colMiddle:
    tay
    lda     colQuarter,y
    clc
    adc     colQuarter+1,y
    lsr
    rts
.endproc

; Column x 7 / 4 (rows are just shifted)
colQuarter:
    .repeat 81, I
    .byte   I*7/4
    .endrepeat

; tileX, tileY = the top left of tile A of the page
.proc   tileOrigin
    tax
    lda     tileXLo,x
    sta     tileX
    lda     tileXHi,x
    sta     tileX+1
    lda     #TILE_TOP
    sta     tileY
    rts
tileXLo:
    .repeat ::PAGE_ROOMS, I
    .byte   <(TILE_LEFT + I*TILE_STEP)
    .endrepeat
tileXHi:
    .repeat ::PAGE_ROOMS, I
    .byte   >(TILE_LEFT + I*TILE_STEP)
    .endrepeat
.endproc

; The frame round selRoom's tile, drawn with EOR, so drawing it again takes it
; away
.proc   drawFrame
    lda     #$80
    sta     segXor
    lda     selRoom
    sec
    sbc     pageFirst
    jsr     tileOrigin
    lda     #0                  ; top
    jsr     frameLine
    lda     #FRAME_H-1          ; bottom
    jsr     frameLine
    lda     #0                  ; left
    jsr     frameSide
    lda     #FRAME_W-1          ; right
    jsr     frameSide
    lda     #0
    sta     segXor
    rts

frameLine:
    clc
    adc     tileY
    sta     segY
    lda     #0
    jsr     frameX
    lda     #FRAME_W
    sta     segLen
    jmp     hLine
frameSide:
    jsr     frameX
    lda     tileY
    clc
    adc     #1                  ; (the corners are the top's and bottom's)
    sta     segY
    lda     #FRAME_H-2
    sta     segLen
    jmp     vLine
frameX:
    clc
    adc     tileX
    sta     segX
    lda     tileX+1
    adc     #0
    sta     segX+1
    rts
.endproc

;-----------------------------------------------------------------------------
; hLine, vLine
;
; segLen pixels from segX, segY, to the right or down, with a thin pen (or
; EOR if segXor has bit 7 set), on page drawPage
;-----------------------------------------------------------------------------
.proc   hLine
    jsr     segStart
:
    jsr     plotDot
    dec     segLen
    beq     done
    inc     fontPix             ; one to the right
    lda     fontPix
    cmp     #7
    bcc     :-
    lda     #0
    sta     fontPix
    lda     fontBank
    eor     #$80
    sta     fontBank
    bpl     :-                  ; aux to the same byte in main
    inc     fontByte            ; main to the next byte in aux
    bne     :-                  ; always
done:
    rts
.endproc

.proc   vLine
    jsr     segStart
:
    jsr     plotDot
    dec     segLen
    beq     done
    inc     fontRow
    bne     :-                  ; always
done:
    rts
.endproc

.proc   segStart
    lda     #0                  ; the thin pen
    sta     penBase
    lda     #1
    sta     penRows
    lda     #$ff
    sta     ptrRow
    lda     segY
    sta     fontRow
    lda     segX
    ldx     segX+1
    jmp     fontSetX            ; tail call
.endproc

.proc   plotDot
    bit     segXor
    bmi     :+
    jmp     fontPen             ; tail call
:
    ldy     fontRow
    lda     rowLo,y
    sta     screenPtr
    lda     rowHi,y
    clc
    adc     drawPage
    sta     screenPtr+1
    lda     #$ff                ; (fontPen's row is no longer set)
    sta     ptrRow
    ldx     fontPix
    ldy     fontByte
    bit     fontBank
    bmi     aux
    lda     spanFirst,x         ; 1 << fontPix
    eor     (screenPtr),y
    sta     (screenPtr),y
    rts
aux:
    lda     #$80
    sta     plotBank
    lda     spanFirst,x
    jmp     xorPixel            ; tail call
.endproc

;-----------------------------------------------------------------------------
; resultsScreen
;
; The end of a course: each room's time, a * on best times, and the total
; (the timer's runs only), with a * if it's the best for the course
;-----------------------------------------------------------------------------
.proc   resultsScreen
    ldx     #$ff
    txs
    jsr     screenStart
    lda     #0                  ; the course, in the middle at the top
    sta     bufPos
    ldx     courseNumber
    jsr     putCourseName
    jsr     centerText
    lda     #0
    sta     textRow
    jsr     drawBuffer

    lda     #0
    sta     total
    sta     total+1
    sta     resultIndex
roomLoop:
    lda     #0
    sta     bufPos
    ldx     resultIndex         ; the number, in 2 cells
    inx
    stx     num
    cpx     #10
    bcs     :+
    lda     #' '
    jsr     putChar
:
    lda     #0
    sta     num+1
    jsr     putNumber
    lda     #' '
    jsr     putChar
    ldx     resultIndex         ; the time, added to the total
    lda     runLo,x
    sta     num
    clc
    adc     total
    sta     total
    lda     runHi,x
    sta     num+1
    adc     total+1
    sta     total+1
    bcc     :+
    lda     #$ff                ; (at most 36 minutes)
    sta     total
    sta     total+1
:
    jsr     putTime2            ; (2 digits of seconds, to line up)
    ldx     resultIndex
    lda     runRecord,x
    bpl     :+
    lda     #'*'
    jsr     putChar
:
    lda     resultIndex         ; 6 a column, one column in the middle if
    ldx     #5                  ; that's all there are
    ldy     courseCount
    cpy     #7
    bcc     :+
    ldx     #0
    cmp     #6
    bcc     :+
    ldx     #10
    sbc     #6
:
    stx     textCol
    clc
    adc     #1
    sta     textRow
    jsr     drawBuffer
    inc     resultIndex
    lda     resultIndex
    cmp     courseCount
    jcc     roomLoop

    lda     #0                  ; the total, and a best total?
    sta     bufPos
    ldx     #0
:
    lda     totalText,x
    beq     :+
    jsr     putChar
    inx
    bne     :-                  ; always
:
    lda     total
    sta     num
    lda     total+1
    sta     num+1
    jsr     putClock
    ldx     courseNumber
    lda     total
    cmp     courseBestLo,x
    lda     total+1
    sbc     courseBestHi,x
    bcs     :+
    lda     total
    sta     courseBestLo,x
    lda     total+1
    sta     courseBestHi,x
    lda     #$80
    sta     timesDirty
    lda     #'*'
    jsr     putChar
:
    jsr     centerText
    lda     #LINE_CELL_ROW
    sta     textRow
    jsr     drawBuffer

wait:
    jsr     waitVBL
    jsr     menuInput
    beq     wait
    jmp     menuScreen

totalText:
    .byte   "TOTAL ",0
.endproc

; textCol = where textBuffer goes to be in the middle
.proc   centerText
    lda     #LINE_MAX
    sec
    sbc     bufPos
    lsr
    sta     textCol
    rts
.endproc

; Draw textBuffer at textCol, textRow, normal
.proc   drawBuffer
    lda     #0
    sta     textStyle
    lda     #<textBuffer
    ldx     #>textBuffer
    jmp     drawText            ; tail call
.endproc

;-----------------------------------------------------------------------------
; controlsScreen
;-----------------------------------------------------------------------------
.proc   controlsScreen
    ldx     #$ff
    txs
    jsr     screenStart
    lda     #<controls
    sta     roomPtr
    lda     #>controls
    sta     roomPtr+1
loop:
    ldy     #0                  ; cell, then text
    lda     (roomPtr),y
    cmp     #$ff
    beq     wait
    sta     textCol
    iny
    lda     (roomPtr),y
    sta     textRow
    lda     #0
    sta     textStyle
    lda     roomPtr
    clc
    adc     #2
    sta     roomPtr
    bcc     :+
    inc     roomPtr+1
:
    lda     roomPtr
    ldx     roomPtr+1
    jsr     drawText
    ldy     #0                  ; past the text
:
    lda     (roomPtr),y
    iny
    tax
    bne     :-
    tya
    clc
    adc     roomPtr
    sta     roomPtr
    bcc     loop
    inc     roomPtr+1
    bne     loop                ; always

wait:
    jsr     waitVBL
    jsr     menuInput
    beq     wait
    jmp     menuScreen

controls:
    .byte   6, 0, "CONTROLS",0
    .byte   1, 1, "< >",0,          7, 1, "RUN",0
    .byte   1, 2, "] < >",0,        7, 2, "WALK",0
    .byte   1, 3, "[",0,            7, 3, "JUMP",0
    .byte   1, 4, "^",0,            7, 4, "CLIMB OR GRAB",0
    .byte   1, 5, "_",0,            7, 5, "DROP OR ROLL",0
    .byte   1, 6, "SPACE",0,        7, 6, "START OVER",0
    .byte   1, 7, "ESC",0,          7, 7, "BACK",0
    .byte   $ff
.endproc

;-----------------------------------------------------------------------------
; screenStart
;
; A clear page 1 to draw on, showing. Buttons, and a joystick direction, held
; now must be let go before they count (one pressed while it draws counts)
;-----------------------------------------------------------------------------
.proc   screenStart
    jsr     saveTimes           ; any new best times (save.asm)
    sta     LOWSCR
    lda     #0
    sta     drawPage
    sta     onTitle
    sta     stickLast
    jsr     freshButtons        ; (only the ones held now)
    bit     joystickFound
    bpl     :+
    jsr     readStick           ; as if it was there last time
    sta     stickLast
:
    jmp     clearPage1          ; tail call
.endproc

.proc   clearPage1
    jsr     drawScene::clear    ; main
    sta     RAMWRTON
    jsr     drawScene::clear    ; aux
    sta     RAMWRTOFF
    rts
.endproc

;-----------------------------------------------------------------------------
; menuInput
;
; A = MENU_* (0 for nothing, with Z set): a key, a button pressed afresh (0
; chooses, 1 goes back), or the joystick (repeating while it's held)
;-----------------------------------------------------------------------------
.proc   menuInput
    lda     KBD
    bpl     noKey
    bit     KBDSTRB
    ldx     #KEY_COUNT-1
:
    cmp     keys,x
    beq     found
    dex
    bpl     :-
    lda     #MENU_OTHER
    rts
found:
    lda     answers,x
    rts
noKey:
    jsr     freshButtons
    asl                         ; button 0: choose
    bcc     :+
    lda     #MENU_SELECT
    rts
:
    bpl     stick               ; button 1: back
    lda     #MENU_BACK
    rts
stick:
    bit     joystickFound
    bpl     none
    jsr     readStick
    cmp     stickLast
    beq     same
    sta     stickLast           ; a new direction (or none): at once
    ldx     #REPEAT_FIRST
    stx     stickWait
    tax                         ; (Z for A)
    rts
same:
    tax
    beq     none
    dec     stickWait
    bne     none
    ldx     #REPEAT_NEXT
    stx     stickWait
    tax
    rts
none:
    lda     #0
    rts

keys:
    .byte   KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_RETURN, KEY_SPACE, KEY_ESC
KEY_COUNT       = * - keys
answers:
    .byte   MENU_UP, MENU_DOWN, MENU_LEFT, MENU_RIGHT, MENU_SELECT, MENU_SELECT, MENU_BACK
.endproc

;-----------------------------------------------------------------------------
; readStick
;
; A = MENU_UP, DOWN, LEFT, RIGHT or 0 from the joystick. Times both paddles
; at once, for about 3 ms (the ROM's PREAD can only do one at a time)
;-----------------------------------------------------------------------------
.proc   readStick
    lda     #0
    sta     stickX
    sta     stickY
    bit     PTRIG
    ldy     #STICK_LOOPS
loop:
    lda     GC0
    bpl     :+
    inc     stickX
:
    lda     GC1
    bpl     :+
    inc     stickY
:
    dey
    bne     loop
    ldx     #MENU_UP            ; up and down first
    lda     stickY
    cmp     #STICK_LOW
    bcc     found
    ldx     #MENU_DOWN
    cmp     #STICK_HIGH
    bcs     found
    ldx     #MENU_LEFT
    lda     stickX
    cmp     #STICK_LOW
    bcc     found
    ldx     #MENU_RIGHT
    cmp     #STICK_HIGH
    bcs     found
    ldx     #0
found:
    txa
    rts
.endproc

;-----------------------------------------------------------------------------
; freshButtons
;
; A = the buttons down now that weren't last time (buttonsHeld): BUTTON_0,
; BUTTON_1. freshButton: carry set if either is
;-----------------------------------------------------------------------------
.proc   freshButtons
    lda     BUTTON1
    and     #$80
    lsr                         ; BUTTON_1
    sta     tempZP
    lda     BUTTON0
    and     #$80                ; BUTTON_0
    ora     tempZP
    tax                         ; held now
    lda     buttonsHeld
    eor     #$ff                ; and not last time
    stx     buttonsHeld
    sta     tempZP
    txa
    and     tempZP
    rts
.endproc

.proc   freshButton
    jsr     freshButtons
    cmp     #1                  ; (carry set if not 0)
    rts
.endproc

;-----------------------------------------------------------------------------
; Variables
;-----------------------------------------------------------------------------

buttonsHeld:    .byte   0               ; BUTTON_0, BUTTON_1: down last time
menuCursor:     .byte   0               ; the item chosen (TUTORIAL)
menuItem:       .byte   0
itemX:          .byte   0
selCourse:      .byte   1               ; room selection: practiceCourses index
selRoom:        .byte   0               ; and the room in it
pageFirst:      .byte   0               ; the first room on its page
oldCourse:      .byte   0
thumbTile:      .byte   0
thumbIndex:     .byte   0
tileX:          .word   0
tileY:          .byte   0
originX:        .word   0               ; the thumbnail's top left
originY:        .byte   0
tRow:           .byte   0               ; drawThumb
tBase:          .byte   0
tFirst:         .byte   0
tLast:          .byte   0
segX:           .word   0               ; hLine, vLine
segY:           .byte   0
segLen:         .byte   0
segXor:         .byte   0               ; bit 7: EOR
stickX:         .byte   0               ; readStick
stickY:         .byte   0
stickLast:      .byte   0               ; menuInput
stickWait:      .byte   0
total:          .word   0               ; resultsScreen
resultIndex:    .byte   0
