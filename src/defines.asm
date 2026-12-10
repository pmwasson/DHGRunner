;-----------------------------------------------------------------------------
; Paul Wasson - 2026
;-----------------------------------------------------------------------------
; Predefined memory/ROM locations and zero page
;-----------------------------------------------------------------------------

; Grab ca65 defines to start with and then add missing ones
.include "apple2.inc"

; A development build (the default) has the test course in the menu and the
; room selection. Assembling with -D RELEASE leaves it out
.ifdef RELEASE
DEVELOPMENT     = 0
.else
DEVELOPMENT     = 1
.endif

; Zero page
;---------------------------------------------------------
; Zero page is the same memory for both banks (ALTZP is never touched), so
; it is how the main and aux copies of the drawing code share data.
; There is no BASIC, so the Applesoft locations ($50 up) are free.

; Pointers
posePtr         :=  $06     ; pose being shown (word)
screenPtr       :=  $08     ; screen row being drawn (word)
srcPtr          :=  $19     ; copy to aux (word)
stepPtr         :=  $1b     ; step of the move being played (word)
scenePtr        :=  $1d     ; saved scenery (word)

; Line drawing
lineErr         :=  $60
lineDX          :=  $61     ; absolute
lineDY          :=  $62
lineCount       :=  $63     ; pixels left
lineLeft        :=  $64     ; bit 7 set: the line goes left
lineMask        :=  $65     ; pixels allowed (dither)
lineDither      :=  $66     ; bit 7 set: dither this line
boneIdx         :=  $67
ditherFar       :=  $68     ; bit 7 set: dither the far bones

; Box to restore
boxPtr          :=  $69     ; top left byte (word)
boxLast         :=  $6b     ; width in bytes (per bank) - 1
boxRows         :=  $6c     ; 0 = nothing to restore

; Set up by prepareFrame
drawPage        :=  $6d     ; $00 = draw page 1, $20 = draw page 2
anchorCol       :=  $6e     ; runner x / 14
anchorMod       :=  $6f     ; runner x mod 14, + DIV_BIAS
anchorRow       :=  $70
headCol         :=  $71     ; top left of the head
headMod         :=  $72
headPtr         :=  $73     ; (word)
tempZP          :=  $75
temp2ZP         :=  $76
ditherNear      :=  $78     ; bit 7 set: dither the near bones (sides swapped)
flipX           :=  $79     ; EOR for x offsets: facing

; Joints (JOINT_COUNT bytes each, 11)
jointX          :=  $80     ; signed offset from the root
jointRow        :=  $8b     ; screen row
jointCol        :=  $96     ; x / 14
jointMod        :=  $a1     ; x mod 14
jointLo         :=  $ac     ; screen address of the row
jointHi         :=  $b7

; Font (font.asm)
textPtr         :=  $c2     ; string being drawn (word)
glyphPtr        :=  $c4     ; its glyph (word)
plotBank        :=  $c6     ; bit 7 set: plotPixel draws in aux

; Rooms (room.asm)
roomPtr         :=  $c7     ; room being unpacked (word)

; Soft switches
;---------------------------------------------------------
RAMRDOFF        := $C002    ; read main memory  $200 - $BFFF
RAMRDON         := $C003    ; read aux memory   $200 - $BFFF
RAMWRTOFF       := $C004    ; write main memory $200 - $BFFF
RAMWRTON        := $C005    ; write aux memory  $200 - $BFFF
CLR80VID        := $C00C
SPEAKER         := $C030    ; Any access toggles the speaker
BUTTON0         := $C061    ; Bit 7 set if paddle button 0 is pressed (or open-apple)
BUTTON1         := $C062    ; Bit 7 set if paddle button 1 is pressed (or closed-apple)
GC0             := $C064    ; Bit 7 set while the paddle 0 timer is running
GC1             := $C065    ; the same for paddle 1 (joystick Y)
SET80VID        := $C00D

; 2GS
NEWVIDEO        := $C029    ; New Video: 129=SHR, 1=None, Bit 6=Linearize, Bit 5=BW

; ROM routines
;---------------------------------------------------------
PREAD           := $FB1E    ; Read paddle X (0=hor,1=vert on joystick), result in Y
HOME            := $FC58    ; Clear text screen
COUT            := $FDED    ; Output a character
IDROUTINE       := $FE1F    ; SEC, JSR: carry clear on IIgs (RTS on 8-bit machines)
ROMID_FBC0      := $FBC0    ; $EA=IIe, $E0=enhanced IIe/IIgs, $00=IIc

; PRODOS
;---------------------------------------------------------
MLI             := $BF00    ; PRODOS MLI call
MACHID          := $BF98    ; machine id byte (bit 7 = 0: II or II+, bits 5-4 = 11: 128K)
CMD_QUIT        = $65

; Keyboard
;---------------------------------------------------------
KEY_LEFT        = $88       ; CTRL_H
KEY_TAB         = $89       ; CTRL_I
KEY_DOWN        = $8A       ; CTRL_J
KEY_UP          = $8B       ; CTRL_K
KEY_RIGHT       = $95       ; CTRL_U
KEY_ESC         = $9B
KEY_RETURN      = $8D
KEY_SPACE       = $A0
KEY_F           = $C6
KEY_F_LOWER     = $E6
