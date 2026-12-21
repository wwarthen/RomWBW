;======================================================================
;	VIDEO DRIVER FOR FPGA VGA
;	http://s100computers.com/My%20System%20Pages/FPGA%20Z80%20SBC/FPGA%20Z80%20SBC.htm
;
;	WRITTEN BY: WAYNE WARTHEN -- 9/2/2024
;======================================================================
;
; FPGA VGA EXPOSES A FRAME BUFFER STARTING AT $E000.
; PORT $08 CONTROLS ACCESS TO THE FRAME BUFFER.
;   - WHEN $01, FRAME BUFFER APPEARS AT $E000 IN CPU ADDRESS SPACE
;   - WHEN $00, FRAME BUFFER IS INACCESSIBLE BY CPU
; PORT $C0: SET/GET CURSOR COL
; PORT $C1: SET/GET CURSOR ROW
; PORT $C2: CONTROLS VGA OUTPUT
;  BIT 0: BLUE
;  BIT 1: GREEN
;  BIT 2: RED
;  BIT 3: UNUSED?
;  BIT 4: CURSOR MODE
;  BIT 5: CURSOR BLINK
;  BIT 6: CURSOR ENABLE
;  BIT 7: VGA SIGNAL OUTPUT ENABLE
; PORT $08: BUFFER SELECT, 1=SELECTED
;
; TODO:
;
;======================================================================
; FPGA VGA DRIVER - CONSTANTS
;======================================================================
;
FVGA_FBUF		.EQU	$E000		; ADDRESS OF FRAME BUFFER
FVGA_BASE		.EQU	$C0		; BASE I/O ADDRESS
FVGA_CCOL		.EQU	FVGA_BASE+0	; CUR COL PORT
FVGA_CROW		.EQU	FVGA_BASE+1	; CUR ROW PORT
FVGA_CTL		.EQU	FVGA_BASE+2	; VGA CONTROL PORT
;
FVGA_BUFCTL	.EQU	$08
;
FVGA_ROWS	.EQU	40
FVGA_COLS	.EQU	80
;
;;;TERMENABLE	.SET	TRUE		; INCLUDE TERMINAL PSEUDODEVICE DRIVER
;;;KBDENABLE	.SET	TRUE		; INCLUDE KBD KEYBOARD SUPPORT
;
		DEVECHO	"FVGA: IO="
		DEVECHO	FVGA_BASE
		DEVECHO	"\n"
;
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE HEADER
;--------------------------------------------------------------------------------------------------
;
ORG_FVGA	.EQU	$
;
	.DW	SIZ_FVGA		; MODULE SIZE
	.DW	FVGA_INITPHASE		; ADR OF INIT PHASE HANDLER
	.DB	01H			; MODULE INFO BYTE
;
FVGA_INITPHASE:
	; INIT PHASE HANDLER, A=PHASE
	;CP	HB_PHASE_PREINIT	; PREINIT PHASE?
	;JP	Z,FVGA_PREINIT		; DO PREINIT
	CP	HB_PHASE_INIT		; INIT PHASE?
	JP	Z,FVGA_INIT		; DO INIT
	RET				; DONE
;
;======================================================================
; FPGA VGA DRIVER - INITIALIZATION
;======================================================================
;
FVGA_INIT:
	LD	IY,FVGA_DDB		; POINTER TO DDB
;
	OR	$FF			; CLEAR THE
	LD	(FVGA_UNIT),A		; ... UNIT NUMBER
;
	CALL	DRV_PRTTAG_NL		; ANNOUNCE DEVICE
	LD	A,FVGA_BASE
	CALL	DRV_PRTIO
	CALL	FVGA_PROBE		; CHECK FOR HW PRESENCE
	JR	Z,FVGA_INIT1		; CONTINUE IF HW PRESENT
;
	; HARDWARE NOT PRESENT
	PRTS(" NOT PRESENT$")
	OR	$FF			; SIGNAL FAILURE
	RET
;
FVGA_INIT1:
	; DISPLAY CONSOLE DIMENSIONS
	LD	A,FVGA_COLS
	CALL	PC_SPACE
	CALL	PRTDEC8
	LD	A,'X'
	CALL	COUT
	LD	A,FVGA_ROWS
	CALL	PRTDEC8
	PRTS(" TEXT$")

	; HARDWARE INITIALIZATION
	CALL 	FVGA_CRTINIT		; SETUP THE FPGA VGA REGISTERS
	CALL	FVGA_VDAINI		; INITIALIZE

	; ADD OURSELVES TO VDA DISPATCH TABLE
	LD	DE,FVGA_DDB		; DE := FPGA VGA DDB PTR
	CALL	VDA_ADDENT		; ADD ENTRY, A := UNIT ASSIGNED
	LD	(IY+DDB_UNIT),A		; RECORD HBIOS UNIT NUMBER ASSIGNED

FVGA_INIT2:
	LD	(FVGA_UNIT),A		; RECORD OUR UNIT NUMBER
	XOR	A			; SIGNAL SUCCESS
	RET
;
;======================================================================
; FPGA VGA DRIVER - VIDEO DISPLAY ADAPTER (VDA) FUNCTIONS
;======================================================================
;
FVGA_FNTBL:
	.DW	FVGA_VDAINI
	.DW	FVGA_VDAQRY
	.DW	FVGA_VDARES
	.DW	FVGA_VDADEV
	.DW	FVGA_VDASCS
	.DW	FVGA_VDASCP
	.DW	FVGA_VDASAT
	.DW	FVGA_VDASCO
	.DW	FVGA_VDAWRC
	.DW	FVGA_VDAFIL
	.DW	FVGA_VDACPY
	.DW	FVGA_VDASCR
	.DW	FVGA_VDARDC
#IF (($ - FVGA_FNTBL) != (VDA_FNCNT * 2))
	.ECHO	"*** INVALID FVGA FUNCTION TABLE ***\n"
	!!!!!
#ENDIF

FVGA_VDAINI:
	; RESET VDA
	CALL	FVGA_VDARES	; RESET VDA
	LD	HL,0		; ZERO
	LD	(FVGA_POS),HL	; ... TO POSITION
	LD	A,' '		; BLANK THE SCREEN
	LD	DE,FVGA_ROWS*FVGA_COLS	; FILL ENTIRE BUFFER
	CALL	FVGA_FILL		; DO IT
	LD	DE,0		; ROW = 0, COL = 0
	CALL	FVGA_XY		; SEND CURSOR TO TOP LEFT
	CALL	FVGA_SHOWCUR	; NOW SHOW THE CURSOR
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDAQRY:
	LD	C,$00		; MODE ZERO IS ALL WE KNOW
	LD	D,FVGA_ROWS	; ROWS
	LD	E,FVGA_COLS	; COLS
	LD	HL,0		; EXTRACTION OF CURRENT BITMAP DATA NOT SUPPORTED
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDARES:
	CALL	 FVGA_CRTINIT
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDADEV:
	LD	D,VDADEV_FVGA	; D := DEVICE TYPE
	LD	E,0		; E := PHYSICAL UNIT IS ALWAYS ZERO
	LD	H,0		; H := 0, DRIVER HAS NO MODES
	LD	L,FVGA_BASE	; L := BASE I/O ADDRESS
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDASCS:
	SYSCHKERR(ERR_NOTIMPL)	; NOT IMPLEMENTED (YET)
	RET

FVGA_VDASCP:
	CALL	FVGA_XY		; SET CURSOR POSITION
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDASAT:
	; ATTRIBUTES NOT SUPPORTED BY HARDWARE
	XOR	A
	RET

FVGA_VDASCO:
	; CHARACTER COLOR NOT SUPPORT BY HARDWARE
	XOR	A		; SIGNAL SUCCESS
	RET			; DONE

FVGA_VDAWRC:
	LD	A,E		; CHARACTER TO WRITE GOES IN A
	CALL	FVGA_PUTCHAR	; PUT IT ON THE SCREEN
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDAFIL:
	LD	A,E		; FILL CHARACTER GOES IN A
	EX	DE,HL		; FILL LENGTH GOES IN DE
	CALL	FVGA_FILL		; DO THE FILL
	XOR	A		; SIGNAL SUCCESS
	RET

FVGA_VDACPY:
	; LENGTH IN HL, SOURCE ROW/COL IN DE, DEST IS FVGA_POS
	; BLKCPY USES: HL=SOURCE, DE=DEST, BC=COUNT
	PUSH	HL		; SAVE LENGTH
	CALL	FVGA_XY2IDX	; ROW/COL IN DE -> SOURCE ADR IN HL
	POP	BC		; RECOVER LENGTH IN BC
	LD	DE,(FVGA_POS)	; PUT DEST IN DE
	JP	FVGA_BLKCPY	; DO A BLOCK COPY

FVGA_VDASCR:
	LD	A,E		; LOAD E INTO A
	OR	A		; SET FLAGS
	RET	Z		; IF ZERO, WE ARE DONE
	PUSH	DE		; SAVE E
	JP	M,FVGA_VDASCR1	; E IS NEGATIVE, REVERSE SCROLL
	CALL	FVGA_SCROLL	; SCROLL FORWARD ONE LINE
	POP	DE		; RECOVER E
	DEC	E		; DECREMENT IT
	JR	FVGA_VDASCR	; LOOP
FVGA_VDASCR1:
	CALL	FVGA_RSCROLL	; SCROLL REVERSE ONE LINE
	POP	DE		; RECOVER E
	INC	E		; INCREMENT IT
	JR	FVGA_VDASCR	; LOOP

;----------------------------------------------------------------------
; READ VALUE AT CURRENT VDU BUFFER POSITION
; RETURN E = CHARACTER, B = COLOUR, C = ATTRIBUTES
;----------------------------------------------------------------------

FVGA_VDARDC:
	CALL	FVGA_GETCHAR	; GET THE CHARACTER AT CUR CUR POS
	LD	E,A		; PUT IN E
	LD	B,$F0		; WHITE FG. BLACK BG
	LD	C,$00		; NO ATTRIBUTES
	XOR	A		; SIGNAL SUCCESS
	RET
;
;======================================================================
; FPGA VGA DRIVER - PRIVATE DRIVER FUNCTIONS
;======================================================================
;
;
;----------------------------------------------------------------------
; PROBE FOR FPGA VGA HARDWARE
;----------------------------------------------------------------------
;
; ON RETURN, ZF SET INDICATES HARDWARE FOUND
;
FVGA_PROBE:
	XOR	A			; ASSUME H/W EXISTS
	RET
;
;----------------------------------------------------------------------
; CRTC DISPLAY CONTROLLER CHIP INITIALIZATION
;----------------------------------------------------------------------
;
FVGA_CRTINIT:
	LD	A,%11001111		; WHITE ON BLACK, CURSOR ON, ENABLE OUTPUT
	OUT	(FVGA_CTL),A		; WRITE TO CONTROL PORT
	XOR	A			; ZERO ACCUM
	RET				; DONE
;
;----------------------------------------------------------------------
; SET CURSOR POSITION TO ROW IN D AND COLUMN IN E
;----------------------------------------------------------------------
;
FVGA_XY:
	CALL	FVGA_HIDECUR		; HIDE THE CURSOR
	PUSH	DE			; SAVE NEW POSITION FOR NOW
	CALL	FVGA_XY2IDX		; CONVERT ROW/COL TO BUF IDX
	LD	(FVGA_POS),HL		; SAVE THE RESULT (DISPLAY POSITION)
	POP	DE			; RECOVER INCOMING ROW/COL
	LD	A,D			; GET ROW
	OUT	(FVGA_CROW),A		; SET ROW REGISTER
	LD	A,E			; GET COL
	INC	A			; 1..79,0 (WHY???)
	CP	80			; COL 80?
	JR	NZ, FVGA_XY1		; SKIP IF NOT
	XOR	A			; ELSE MAKE IT ZERO!
FVGA_XY1:
	OUT	(FVGA_CCOL),A		; SET COL REGISTER
	JP	FVGA_SHOWCUR		; SHOW THE CURSOR AND EXIT
;
;----------------------------------------------------------------------
; CONVERT XY COORDINATES IN DE INTO LINEAR INDEX IN HL
; D=ROW, E=COL
;----------------------------------------------------------------------
;
FVGA_XY2IDX:
	LD	A,E			; SAVE COLUMN NUMBER IN A
	LD	H,D			; SET H TO ROW NUMBER
	LD	E,FVGA_COLS		; SET E TO ROW LENGTH
	CALL	MULT8			; MULTIPLY TO GET ROW OFFSET, H * E = HL, E=0, B=0
	LD	E,A			; GET COLUMN BACK
	ADD	HL,DE			; ADD IT IN
	RET				; RETURN
;
;----------------------------------------------------------------------
; SHOW OR HIDE CURSOR
;----------------------------------------------------------------------
;
FVGA_SHOWCUR:
	LD	A,%11001111		; CONTROL PORT VALUE
	;;;LD	A,%11111111		; CONTROL PORT VALUE
	OUT	(FVGA_CTL),A		; SET REGISTER
	XOR	A			; SIGNAL SUCCESS
	RET				; DONE
;
FVGA_HIDECUR:
	LD	A,%11001111		; CONTROL PORT VALUE
	;;;LD	A,%11111111		; CONTROL PORT VALUE
	OUT	(FVGA_CTL),A		; SET REGISTER
	XOR	A			; SIGNAL SUCCESS
	RET				; DONE
;
;----------------------------------------------------------------------
; (DE)SELECT FRAME BUFFER
;----------------------------------------------------------------------
;
FVGA_BUFSEL:
	PUSH	AF
	LD	A,$01
	OUT	(FVGA_BUFCTL),A
	POP	AF
	RET
;
FVGA_BUFDESEL:
	PUSH	AF
	XOR	A
	OUT	(FVGA_BUFCTL),A
	POP	AF
	RET
;
;----------------------------------------------------------------------
; WRITE VALUE IN A TO CURRENT VDU BUFFER POSITION, ADVANCE CURSOR
;----------------------------------------------------------------------
;
FVGA_PUTCHAR:
	; WRITE CHAR AT CURRENT CURSOR POSITION.
	PUSH	AF			; SAVE INCOMING CHAR
	CALL	FVGA_HIDECUR		; HIDE CURSOR
	CALL	FVGA_BUFSEL		; SELECT FRAME BUFFER
	POP	AF
	LD	HL,(FVGA_POS)		; GET CUR BUF POSITION
	LD	DE,FVGA_FBUF		; START OF FRAME BUF
	ADD	HL,DE			; ADD IT IN
	LD	(HL),A			; PUT THE CHAR
;
	; SET NEW POSITION
	LD	HL,(FVGA_POS)		; GET POSITION
	INC	HL			; BUMP POSITION
	LD	(FVGA_POS),HL		; SAVE NEW POSITION
;
	; PUT CUROR IN PLACE
	LD	DE,FVGA_COLS		; COLS PER LINE
	CALL	DIV16			; BC=ROW, HL=COL
	LD	D,C
	LD	E,L
	CALL	FVGA_XY
	CALL	FVGA_BUFDESEL		; DESELECT FRAME BUFFER
	JP	FVGA_SHOWCUR		; SHOW IT AND RETURN
;
;----------------------------------------------------------------------
; GET CHAR VALUE TO A FROM CURRENT VDU BUFFER POSITION
;----------------------------------------------------------------------
;
FVGA_GETCHAR:
	XOR	A
	RET
;
;----------------------------------------------------------------------
; FILL AREA IN BUFFER WITH SPECIFIED CHARACTER AND CURRENT COLOR/ATTRIBUTE
; STARTING AT THE CURRENT FRAME BUFFER POSITION
;   A: FILL CHARACTER
;   DE: NUMBER OF CHARACTERS TO FILL
;----------------------------------------------------------------------
;
FVGA_FILL:
	PUSH	AF			; SAVE INCOMING FILL CHAR
	CALL	FVGA_HIDECUR		; HIDE CURSOR
	CALL	FVGA_BUFSEL		; SELECT BUFFER
	LD	HL,(FVGA_POS)		; CUR POS TO HL
	LD	BC,FVGA_FBUF		; ADR OF FRAME
	ADD	HL,BC			; ADD IT IN
	POP	AF
	LD	C,A			; FILL CHAR TO C
FVGA_FILL1:
	LD	A,D			; CHECK FILL
	OR	E			; ... COUNTER
	JR	Z,FVGA_FILL2		; DONE IF ZERO
	LD	(HL),C			; FILL ONE CHAR
	INC	HL			; BUMP BUF PTR
	DEC	DE			; DEC FILL COUNTER
	JR	FVGA_FILL1		; LOOP
;
FVGA_FILL2:
	CALL	FVGA_BUFDESEL		; DESELECT BUFFER
	JP	FVGA_SHOWCUR		; EXIT VIA SHOW CURSOR
;
;----------------------------------------------------------------------
; SCROLL ENTIRE SCREEN FORWARD BY ONE LINE (CURSOR POSITION UNCHANGED)
;----------------------------------------------------------------------
;
FVGA_SCROLL:
	CALL	FVGA_BUFSEL				; SELECT FRAME BUFFER
;
	; COPY "UP" ONE LINE
	LD	HL,FVGA_FBUF + FVGA_COLS 			; FROM SECOND LINE
	LD	DE,FVGA_FBUF				; TO FIRST LINE
	LD	BC,+(FVGA_ROWS - 1) * FVGA_COLS		; ALL BUT ONE LINE
	LDIR						; DO IT
;
	; FILL LAST LINE OF SCREEN
	LD	HL,FVGA_FBUF + ((FVGA_ROWS - 1) * FVGA_COLS)	; LAST LINE
	LD	A,' '					; FILL CHAR
	LD	(HL),A					; COPY 1 CHAR
	LD	DE,FVGA_FBUF + ((FVGA_ROWS - 1) * FVGA_COLS) + 1	; SECOND POS IN LAST LINE
	LD	BC,FVGA_COLS - 1				; COLS PER LINE - 1
	LDIR						; FILL IT
;
	CALL	FVGA_BUFDESEL				; DESELECT FRAME BUFFER
	RET						; DONE
;
;----------------------------------------------------------------------
; REVERSE SCROLL ENTIRE SCREEN BY ONE LINE (CURSOR POSITION UNCHANGED)
;----------------------------------------------------------------------
;
FVGA_RSCROLL:
	CALL	FVGA_BUFSEL				; SELECT FRAME BUFFER
;
	; COPY "DOWN" ONE LINE
	LD	HL,FVGA_FBUF + (FVGA_COLS * (FVGA_ROWS - 1)) - 1 	; FROM END OF SECOND TO LAST LINE
	LD	DE,FVGA_FBUF + (FVGA_COLS * FVGA_ROWS) - 1	; TO END OF LAST LINE
	LD	BC,+(FVGA_ROWS - 1) * FVGA_COLS		; ALL BUT ONE LINE
	LDDR						; DO IT IN REVERSE
;
	; FILL FIRST LINE OF SCREEN
	LD	HL,FVGA_FBUF				; FIRST LINE
	LD	A,' '					; FILL CHAR
	LD	(HL),A					; COPY 1 CHAR
	LD	DE,FVGA_FBUF + 1				; SECOND POS IN FIRST LINE
	LD	BC,FVGA_COLS - 1				; COLS PER LINE - 1
	LDIR						; FILL IT
;
	CALL	FVGA_BUFDESEL				; DESELECT FRAME BUFFER
	RET						; DONE
;
;----------------------------------------------------------------------
; BLOCK COPY BC BYTES FROM HL TO DE
;----------------------------------------------------------------------
;
FVGA_BLKCPY:

	CALL	FVGA_BUFSEL				; SELECT FRAME BUFFER
	PUSH	BC					; SAVE LENGTH
	LD	BC,FVGA_FBUF				; FRAME BUFFER ADR
	ADD	HL,BC					; ADD TO SOURCE
	EX	DE,HL					; EXCHANGE
	ADD	HL,BC					; ADD TO DEST
	EX	DE,HL					; EXCHANGE
	POP	BC					; RECOVER LENGTH
	LDIR						; LDIR DOES THE COPY
	CALL	FVGA_BUFDESEL				; DESELECT FRAME BUFFER
	RET						; DONE
;
;==================================================================================================
;   FPGA VGA DRIVER - DATA
;==================================================================================================
;
FVGA_POS		.DW 	0	; CURRENT DISPLAY POSITION
FVGA_UNIT		.DB	$FF	; ASSIGNED UNIT NUMBER
;
FVGA_STR_TAG	.DB	"FVGA",0
;
;==================================================================================================
;   FVGA DRIVER - DEVICE DATA BLOCK
;==================================================================================================
;
FVGA_DDB:
	.DW	FVGA_FNTBL		; DRIVER FUNCTION TABLE ADDRESS
	.DB	'V'			; DRIVER TYPE
	.DB	$FF			; HBIOS UNIT NUMBER (FILLED DYNAMICALLY, $FF=NONE)
	.DB	0			; DRIVER UNIT NUMBER (ONLY ONE UNIT POSSIBLE)
	.DB	ERR_NONE		; DEVICE STATUS (HBIOS STATUS)
	.DW	FVGA_STR_TAG		; DRIVER TAG STRING PTR
;
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE TRAILER
;--------------------------------------------------------------------------------------------------
;
END_FVGA	.EQU	$
SIZ_FVGA	.EQU	END_FVGA - ORG_FVGA
;	
	MEMECHO	"FVGA occupies "
	MEMECHO	SIZ_FVGA
	MEMECHO	" bytes.\n"
