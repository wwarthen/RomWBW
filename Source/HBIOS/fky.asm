;__________________________________________________________________________________________________
;
;	KEYBOARD DRIVER FOR S100 T35 Z80 FPGA
;
;__________________________________________________________________________________________________
;
; TODO:
;
FKY_IO_DATA	.EQU	$03
FKY_IO_STAT	.EQU	$02
;
;__________________________________________________________________________________________________
; DATA CONSTANTS
;__________________________________________________________________________________________________
;
;
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE HEADER
;--------------------------------------------------------------------------------------------------
;
ORG_FKY	.EQU	$
;
	.DW	SIZ_FKY			; MODULE SIZE
	.DW	FKY_INITPHASE		; ADR OF INIT PHASE HANDLER
	.DB	01H			; MODULE INFO BYTE
;
FKY_INITPHASE:
	; INIT PHASE HANDLER, A=PHASE
	;CP	HB_PHASE_PREINIT	; PREINIT PHASE?
	;JP	Z,FKY_PREINIT		; DO PREINIT
	CP	HB_PHASE_INIT		; INIT PHASE?
	JP	Z,FKY_INIT		; DO INIT
	RET				; DONE
;
		DEVECHO	"FKY:"
		DEVECHO " IO="
		DEVECHO FKY_IO_DATA
		DEVECHO	"\n"
;
;__________________________________________________________________________________________________
; KEYBOARD INITIALIZATION
;__________________________________________________________________________________________________
;
FKY_INIT:
	LD	IY,FKY_DDB		; POINTER TO DDB
;
	CALL	DRV_PRTTAG_NL		; ANNOUNCE DEVICE
	LD	A,FKY_IO_DATA		; PORT SETTING
	CALL	DRV_PRTIO
;
	; CURENTLY JUST ASSUMES DEVICE IS PRESENT
	PUSH	IY			; DE := DDB PTR
	POP	DE			; ... FROM CALLER'S IY
	CALL	KBD_ADDENT		; ADD ENTRY, A := UNIT ASSIGNED
	LD	(IY+DDB_UNIT),A		; RECORD HBIOS UNIT NUMBER ASSIGNED
;	
	XOR	A			; SIGNAL SUCCESS
	RET
;
; DEVICE DATA BLOCK
;
FKY_DDB:
	.DW	FKY_FNTBL		; DRIVER FUNCTION TABLE ADDRESS				
	.DB	'K'			; DRIVER TYPE						
	.DB	$FF			; HBIOS UNIT NUMBER (FILLED DYNAMICALLY, $FF=NONE)	
	.DB	0			; DRIVER UNIT NUMBER (ONLY ONE UNIT POSSIBLE)		
	.DB	ERR_NONE		; DEVICE STATUS (HBIOS STATUS)				
	.DW	FKY_STR_TAG		; DRIVER TAG STRING PTR					

FKY_STR_TAG	.DB	"FKY",0
;
; DRIVER FUNCTION TABLE
;
FKY_FNTBL:
	.DW	FKY_STAT
	.DW	FKY_FLUSH
	.DW	FKY_READ
	.DW	FKY_DEVICE
#IF (($ - FKY_FNTBL) != (KBD_FNCNT * 2))
	.ECHO	"*** INVALID FKY FUNCTION TABLE ***\n"
	!!!!!
#ENDIF
;
;__________________________________________________________________________________________________
; KEYBOARD STATUS
;__________________________________________________________________________________________________
;
FKY_STAT:
	IN	A,(FKY_IO_STAT)		; READ STATUS PORT
	AND	$01			; MASK FOR CHAR WAITING
	JP	Z,CIO_IDLE		; RET VIA IDLE PROCESSING IF NO KEY
	RET				; ELSE RETURN WITH A=1 AND NZ
;
;__________________________________________________________________________________________________
; KEYBOARD FLUSH
;__________________________________________________________________________________________________
;
FKY_FLUSH:
	; IGNORED FOR NOW
	XOR	A
	RET
;
;__________________________________________________________________________________________________
; KEYBOARD READ
;
;   RETURNS ASCII VALUE IN E.  T35 FPGA CODE JUST RETURNS ASCII VALUE, SO THERE WILL BE NO
;   SPECIAL VALUES LIKE PGUP, ARROWS, FUNCTION KEYS, ETC.
;__________________________________________________________________________________________________
;
FKY_READ:
	CALL	FKY_STAT		; KEY READY?
	JR	Z,FKY_READ		; NOT READY, KEEP TRYING
	IN	A,(FKY_IO_DATA)		; GET THE KEY
	LD	E,A			; MOVE TO E
	LD	C,0			; NO VALUE HERE
	LD	D,0			; NO VALUE HERE
	XOR	A			; SIGNAL SUCCESS
	RET				; AND DONE
;
;__________________________________________________________________________________________________
; KEYBOARD DEVICE
;__________________________________________________________________________________________________
;
FKY_DEVICE:
	LD	D,KBDDEV_FKY		; DEVICE TYPE
	LD	E,(IY+DDB_DEVNUM)	; PHYSICAL UNIT
	XOR	A			; SIGNAL SUCCESS
	RET
;
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE TRAILER
;--------------------------------------------------------------------------------------------------
;
END_FKY	.EQU	$
SIZ_FKY	.EQU	END_FKY - ORG_FKY
;	
	MEMECHO	"FKY occupies "
	MEMECHO	SIZ_FKY
	MEMECHO	" bytes.\n"
