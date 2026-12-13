;__________________________________________________________________________________________________
;
;	CBIOS FOR SBC
;
;	BY ANDREW LYNCH, WITH INPUT FROM MANY SOURCES
;	ROMWBW ADAPTATION BY WAYNE WARTHEN
;
; THIS CBIOS IS INTENDED TO SUPPORT DRI CP/M 2.2, ZSDOS1, OR ANY
; REASONABLY COMPATIBLE CLONES.  IT IS SPECIFIC TO ROMWBW HBIOS AND
; IMPLEMENTS ROMWBW DYNAMIC DISK DRIVE MAPPING.
;
; SOME ROUTINES IN THIS CODE ARE CLOSELY DUPLICATED IN CP/M 3 AND
; BPBIOS.  WHEN MAKING CHANGES HERE, YOU SHOULD CHECK TO SEE IF
; ANALOGOUS CHANGES ARE NEEDED IN CP/M 3 OR BPBIOS.
;__________________________________________________________________________________________________
;
; TODO:
;  1) REVIEW USE OF DI/EI IN INIT
;
FALSE		.EQU	0
TRUE		.EQU	~FALSE
;
BDOS		.EQU	5		; BDOS FUNC INVOCATION VECTOR
;
; DEFINE PLATFORM STRING
;
#IFDEF PLTWBW
#DEFINE		PLTSTR	"WBW"
#ENDIF
#IFDEF PLTUNA
#DEFINE		PLTSTR	"UNA"
#ENDIF
;
; RAM DISK INITIALIZATION OPTIONS
;
CLR_NEVER	.EQU	0		; NEVER CLEAR RAM DISK
CLR_AUTO	.EQU	1		; CLEAR RAM DISK IF INVALID DIR ENTRIES
CLR_ALWAYS	.EQU	2		; ALWAYS CLEAR RAM DISK
;
; DISK OPERATION CONSTANTS
;
DOP_READ	.EQU	0		; READ OPERATION
DOP_WRITE	.EQU	1		; WRITE OPERATION
;
; DEFAULT IOBYTE VALUE:
;   CON:=TTY:	------00
;   RDR:=PTR:	----01--
;   PUN:=PTP:	--01----
;   LST:=LPT:	10------
;		========
;		10010100
;
DEF_IOBYTE	.EQU	%10010100	; DEFAULT IOBYTE VALUE
;
; SPECIAL CHARACTER DEVICES IMPLEMENTED INTERNALLY
;
DEV_BAT		.EQU	$FE		; BAT:
DEV_NUL		.EQU	$FF		; NUL:
;
#INCLUDE "../ver.inc"
;
#INCLUDE "config.asm"
;
; MEMORY LAYOUT
;
IOBYTE		.EQU	3		; LOC IN PAGE 0 OF I/O DEFINITION BYTE
CDISK		.EQU	4		; LOC IN PAGE 0 OF CURRENT DISK NUMBER 0=A,...,15=P
;
CCP_LOC		.EQU	CPM_LOC
CCP_SIZ		.EQU	$800
;
BDOS_LOC	.EQU	CCP_LOC + CCP_SIZ
BDOS_SIZ	.EQU	$E00
;
CBIOS_LOC	.EQU	BDOS_LOC + BDOS_SIZ
CBIOS_END	.EQU	CPM_END
;
MEMTOP		.EQU	$10000
;
#IFDEF PLTWBW
#INCLUDE "../HBIOS/hbios.inc"
#ENDIF
;
#IFDEF PLTUNA
#INCLUDE "../UBIOS/ubios.inc"
#ENDIF
;
	.ORG	CBIOS_LOC		; DEFINED IN LAYOUT.INC
;
;        The Story of the Stack
;
; A working stack is needed for cold boot (BOOT) and warm boot (WBOOT).
; Although neither uses the TPA, it is not a good location for these
; stacks because TPA can hold program or system extension code across
; a warm boot.  It's also a bit cleaner to have the stacks fit within
; the actual CBIOS memory area.  We also don't want to waste a big
; chunk of CBIOS space on a dedicated stack.  So... we get creative...
;
; Cold boot (BOOT) uses the top of the disk buffer pool (end of CBIOS).
; Nothing in the pool is in use there during cold boot: the init code
; runs at the bottom of the pool and the stack grows down into the init
; code slack space (checked at assembly, see SLACK).  The only buffers
; written before CP/M starts are those of the drives logged in by
; AUTOSUB, which are at the bottom of the pool.  BOOTSTK defines the
; cold boot stack location.
;
; Warm boot (WBOOT) uses the directory buffer (DIRBUF).  The buffer pool
; can NOT be used at warm boot because the buffers must survive when
; ZSDOS fast-relog is in effect (it normally is).  DIRBUF holds nothing
; that must survive a warm boot (the BDOS rereads it for each directory
; access) and the warm boot path makes no BDOS calls.  The warm boot
; stack fits easily in the 128 bytes of DIRBUF.  WBOOTSTK defines the
; warm boot stack location (defined after the DIRBUF allocation).
;
; All other entry points to CBIOS are normally called by BDOS which
; switches to its own stack when BDOS functions are invoked.  This
; stack is inherited by CBIOS and is large enough for the modest stack
; needs of CBIOS.  If an application calls CBIOS directly, it is
; expected to provide a stack of similar size to that of BDOS.
;
BOOTSTK		.EQU	CBIOS_END	; COLD BOOT STACK, TOP OF BUFFER POOL
;
; NUMBER OF DRIVES AND EXTENDED DPH (XDPH) LAYOUT.  OFFSETS ARE FROM THE
; DPH, LIKE THE ROMWBW BPBIOS.
;
NDRVS		.EQU	16		; NUMBER OF DRIVE LETTERS (A: - P:)
DPH_DIRBUF	.EQU	8		; DIRECTORY BUFFER POINTER
DPH_DPB		.EQU	10		; DPB POINTER
DPH_CSV		.EQU	12		; CSV POINTER
DPH_ALV		.EQU	14		; ALV POINTER
XD_UNIT		.EQU	16		; DISK UNIT NUMBER (BYTE)
XD_SLICE	.EQU	17		; SLICE NUMBER (BYTE)
XD_LBA		.EQU	18		; LBA OFFSET OF SLICE (DWORD)
XD_SIZE		.EQU	16 + 2 + 4	; SIZE OF ONE XDPH (DPH, UNIT, SLICE, LBA)
;
;==================================================================================================
;	CP/M JUMP VECTOR TABLE FOR INDIVIDUAL SUBROUTINES
;==================================================================================================
;
; These jumps are defined in the CP/M-80 v2.2 system guide and comprise
; the invariant part of the BIOS.
;
	JP	BOOT			; #0  - COLD START
WBOOTE	JP	WBOOT			; #1  - WARM START
	JP	CONST			; #2  - CONSOLE STATUS
	JP	CONIN			; #3  - CONSOLE CHARACTER IN
	JP	CONOUT			; #4  - CONSOLE CHARACTER OUT
	JP	LIST			; #5  - LIST CHARACTER OUT
	JP	PUNCH			; #6  - PUNCH CHARACTER OUT
	JP	READER			; #7  - READER CHARACTER IN
	JP	HOME			; #8  - MOVE HEAD TO HOME POSITION
	JP	SELDSK			; #9  - SELECT DISK
	JP	SETTRK			; #10 - SET TRACK NUMBER
	JP	SETSEC			; #11 - SET SECTOR NUMBER
	JP	SETDMA			; #12 - SET DMA ADDRESS
	JP	READ			; #13 - READ DISK
	JP	WRITE			; #14 - WRITE DISK
	JP	LISTST			; #15 - RETURN LIST STATUS
	JP	SECTRN			; #16 - SECTOR TRANSLATE
;
;==================================================================================================
;   CBIOS STAMP FOR ROMWBW
;==================================================================================================
;
; RomWBW CBIOS places the following stamp data into page zero
; at address $40.  The address range $40-$4F is reserved by CP/M
; as a scratch area for CBIOS.	This data below is copied there at
; every warm start.  It allows applications to identify RomWBW CBIOS.
; Additionally, it contains a pointer to additional CBIOS extension
; data (CBX) specific to RomWBW CBIOS.
;
; RomWBW CBIOS page zero stamp starts at $40
; $40-$41: Marker ('W', ~'W')
; $42-$43: Version bytes: major/minor, update/patch
; $44-$45: CBIOS Extension Info address
;
STPLOC	.EQU	$40
STPIMG:	.DB	'W',~'W'		; MARKER
	.DB	RMJ << 4 | RMN		; FIRST BYTE OF VERSION INFO
	.DB	RUP << 4 | RTP		; SECOND BYTE OF VERSION INFO
	.DW	CBX			; ADDRESS OF CBIOS EXT DATA
STPSIZ	.EQU	$ - STPIMG
;
; The cbios extension data (CBX) contains key information and addresses
; for the RomWBW CBIOS.	 A pointer to the start of this data is
; found in the CBIOS stamp defined above.
;
; The format of the CBX is shared with BPBIOS and CP/M 3 and they should
; be kept in sync.  The addresses and information in the CBX are primarily
; used to facilitate the dynamic disk mapping functions.  They expose
; internals used by the ASSIGN command.
;
CBX:
	.DB	2			; +0  EXTENSION VERSION
	.DW	DPHTBL			; +1  DPH TABLE (DRIVE MAP)
	.DW	DPH0			; +3  DPH ADDRESS OF THE FIRST XDPH
	.DB	XD_SIZE			; +5  SIZE OF ONE XDPH
	.DB	NDRVS			; +6  NUMBER OF DPH TABLE ENTRIES
	.DB	XD_UNIT			; +7  OFFSET OF DISK UNIT FROM DPH (SIGNED)
	.DB	XD_SLICE		; +8  OFFSET OF SLICE FROM DPH (SIGNED)
	.DW	DSKBLD			; +9  REBUILD CSV/ALV BUFFERS, A := DRIVES REMOVED
	.DW	HEAPEND - BUFPOOL	; +11 DISK BUFFER SPACE (BYTES)
	.DW	DPB_ROM			; +13 DPB FOR MEDIA ID 1 (MID_MDROM)
	.DB	DPBSIZ			; +15 SIZE OF ONE DPB
	.DW	DEVMAP			; +16 CHARACTER DEVICE MAP
;
CBXSIZ	.EQU	$ - CBX
	.ECHO	"CBIOS extension info occupies "
	.ECHO	CBXSIZ
	.ECHO	" bytes.\n"
;
;==================================================================================================
; CHARACTER DEVICE MAPPING
;==================================================================================================
;
;	MAP LOGICAL CHARACTER DEVICES TO PHYSICAL CHARACTER DEVICES
;
; IOBYTE (0003H)
; ==============
;
;      Device	      LST:    PUN:    RDR:    CON:
; Bit positions	      7 6     5 4     3 2     1 0
;
; Dec	Binary
;
;  0	  00	      TTY:    TTY:    TTY:    TTY:
;  1	  01	      CRT:    PTP:    PTR:    CRT:
;  2	  10	      LPT:    UP1:    UR1:    BAT:
;  3	  11	      UL1:    UP2:    UR2:    UC1:
;
; TTY:	Teletype device (slow speed console)
; CRT:	Cathode ray tube device (high speed console)
; BAT:	Batch processing (input from RDR:, output to LST:)
; UC1:	User-defined console
; PTR:	Paper tape reader (high speed reader)
; UR1:	User-defined reader #1
; UR2:	User-defined reader #2
; PTP:	Paper tape punch (high speed punch)
; UP1:	User-defined punch #1
; UP2:	User-defined punch #2
; LPT:	Line printer
; UL1:	User-defined list device #1
;
#IFDEF PLTUNA

LD_TTY	.EQU	0		; -> COM0:
LD_CRT	.EQU	0		; -> CRT:
LD_BAT	.EQU	DEV_BAT
LD_UC1	.EQU	0		; -> COM1:
LD_PTR	.EQU	0		; -> COM1:
LD_UR1	.EQU	0		; -> COM2:
LD_UR2	.EQU	0		; -> COM3:
LD_PTP	.EQU	0		; -> COM1:
LD_UP1	.EQU	0		; -> COM2:
LD_UP2	.EQU	0		; -> COM3:
LD_LPT	.EQU	0		; -> LPT0:
LD_UL1	.EQU	0		; -> LPT1:

#ELSE

LD_TTY	.EQU	CIO_CONSOLE	; -> COM0:
LD_CRT	.EQU	CIO_CONSOLE	; -> CRT:
LD_BAT	.EQU	DEV_BAT
LD_UC1	.EQU	CIO_CONSOLE	; -> COM1:
LD_PTR	.EQU	CIO_CONSOLE	; -> COM1:
LD_UR1	.EQU	CIO_CONSOLE	; -> COM2:
LD_UR2	.EQU	CIO_CONSOLE	; -> COM3:
LD_PTP	.EQU	CIO_CONSOLE	; -> COM1:
LD_UP1	.EQU	CIO_CONSOLE	; -> COM2:
LD_UP2	.EQU	CIO_CONSOLE	; -> COM3:
LD_LPT	.EQU	CIO_CONSOLE	; -> LPT0:
LD_UL1	.EQU	CIO_CONSOLE	; -> LPT1:

#ENDIF
;
DEVMAP:
;
	; CONSOLE (CON:)
	.DB	LD_TTY			; CON:=TTY: (IOBYTE XXXXXX00)
	.DB	LD_CRT			; CON:=CRT: (IOBYTE XXXXXX01)
	.DB	LD_BAT			; CON:=BAT: (IOBYTE XXXXXX10)
	.DB	LD_UC1			; CON:=UC1: (IOBYTE XXXXXX11)
	; READER (RDR:)
	.DB	LD_TTY			; RDR:=TTY: (IOBYTE XXXX00XX)
	.DB	LD_PTR			; RDR:=PTR: (IOBYTE XXXX01XX)
	.DB	LD_UR1			; RDR:=UR1: (IOBYTE XXXX10XX)
	.DB	LD_UR2			; RDR:=UR2: (IOBYTE XXXX11XX)
	; PUNCH (PUN:)
	.DB	LD_TTY			; PUN:=TTY: (IOBYTE XX00XXXX)
	.DB	LD_PTP			; PUN:=PTP: (IOBYTE XX01XXXX)
	.DB	LD_UP1			; PUN:=UP1: (IOBYTE XX10XXXX)
	.DB	LD_UP2			; PUN:=UP2: (IOBYTE XX11XXXX)
	; LIST (LST:)
	.DB	LD_TTY			; LST:=TTY: (IOBYTE 00XXXXXX)
	.DB	LD_CRT			; LST:=CRT: (IOBYTE 01XXXXXX)
	.DB	LD_LPT			; LST:=LPT: (IOBYTE 10XXXXXX)
	.DB	LD_UL1			; LST:=UL1: (IOBYTE 11XXXXXX)
;
;==================================================================================================
;   DRIVE MAPPING TABLE (DPH TABLE)
;==================================================================================================
;
; Disk mapping is done using a drive map table (DPH table) which is filled
; in at cold boot.  See the DRVMAP and DSKBLD routines.  The
; drive map is a table of 16 DPH pointers, one per drive letter (A: - P:).
; A zero pointer means the drive letter is not assigned.  The standard
; CP/M DPH structure is extended here to store the BIOS disk unit,
; slice, and LBA offset of the slice.  This results in an extended DPH
; (XDPH) of 22 bytes per drive.  The DPH pointer points to
; the start of the standard DPH.  The offsets used are the same as
; BPBIOS and CP/M 3.
;
;       DPH+0:  STANDARD CP/M 2.2 DPH (16 BYTES)
;       DPH+16: BIOS DISK UNIT # (BYTE)		XD_UNIT
;       DPH+17: DISK SLICE NUMBER (BYTE)	XD_SLICE
;       DPH+18: LBA OFFSET OF SLICE (DWORD)	XD_LBA
;
;
;                    DRV A   DRV B         DRV P
;                  +-------+-------+-----+-------+
;          DPHTBL: |  DPH  |  DPH  | ... |  DPH  |  (0000H = NOT ASSIGNED)
;                  +--+--16+-+---16+-----+-+---16+
;                     |      |             |
;                     |      +-> [DPH]     +-> [DPH]
;                     |
;                     |<------------------ STANDARD CP/M DPH ----------------->|
;                     v-----+-------+-------+-------+--------+-----+-----+-----+------+-------+--------+
;                DPH: | XLT | 0000H | 0000H | 0000H | DIRBUF | DPB | CSV | ALV | UNIT | SLICE | LBAOFF |
;                     +---16+-----16+-----16+-----16+------16+--+16+--+16+--+16+-----8+------8+------32+
;                                                               |     |     |
;                                                               |     |     +----------+
;                       +---------------------------------------+     |                |
;                       |                                             V-------------+  V-------------+
;                       |                                             |   CSV BUF   |  |   ALV BUF   |
;                       |                                             +-------------+  +-------------+
;                       |                                               (SIZE BY DEVICE CLASS, SEE DSKBLD)
;                       |
;                       V-----+-----+-----+-----+-----+-----+-----+-----+-----+-----+
;                  DPB: | SPT | BSH | BLM | EXM | DSM | DRM | AL0 | AL1 | CKS | OFF |
;                       +---16+----8+----8+----8+---16+---16+----8+----8+---16+---16+
;                       |<------------------- STANDARD CP/M DPB ------------------->|
;
;==================================================================================================
;   BIOS FUNCTIONS
;==================================================================================================
;
;__________________________________________________________________________________________________
BOOT:
	; STANDARD BOOT INVOCATION
	LD	SP,BOOTSTK		; COLD BOOT STACK (TOP OF BUFFER POOL)
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nCBIOS Starting...$"
#ENDIF
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nStarting INIT routine...$"
#ENDIF
;
	; THE INITIALIZATION CODE RUNS IN PLACE IN THE BUFFER POOL.  DSKBLD
	; ONLY SETS THE CSV/ALV POINTERS, NOTHING IS WRITTEN TO THE BUFFER
	; POOL UNTIL THE BDOS LOGS IN A DRIVE (SEE AUTOSUB).
;
	CALL	INIT		; PERFORM COLD BOOT ROUTINE
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nResetting CP/M...$"
#ENDIF
	CALL	RESCPM		; RESET CPM
;
#IF AUTOSUBMIT
  #IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nPerforming Auto Submit...$"
  #ENDIF
	CALL	AUTOSUB		; PREP AUTO SUBMIT, IF APPROPRIATE
#ENDIF
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nLaunching CP/M...$"
#ENDIF
;
	JR	GOCPM		; THEN OFF TO CP/M WE GO...
;
;__________________________________________________________________________________________________
REBOOT:
	; RESTART, REPLACES BOOT AFTER INIT
#IFDEF PLTUNA
	; FOR UNA, COLD BOOT
	DI				; NO INTERRUPTS
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,0			; ROM BOOT BANK
	CALL	$FFFD			; DO IT (RST 08 NOT SAFE HERE)
#ENDIF
;
#IFDEF PLTWBW
	; WARM START
	LD	BC,BC_SYSRES_WARM	; SYSTEM WARM RESTART
	CALL	HB_INVOKE		; CALL HBIOS
#ENDIF
;
	; JUMP TO RESTART ADDRESS
	JP	0
;
;__________________________________________________________________________________________________
WBOOT:
;
#IFDEF PLTWBW
	; GIVE HBIOS A CHANCE TO DIAGNOSE ISSUES, PRIMARILY
	; THE OCCURRENCE OF A Z180 INVALID OPCODE TRAP
	POP	HL			; SAVE PC FOR DIAGNOSIS
	LD	SP,WBOOTSTK		; WARM BOOT STACK (IN DIRBUF)
;
	LD	BC,BC_SYSRES_USER	; HBIOS USER RESET FUNCTION
	RST	08			; DO IT
#ELSE
	LD	SP,WBOOTSTK		; WARM BOOT STACK (IN DIRBUF)
#ENDIF
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\n*WARM BOOT*$"
#ENDIF
;
#IFDEF PLTWBW
	; RESTORE COMMAND PROCESSOR FROM CACHE IN HB BANK
	LD	B,BF_SYSSETCPY		; HBIOS FUNC: SETUP BANK COPY
	LD	DE,(BNKBIOS)		; D = DEST (USER BANK), E = SRC (BIOS BANK)
	LD	HL,CCP_SIZ		; HL = COPY LEN = SIZE OF COMMAND PROCESSOR
	RST	08			; DO IT
	LD	B,BF_SYSBNKCPY		; HBIOS FUNC: PERFORM BANK COPY
	LD	HL,(CCPBUF)		; COPY FROM FIXED LOCATION IN HB BANK
	LD	DE,CCP_LOC		; TO CCP LOCATION IN USR BANK
	RST	08			; DO IT
#ELSE
	; RESTORE COMMAND PROCESSOR FROM UNA BIOS CACHE
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKBIOS)		; UBIOS_PAGE (SEE PAGES.INC)
	RST	08			; DO IT
	PUSH	DE			; SAVE PREVIOUS BANK
;
	LD	HL,(CCPBUF)		; ADDRESS OF CCP BUF IN BIOS MEM
	LD	DE,CCP_LOC		; ADDRESS IN HI MEM OF CCP
	LD	BC,CCP_SIZ		; SIZE OF CCP
	LDIR				; DO IT
;
	LD	BC,$01FB		; UNA FUNC = SET BANK
	POP	DE			; RECOVER OPERATING BANK
	RST	08			; DO IT
#ENDIF
;
	; SOME APPLICATIONS STEAL THE BDOS SERIAL NUMBER STORAGE
	; AREA (FIRST 6 BYTES OF BDOS) ASSUMING IT WILL BE RESTORED
	; AT WARM BOOT BY RELOADING OF BDOS.  WE DON'T WANT TO RELOAD
	; BDOS, SO INSTEAD THE SERIAL NUMBER STORAGE IS FIXED HERE
	; SO THAT THE DRI SERIAL NUMBER VERIFICATION DOES NOT FAIL
	LD	HL,BDOS_LOC
	LD	BC,6
	XOR	A
	CALL	FILL
;
	CALL	RESCPM		; RESET CPM
	JR	GOCPM		; THEN OFF TO CP/M WE GO...
;
;__________________________________________________________________________________________________
RESCPM:
;
	LD	A,$C3			; LOAD A WITH 'JP' INSTRUCTION (USED BELOW)
;
	; CPU RESET / RST 0 / JP 0 -> WARM START CP/M
	LD	($0000),A		; JP OPCODE GOES HERE
	LD	HL,WBOOTE		; GET WARM BOOT ENTRY ADDRESS
	LD	($0001),HL		; AND PUT IT AT $0001

	; CALL 5 -> INVOKE BDOS
	LD	($0005),A		; JP OPCODE AT $0005
	LD	HL,BDOS_LOC + 6		; GET BDOS ENTRY ADDRESS
	LD	($0006),HL		; PUT IT AT $0006
;
	; INSTALL ROMWBW CBIOS PAGE ZERO STAMP AT $40
	LD	HL,STPIMG		; FROM STAMP DATA IMAGE
	LD	DE,STPLOC		; TO IT'S LOCATION IN PAGE ZERO
	LD	BC,STPSIZ		; SIZE OF BLOCK TO COPY
	LDIR				; DO IT
;
	; RESET (DE)BLOCKING ALGORITHM
	CALL	BLKRES
;
	; DEFAULT DMA ADDRESS
	LD	BC,$80			; DEFAULT DMA ADDRESS IS $80
	CALL	SETDMA			; SET IT
;
	RET
;
;__________________________________________________________________________________________________
GOCPM:
;
	; ENSURE VALID DISK AND JUMP TO CCP
	LD	A,(CDISK)		; GET CURRENT USER/DISK
	AND	$0F			; ISOLATE DISK PART
	LD	C,A			; SETUP C WITH CURRENT USER/DISK, ASSUME IT IS OK
	CALL	DSK_STATUS		; CHECK DISK STATUS
	JR	Z,CURDSK		; ZERO MEANS OK
	LD	A,(DEFDRIVE)		; CURRENT DRIVE NOT READY, USE DEFAULT
	JR	GOCCP			; JUMP TO COMMAND PROCESSOR
CURDSK:
	LD	A,(CDISK)		; GET CURRENT USER/DISK
GOCCP:
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nTransfer to CCP...$"
#ENDIF
;
	LD	C,A			; SETUP C WITH CURRENT USER/DISK, ASSUME IT IS OK
	JP	CCP_LOC			; JUMP TO COMMAND PROCESSOR
;
;
;==================================================================================================
;   CHARACTER BIOS FUNCTIONS
;==================================================================================================
;
;__________________________________________________________________________________________________
CONST:
; CONSOLE STATUS, RETURN $FF IF CHARACTER READY, $00 IF NOT
;
	LD	B,BF_CIOIST	; B = FUNCTION
	LD	HL,CIOST	; HL = ADDRESS OF COMPLETION ROUTINE
	JR	CONIO
;
;__________________________________________________________________________________________________
CONIN:
; CONSOLE CHARACTER INTO REGISTER A
;
	LD	B,BF_CIOIN	; B = FUNCTION
	LD	HL,CIOIN	; HL = ADDRESS OF COMPLETION ROUTINE
	JR	CONIO

;__________________________________________________________________________________________________
CONOUT:
; CONSOLE CHARACTER OUTPUT FROM REGISTER C
;
	LD	B,BF_CIOOUT	; B = FUNCTION
	POP	HL		; NO COMPLETION ROUTINE, SETUP DIRECT RETURN TO CALLER
	LD	E,C		; E = CHARACTER TO SEND
;	JR	CONIO		; COMMENTED OUT, FALL THROUGH OK
;
;__________________________________________________________________________________________________
CONIO:
;
	LD	A,(IOBYTE)	; GET IOBYTE
	AND	$03		; ISOLATE RELEVANT IOBYTE BITS FOR CONSOLE
	;OR	$00		; PUT LOGICAL DEVICE IN BITS 2-3 (CON:=$00, RDR:=$04, PUN:=$08, LST:=$0C
	JR	CIO_DISP
;
;__________________________________________________________________________________________________
LIST:
; LIST CHARACTER FROM REGISTER C
;
	LD	B,BF_CIOOUT	; B = FUNCTION
	POP	HL		; NO COMPLETION ROUTINE, SETUP DIRECT RETURN TO CALLER
	LD	E,C		; E = CHARACTER TO SEND
	JR	LISTIO
;
;__________________________________________________________________________________________________
LISTST:
; RETURN LIST STATUS (0 IF NOT READY, 1 IF READY)
;
	LD	B,BF_CIOOST	; B = FUNCTION
	LD	HL,CIOST	; HL = ADDRESS OF COMPLETION ROUTINE
	;JR	LISTIO		; COMMENTED OUT, FALL THROUGH OK
;
;__________________________________________________________________________________________________
LISTIO:
;
	LD	A,(IOBYTE)	; GET IOBYTE
	RLCA			; SHIFT RELEVANT BITS TO BITS 0-1
	RLCA
	AND	$03		; ISOLATE RELEVANT IOBYTE BITS FOR LST:
	OR	$0C		; PUT LOGICAL DEVICE IN BITS 2-3 (CON:=$00, RDR:=$04, PUN:=$08, LST:=$0C
	JR	CIO_DISP
;
;__________________________________________________________________________________________________
PUNCH:
; PUNCH CHARACTER FROM REGISTER C
;
	LD	B,BF_CIOOUT	; B = FUNCTION
	POP	HL		; NO COMPLETION ROUTINE, SETUP DIRECT RETURN TO CALLER
	LD	E,C		; E = CHARACTER TO SEND
	;JR	PUNCHIO		; COMMENTED OUT, FALL THROUGH OK
;
;__________________________________________________________________________________________________
PUNCHIO:
;
	LD	A,(IOBYTE)	; GET IOBYTE
	RLCA			; SHIFT RELEVANT BITS TO BITS 0-1
	RLCA
	RLCA
	RLCA
	AND	$03		; ISOLATE RELEVANT IOBYTE BITS FOR PUN:
	OR	$08		; PUT LOGICAL DEVICE IN BITS 2-3 (CON:=$00, RDR:=$04, PUN:=$08, LST:=$0C
	JR	CIO_DISP
;
;__________________________________________________________________________________________________
READER:
; READ CHARACTER INTO REGISTER A FROM READER DEVICE
;
	LD	B,BF_CIOIN	; B = FUNCTION
	LD	HL,CIOIN	; HL = ADDRESS OF COMPLETION ROUTINE
	JR	READERIO
;
;__________________________________________________________________________________________________
READERST:
; RETURN READER STATUS (0 IF NOT READY, 1 IF READY)
;
	LD	B,BF_CIOIST	; B = FUNCTION
	LD	HL,CIOST	; HL = ADDRESS OF COMPLETION ROUTINE
;	JR	READERIO	; COMMENTED OUT, FALL THROUGH OK
;
;__________________________________________________________________________________________________
READERIO:
;
	LD	A,(IOBYTE)	; GET IOBYTE
	RRCA			; SHIFT RELEVANT BITS TO BITS 0-1
	RRCA
	AND	$03		; ISOLATE RELEVANT IOBYTE BITS FOR RDR:
	OR	$04		; PUT LOGICAL DEVICE IN BITS 2-3 (CON:=$00, RDR:=$04, PUN:=$08, LST:=$0C
	JR	CIO_DISP
;
;__________________________________________________________________________________________________
CIOIN:
; COMPLETION ROUTINE FOR CHARACTER INPUT FUNCTIONS
;
	LD	A,E		; MOVE CHARACTER RETURNED TO A
	RET			; FALL THRU
;;
;;__________________________________________________________________________________________________
;CIOOUT:
;; COMPLETION ROUTINE FOR CHARACTER OUTPUT FUNCTIONS
;;
;	RET
;
;__________________________________________________________________________________________________
CIOST:
; COMPLETION ROUTINE FOR CHARACTER STATUS FUNCTIONS (IST/OST)
;
#IFDEF PLTUNA
	LD	A,E
#ENDIF
	OR	A		; SET FLAGS
	RET	Z		; NO CHARACTERS WAITING (IST) OR OUTPUT BUF FULL (OST)
	OR	$FF		; $FF SIGNALS READY TO READ (IST) OR WRITE (OST)
	RET
;
;==================================================================================================
;   CHARACTER DEVICE INTERFACE
;==================================================================================================
;
; ROUTING FOR CHARACTER DEVICE FUNCTIONS
;   A = INDEX INTO DEVICE MAP BASED ON IOBYTE BIOS REQUEST (0-15)
;   B = FUNCTION REQUESTED: BF_CIO(IN/OUT/IST/OST)
;   E = CHARACTER (IF APPLICABLE TO FUNCTION)
;   HL = ADDRESS OF COMPLETION ROUTINE
;
CIO_DISP:
	PUSH	HL		; PUT COMPLETION ROUTINE ON STACK

	; LOOKUP IOBYTE MAPPED DEVICE CODE
	LD	HL,DEVMAP	; HL = ADDRESS OF DEVICE MAP
	CALL	ADDHLA		; ADD OFFSET
	LD	A,(HL)		; LOOKUP DEVICE CODE

	CP	DEV_BAT		; CHECK FOR SPECIAL DEVICE (BAT, NUL)
	JR	NC,CIO_DISP1	; HANDLE SPECIAL DEVICE (Z IF BAT:)
#IFDEF PLTUNA
	LD	C,B		; MOVE FUNCTION TO C
	LD	B,A		; DEVICE GOES IN B
#ELSE
	LD	C,A		; SAVE IN C FOR BIOS USAGE
#ENDIF
	RST	08		; RETURN VIA COMPLETION ROUTINE SET AT START
	RET

CIO_DISP1:
	; HANDLE SPECIAL DEVICES.  B = FUNCTION, E = CHARACTER (ALSO FOR UNA)
	JR	NZ,CIO_NUL	; NOT BAT:, MUST BE NUL:
;
; BAT: IS A PSEUDO DEVICE REDIRECTING INPUT TO READER AND OUTPUT TO LIST
;
CIO_BAT:
	LD	C,E		; PUT CHAR BACK IN C
	LD	A,B		; GET REQUESTED FUNCTION
	CP	BF_CIOIN	; INPUT?
	JR	Z,READER	; -> READER
	CP	BF_CIOIST	; INPUT STATUS?
	JR	Z,READERST	; -> READER
	CP	BF_CIOOUT	; OUTPUT?
	JR	Z,LIST		; -> LIST
	JR	LISTST		; ELSE OUTPUT STATUS -> LIST
;
; NUL: IS A DUMMY DEVICE.  OUTPUT IS DISCARDED AND OUTPUT STATUS IS
; READY.  INPUT STATUS IS NOT READY, BUT INPUT RETURNS EOF (^Z) AT ONCE.
; THE COMPLETION ROUTINE (CIOIN/CIOST) TAKES THE RESULT FROM A OR E.
;
CIO_NUL:
	LD	E,$1A		; INPUT RETURNS EOF (^Z) VIA CIOIN
	LD	A,B		; FUNCTION
	SUB	BF_CIOIST	; IST -> 0 (NOT READY), OST -> 1 (READY)
	RET	C		; IF NOT STATUS (IN/OUT), DONE
	LD	E,A		; CIOST USES E UNDER UNA
	RET
;
;==================================================================================================
;   DISK BIOS FUNCTIONS
;==================================================================================================
;
;__________________________________________________________________________________________________
SELDSK:
; SELECT DISK NUMBER FOR SUBSEQUENT DISK OPS
#IF DSKTRACE
	CALL	PRTSELDSK
#ENDIF
;
	JP	DSK_SELECT
;
;__________________________________________________________________________________________________
HOME:
; SELECT TRACK 0 (BC = 0) AND FALL THRU TO SETTRK
#IF DSKTRACE
	CALL	PRTHOME
#ENDIF
;
	LD	A,(HSTWRT)	; CHECK FOR PENDING WRITE
	OR	A		; SET FLAGS
	JR	NZ,HOMED	; BUFFER IS DIRTY
	LD	(HSTACT),A	; CLEAR HOST ACTIVE FLAG
;
HOMED:
	LD	BC,0
;
;__________________________________________________________________________________________________
SETTRK:
; SET TRACK GIVEN BY REGISTER BC
	LD	(SEKTRK),BC
	RET
;
;__________________________________________________________________________________________________
SETSEC:
; SET SECTOR GIVEN BY REGISTER BC
	LD	(SEKSEC),BC
	RET
;
;__________________________________________________________________________________________________
SECTRN:
; SECTOR TRANSLATION FOR SKEW, HARD CODED 1:1, NO SKEW IMPLEMENTED
	LD	H,B
	LD	L,C
	RET
;
;__________________________________________________________________________________________________
SETDMA:
	LD	(DMAADR),BC
	RET
;
;__________________________________________________________________________________________________
READ:
	LD	A,DOP_READ
	JR	READWRITE
;
;__________________________________________________________________________________________________
WRITE:
	LD	A,C
	LD	(WRTYPE),A	; SAVE WRITE TYPE
	LD	A,DOP_WRITE
	; FALL THRU TO READWRITE
;
;__________________________________________________________________________________________________
READWRITE:
	LD	(DSKOP),A	; SET THE ACTIVE DISK OPERATION
	JR	BLKRW
;
;==================================================================================================
;   BLOCKED READ/WRITE (BLOCK AND BUFFER FOR 512 BYTE SECTOR)
;==================================================================================================
;
;__________________________________________________________________________________________________
;
; RESET (DE)BLOCKING ALGORITHM - JUST MARK BUFFER INVALID
; NOTE: BUFFER CONTENTS INVALIDATED, BUT RETAIN ANY PENDING WRITE
;
BLKRES:
	XOR	A
	LD	(HSTACT),A	; BUFFER NO LONGER VALID
	LD	(UNACNT),A	; CLEAR UNALLOC COUNT

	RET
;
;__________________________________________________________________________________________________
;
; FLUSH (DE)BLOCKING ALGORITHM - DO PENDING WRITES
;
BLKFLSH:
	; CHECK FOR BUFFER WRITTEN (DIRTY)
	LD	A,(HSTWRT)	; GET BUFFER WRITTEN FLAG
	OR	A
	RET	Z		; NOT DIRTY, RETURN WITH A=0 AND Z SET

	; CLEAR THE BUFFER WRITTEN FLAG (EVEN IF A WRITE ERROR OCCURS)
	XOR	A		; Z = 0
	LD	(HSTWRT),A	; SAVE IT

	; DO THE WRITE AND RETURN RESULT
	JP	DSK_WRITE

#IF WRTCACHE

WRT_ALC	.EQU	0			; WRITE TO ALLOCATED
WRT_DIR	.EQU	1			; WRITE TO DIRECTORY
WRT_UNA	.EQU	2			; WRITE TO UNALLOCATED

;
;__________________________________________________________________________________________________
;
; (DE)BLOCKING READ/WRITE ROUTINE.  MANAGES PHYSICAL DISK BUFFER AND CALLS
; PHYSICAL READ/WRITE ROUTINES APPROPRIATELY.
;
BLKRW:
#IF DSKTRACE
	CALL	PRTDSKOP
#ENDIF

	; FIX!!! WE ABORT ON FIRST ERROR, DRI SEEMS TO PASS ERROR STATUS TO THE END!!!

	; IF WRITE OPERATION, GO TO SPECIAL WRITE PROCESSING
	LD	A,(DSKOP)	; GET REQUESTED OPERATION
	CP	DOP_WRITE	; WRITE
	JR	Z,BLKRW1	; GO TO WRITE PROCESSING

	; OTHERWISE, CLEAR OUT ANY SEQUENTIAL, UNALLOC WRITE PROCESSING
	; AND GO DIRECTLY TO MAIN I/O
	XOR	A		; ZERO TO A
	LD	(WRTYPE),A	; SET WRITE TYPE = 0 (WRT_ALC) TO ENSURE READ OCCURS
	LD	(UNACNT),A	; SET UNACNT TO ABORT SEQ WRITE PROCESSING

	JR	BLKRW4		; GO TO I/O

BLKRW1:
	; WRITE PROCESSING
	; CHECK FOR FIRST WRITE TO UNALLOCATED BLOCK
	LD	A,(WRTYPE)	; GET WRITE TYPE
	CP	WRT_UNA		; IS IT WRITE TO UNALLOC?
	JR	NZ,BLKRW2	; NOPE, BYPASS

	; INITIALIZE START OF SEQUENTIAL WRITING TO UNALLOCATED BLOCK
	; AND THEN TREAT SUBSEQUENT PROCESSING AS A NORMAL WRITE
	CALL	UNA_INI		; INITIALIZE SEQUENTIAL WRITE TRACKING
	XOR	A		; A = 0 = WRT_ALC
	LD	(WRTYPE),A	; NOW TREAT LIKE WRITE TO ALLOCATED

BLKRW2:
	; IF WRTYPE = WRT_ALC AND SEQ WRITE, GOTO BLKRW7 (SKIP READ)
	OR	A		; NOTE: A WILL ALREADY HAVE THE WRITE TYPE HERE
	JR	NZ,BLKRW3	; NOT TYPE = 0 = WRT_ALC, SO MOVE ON

	CALL	UNA_CHK		; CHECK FOR CONTINUATION OF SEQ WRITES TO UNALLOCATED BLOCK
	JR	NZ,BLKRW3	; NOPE, ABORT

	; WE MATCHED EVERYTHING, TREAT AS WRITE TO UNALLOCATED BLOCK
	LD	A,WRT_UNA	; WRITE TO UNALLOCATED
	LD	(WRTYPE),A	; SAVE WRITE TYPE

	CALL	UNA_INC		; INCREMENT SEQUENTIAL WRITE TRACKING
	JR	BLKRW4		; PROCEED TO I/O PROCESSING

BLKRW3:
	; NON-SEQUENTIAL WRITE DETECTED, STOP ANY FURTHER CHECKING
	XOR	A		; ZERO
	LD	(UNACNT),A	; CLEAR UNALLOCATED WRITE COUNT

BLKRW4:
	; START OF ACTUAL I/O PROCESSING
	CALL	BLK_XLT		; DO THE LOGICAL TO PHYSICAL MAPPING: SEK... -> XLT...
	CALL	BLK_CMP		; IS THE DESIRED PHYSICAL BLOCK IN BUFFER?
	JR	Z,BLKRW6	; BLOCK ALREADY IN ACTIVE BUFFER, NO READ REQUIRED

	; AT THIS POINT, WE KNOW WE NEED TO READ THE TARGET PHYSICAL SECTOR
	; IT MAY ACTUALLY BE A PREREAD FOR A SUBSEQUENT WRITE, BUT THAT IS OK

	; FIRST, FLUSH CURRENT BUFFER CONTENTS
	CALL	BLKFLSH		; FLUSH PENDING WRITES
	RET	NZ		; ABORT ON ERROR

	; IMPLEMENT THE TRANSLATED VALUES
	CALL	BLK_SAV		; SAVE XLAT VALUES: XLT... -> HST...

	; IF WRITE TO UNALLOC BLOCK, BYPASS READ, LEAVES BUFFER UNDEFINED
	LD	A,(WRTYPE)	; GET THE WRITE TYPE
	CP	WRT_UNA		; WRITING TO UNALLOC BLOCK?
	JR	Z,BLKRW6	; IF SO, SKIP THE READ

	; DO THE ACTUAL READ
	CALL	DSK_READ	; READ PHYSICAL SECTOR INTO BUFFER
	JR	Z,BLKRW6	; GOOD READ, CONTINUE

	; IF READ FAILED, RESET (DE)BLOCKING ALGORITHM AND RETURN ERROR
	PUSH	AF		; SAVE ERROR STATUS
	CALL	BLKRES		; INVALIDATE (DE)BLOCKING BUFFER
	POP	AF		; RECOVER ERROR STATUS
	RET			; ERROR RETURN

BLKRW6:
	; CHECK TYPE OF OPERATIONS, IF WRITE, THEN GO TO WRITE PROCESSING
	LD	A,(DSKOP)	; GET PENDING OPERATION
	CP	DOP_WRITE	; IS IT A WRITE?
	JR	Z,BLKRW7	; YES, GO TO WRITE PROCESSING

	; THIS IS A READ OPERATION, WE ALREADY DID THE I/O, NOW JUST DEBLOCK AND RETURN
	CALL	BLK_DEBLOCK	; EXTRACT DATA FROM BLOCK
	XOR	A		; NO ERROR
	RET			; ALL DONE

BLKRW7:
	; THIS IS A WRITE OPERATION, INSERT DATA INTO BLOCK
	CALL	BLK_BLOCK	; INSERT DATA INTO BLOCK

	; MARK THE BUFFER AS WRITTEN
	LD	A,TRUE		; BUFFER DIRTY = TRUE
	LD	(HSTWRT),A	; SAVE IT

	; CHECK WRITE TYPE, IF WRT_DIR, FORCE THE PHYSICAL WRITE
	LD	A,(WRTYPE)	; GET WRITE TYPE
	CP	WRT_DIR		; 1 = DIRECTORY WRITE
	JP	Z,BLKFLSH	; FLUSH PENDING WRITES AND RETURN STATUS

	XOR	A		; ALL IS WELL, SET RETURN CODE 0
	RET			; RETURN
;
;__________________________________________________________________________________________________
;
; INITIALIZE TRACKING OF SEQUENTIAL WRITES INTO UNALLOCATED BLOCK
; SETUP UNA... VARIABLES
;
UNA_INI:
	; COPY SEKDSK/TRK/SEC TO UNA...
	LD	HL,SEK
	LD	DE,UNA
	LD	BC,UNASIZ
	LDIR

	; SETUP UNACNT AND UNASPT
	LD	HL,(SEKDPH)	; HL POINTS TO DPH
	LD	DE,DPH_DPB	; OFFSET OF DPB ADDRESS IN DPH
	ADD	HL,DE		; HL PIONTS TO DPB ENTRY IN DPH
	LD	A,(HL)		; DEREFERENCE HL
	INC	HL		; ... TO GET
	LD	H,(HL)		; ... DPB ADDRESS
	LD	L,A		; ... SO HL NOW POINTS TO DPB ADDRESS
	LD	C,(HL)		; DEREFERENCE HL
	INC	HL		; ... INTO BC SO THAT
	LD	B,(HL)		; ... BC NOW HAS SPT
	LD	(UNASPT),BC	; SAVE SECTORS PER TRACK
	INC	HL		; SKIP BSH
	INC	HL		; POINT TO BLM
	LD	A,(HL)		; GET BLM
	INC	A		; RECORDS PER BLOCK = BLM + 1
	LD	(UNACNT),A	; SAVE IT

	RET
;
;__________________________________________________________________________________________________
;
; CHECK FOR CONTINUATION OF SEQUENTIAL WRITES TO UNALLOCATED BLOCK
; SEE IF UNACNT > 0 AND UNA... VARIABLES MATCH SEK... VARIABLES
;
UNA_CHK:
	LD	A,(UNACNT)	; GET THE COUNTER
	OR	A
	JR	NZ,UNA_CHK1	; IF NOT DONE WITH BLOCK, KEEP CHECKING

	; CNT IS NOW ZERO, EXHAUSTED RECORDS IN ONE BLOCK!
	DEC	A		; HACK TO SET NZ
	RET			; RETURN WITH NZ

UNA_CHK1:
	; COMPARE UNA... VARIABLES WITH SEK... VARIABLES
	LD	HL,SEK
	LD	DE,UNA
	LD	B,UNASIZ
	JR	BLK_CMPLOOP
;
;__________________________________________________________________________________________________
;
; INCREMENT THE SEQUENTIAL WRITE TRACKING VARIABLES
; TO REFLECT THE NEXT RECORD (TRK/SEC) WE EXPECT
;
UNA_INC:
	; DECREMENT THE BLOCK RECORD COUNT
	LD	HL,UNACNT
	DEC	(HL)

	; INCREMENT THE SECTOR
	LD	DE,(UNASEC)
	INC	DE
	LD	(UNASEC),DE

	; CHECK FOR END OF TRACK
	LD	HL,(UNASPT)
	XOR	A
	SBC	HL,DE
	RET	NZ

	; HANDLE END OF TRACK
	LD	(UNASEC),HL	; SECTOR BACK TO 0 (NOTE: HL=0 AT THIS POINT)
	LD	HL,(UNATRK)	; GET CURRENT TRACK
	INC	HL		; BUMP IT
	LD	(UNATRK),HL	; SAVE IT

	RET
#ELSE
;
;__________________________________________________________________________________________________
;
; (DE)BLOCKING READ/WRITE ROUTINE.  MANAGES PHYSICAL DISK BUFFER AND CALLS
; PHYSICAL READ/WRITE ROUTINES APPROPRIATELY.
;
BLKRW:
#IF DSKTRACE
	CALL	PRTDSKOP
#ENDIF

	CALL	BLK_XLT		; SECTOR XLAT: SEK... -> XLT...
	CALL	BLK_CMP		; IN BUFFER?
	JR	Z,BLKRW1	; YES, BYPASS READ
	CALL	BLK_SAV		; SAVE XLAT VALUES: XLT... -> HST...
	LD	A,FALSE		; ASSUME FAILURE, INVALIDATE BUFFER
	LD	(HSTACT),A	; SAVE IT
	CALL	DSK_READ	; READ PHYSICAL SECTOR INTO BUFFER
	RET	NZ		; BAIL OUT ON ERROR

BLKRW1:
	LD	A,(DSKOP)	; GET PENDING OPERATION
	CP	DOP_WRITE	; IS IT A WRITE?
	JR	Z,BLKRW2	; YES, GO TO WRITE ROUTINE

	CALL	BLK_DEBLOCK	; EXTRACT DATA FROM BLOCK
	XOR	A		; NO ERROR
	RET			; ALL DONE

BLKRW2:
	CALL	BLK_BLOCK	; INSERT DATA INTO BLOCK
	CALL	DSK_WRITE	; WRITE PHYSICAL SECTOR FROM BUFFER
	RET	NZ		; BAIL OUT ON ERROR

	LD	A,TRUE		; BUFFER IS NOW VALID
	LD	(HSTACT),A	; SAVE IT

	XOR	A		; ALL IS WELL, SET RETURN CODE 0
	RET			; RETURN
#ENDIF
;
;__________________________________________________________________________________________________
;
; TRANSLATE FROM CP/M DSK/TRK/SEC TO PHYSICAL
; SEK... -> XLT...
;
BLK_XLT:
	; FIRST, DO A BYTE COPY OF SEK... TO XLT...
	LD	HL,SEK
	LD	DE,XLT
	LD	BC,XLTSIZ
	LDIR

	; NOW UPDATE XLTSEC BASED ON (DE)BLOCKING FACTOR (ALWAYS 4:1)
	LD	BC,(SEKSEC)		; SECTOR IS FACTORED DOWN (4:1) DUE TO BLOCKING
	SRL	B			; 16 BIT RIGHT SHIFT TWICE TO DIVIDE BY 4
	RR	C
	SRL	B
	RR	C
	LD	(XLTSEC),BC

	RET
;
;__________________________________________________________________________________________________
;
; SAVE RESULTS OF TRANSLATION: XLT... -> HST...
; IMPLICITLY (AND INTENTIONALY) SETS HSTACT TO TRUE!
;
BLK_SAV:
	LD	HL,XLT
	LD	DE,HST
	LD	BC,XLTSIZ
	LDIR
	; DE NOW POINTS TO HSTUNIT.  COPY THE PHYSICAL LOCATION (UNIT,
	; SLICE, LBA OFFSET) OF THE DRIVE FROM THE XDPH.
	LD	HL,(HSTDPH)
	LD	BC,XD_UNIT
	ADD	HL,BC
	LD	BC,6
	LDIR
	RET
;
;__________________________________________________________________________________________________
;
; COMPARE RESULTS OF TRANSLATION TO CURRENT BUF (XLT... TO HST...)
; NOTE THAT HSTACT IS COMPARED TO XLTACT IMPLICITLY!  XLTACT IS ALWAYS TRUE, SO
; HSTACT MUST BE TRUE FOR COMPARE TO SUCCEED.
;
BLK_CMP:
	LD	HL,XLT
	LD	DE,HST
	LD	B,XLTSIZ
BLK_CMPLOOP:
	LD	A,(DE)
	CP	(HL)
	RET	NZ			; BAD COMPARE, RETURN WITH NZ
	INC	HL
	INC	DE
	DJNZ	BLK_CMPLOOP
	RET				; RETURN WITH Z
;
;__________________________________________________________________________________________________
;
; BLOCK DATA - INSERT CPM DMA BUF INTO PROPER PART OF PHYSICAL SECTOR BUFFER
;
BLK_BLOCK:
#IFDEF PLTUNA
	CALL	BLK_SETUP
	EX	DE,HL
	LD	BC,128
	LDIR
	RET
#ELSE
	LD	B,BF_SYSSETCPY	; HBIOS FUNC: SETUP BANK COPY
	LD	A,(BNKUSER)	; GET USER BANK
	LD	E,A		; E = SOURCE (USER BANK)
	LD	A,(BNKBIOS)	; GET DEST BANK
	LD	D,A		; D = DEST (BIOS BANK)
	LD	HL,128		; HL = COPY LEN = DMA BUFFER SIZE
	RST	08		; DO IT
	CALL	BLK_SETUP	; SETUP SOURCE AND DESTINATION
	LD	B,BF_SYSBNKCPY	; HBIOS FUNC: PERFORM BANK COPY
	EX	DE,HL		; SWAP HL/DE FOR BLOCK OPERATION
	RST	08		; DO IT
	RET
#ENDIF
;
;__________________________________________________________________________________________________
;
; DEBLOCK DATA - EXTRACT DESIRED CPM DMA BUF FROM PHYSICAL SECTOR BUFFER
;
BLK_DEBLOCK:
#IFDEF PLTUNA
	CALL	BLK_SETUP
	LD	BC,128
	LDIR
	RET
#ELSE
	LD	B,BF_SYSSETCPY	; HBIOS FUNC: SETUP BANK COPY
	LD	DE,(BNKBIOS)	; E = SOURCE (BIOS BANK), D = DEST (USER BANK)
	LD	HL,128		; HL = COPY LEN = DMA BUFFER SIZE
	RST	08		; DO IT
	CALL	BLK_SETUP	; SETUP SOURCE AND DESTINATION
	LD	B,BF_SYSBNKCPY	; HBIOS FUNC: PERFORM BANK COPY
	RST	08		; DO IT
	RET
#ENDIF
;
;__________________________________________________________________________________________________
;
; SETUP SOURCE AND DESTINATION POINTERS FOR BLOCK COPY OPERATION
; AT EXIT, HL = ADDRESS OF DESIRED BLOCK IN SECTOR BUFFER, DE = DMA
;
BLK_SETUP:
	LD		A,(SEKSEC)	; GET LOW BYTE OF SECTOR
	AND		3		; A = INDEX OF CPM BUF IN SEC BUF
	RRCA				; MULTIPLY BY 64
	RRCA
	LD		E,A		; INTO LOW ORDER BYTE OF DESTINATION
	LD		D,0		; HIGH ORDER BYTE IS ZERO
	LD		HL,(DSKBUF)	; HL = START OF SEC BUF
	ADD		HL,DE		; ADD IN COMPUTED OFFSET
	ADD		HL,DE		; HL NOW = INDEX * 128 (SOURCE)
	LD		DE,(DMAADR)	; DE = DESTINATION = DMA BUF
	RET
;
;==================================================================================================
; PHYSICAL DISK INTERFACE
;==================================================================================================
;
; LOOKUP DISK INFORMATION BASED ON CPM DRIVE IN C
; ON RETURN, D=UNIT, E=SLICE, HL=DPH ADDRESS
;
DSK_GETINF:
	LD	A,C		; A := CPM DRIVE
	CP	NDRVS		; COMPARE TO SIZE OF DRIVE MAP
	JP	NC,DSK_SELERR	; IF OUT OF RANGE, ERROR RETURN
	LD	HL,DPHTBL	; HL := START OF DRIVE MAP
	RLCA			; MULTIPLY A BY 2
	CALL	ADDHLA		; ... TO USE AS OFFSET INTO DRIVE MAP
	LD	A,(HL)		; A := DPH LSB
	INC	HL		; POINT TO DPH MSB
	LD	H,(HL)		; H := DPH MSB
	LD	L,A		; L := DPH LSB
	OR	H		; ZERO DPH?
	JP	Z,DSK_SELERR	; HANDLE UNASSIGNED DRIVE LETTER
;
	PUSH	HL		; SAVE DPH
	LD	A,XD_UNIT	; POINT
	CALL	ADDHLA		; ... TO UNIT
	LD	D,(HL)		; D := UNIT
	INC	HL		; POINT TO SLICE
	LD	E,(HL)		; E := SLICE
	POP	HL		; RECOVER DPH
;
	XOR	A		; SET SUCCESS
	RET
;
; BIOS FUNCTION FOR SELECTING CPM DRIVE (A-P) IN C REGISTER
; RETURN HL - BASE ADDRESS OF DPH (0x0000 FOR AN ERROR)
;
; THE MEDIA IS DETECTED (LOGIN) IF THE BDOS ASKS FOR IT (BIT 0 OF E
; CLEAR), OR IF NO DPB IS ATTACHED TO THE DPH (E.G., AFTER DSKBLD).
; THE DPB AND THE LBA OFFSET OF THE SLICE ARE STORED IN THE XDPH.  THE
; DISK I/O CODE TAKES THE DISK UNIT AND LBA OFFSET FROM THE XDPH.  THIS
; IS THE SAME AS THE ROMWBW BPBIOS (SELDSK/HBSEL).
;
DSK_SELECT:
	LD	B,E		; B := LOGIN FLAG
	CALL	DSK_GETINF	; GET D=UNIT, E=SLICE, HL=DPH ADDRESS
	RET	NZ		; RETURN IF INVALID DRIVE (A=1, NZ SET, HL=0)
	LD	A,C		; A := CPM DRIVE NO
	LD	(SEKDSK),A	; SAVE IT
	LD	(SEKDPH),HL	; SAVE DPH ADDRESS
;
	; IF THE DRIVE WAS LOGGED IN BEFORE (DPB ATTACHED) AND THIS IS NOT
	; A LOGIN, BYPASS MEDIA DETECTION
	PUSH	HL		; SAVE DPH
	LD	A,DPH_DPB	; POINT
	CALL	ADDHLA		; ... TO DPB POINTER
	LD	A,(HL)		; DPB
	INC	HL		; ... ATTACHED
	OR	(HL)		; ... TO DPH?
	POP	HL		; RECOVER DPH
	JR	Z,DSK_SELECT1	; IF NOT, MUST DETECT MEDIA
	BIT	0,B		; TEST DRIVE LOGIN BIT
	JP	NZ,DSK_SELECT9	; NOT A LOGIN, DONE
;
DSK_SELECT1:
	; NEW MOUNT.  IF THIS DRIVE IS IN THE HOST BUFFER, INVALIDATE THE
	; BUFFER.  IF THERE IS A PENDING WRITE, IT WILL STILL OCCUR
	; WHEN FLUSHED USING HSTUNIT/SLICE/LBA
	LD	A,(HSTDSK)	; DRIVE IN HOST BUFFER
	CP	C		; SAME AS THIS DRIVE?
	CALL	Z,BLKRES	; IF SO, INVALIDATE BUFFER
;
#IFDEF PLTUNA
;
	LD	A,D		; A := UNIT
	LD	(SEKUNIT),A	; SAVE UNIT
	LD	A,E		; A := SLICE
	LD	(SLICE),A	; SAVE IT
;
	LD	A,(SEKUNIT)	; GET DISK UNIT
	LD	B,A		; UNIT NUM TO B
	LD	C,$48		; UNA FUNC: GET DISK TYPE
	CALL	$FFFD		; CALL UNA
	LD	A,D		; MOVE DISK TYPE TO A
	CP	$40		; RAM/ROM DRIVE?
	JR	Z,DSK_SELECTU	; HANDLE RAM/ROM DRIVE
	LD	A,MID_HD	; OTHERWISE WE HAVE A HARD DISK
	JR	DSK_SELECTV	; DONE
;
DSK_SELECTU:
	; UNA RAM/ROM DRIVE.  THE DISK INFO IS RETURNED IN THE HOST BUFFER,
	; SO WRITE ANY PENDING DATA AND INVALIDATE THE BUFFER FIRST.
	CALL	BLKFLSH		; WRITE ANY PENDING HOST BUFFER
	JR	NZ,DSK_SELERR	; ABORT ON I/O ERROR
	CALL	BLKRES		; HOST BUFFER NO LONGER VALID
	LD	A,(SEKUNIT)	; GET DISK UNIT
	LD	B,A		; UNIT NUM TO B
	LD	C,$45		; UNA FUNC: GET DISK INFO
	LD	DE,(DSKBUF)	; 512 BYTE BUFFER
	CALL	$FFFD		; CALL UNA
	BIT	7,B		; TEST RAM DRIVE BIT
	LD	A,MID_MDROM	; ASSUME ROM
	JR	Z,DSK_SELECTV	; IS ROM, DONE
	LD	A,MID_MDRAM	; MUST BE RAM
;
DSK_SELECTV:
	LD	(MEDID),A
;
	; CLEAR LBA OFFSET (DWORD)
	; SET HI BIT FOR LBA ACCESS FOR NOW
	LD	HL,0		; ZERO
	LD	(SEKLBA),HL	; CLEAR FIRST WORD
	SET	7,H		; ASSUME LBA ACCESS FOR NOW
	LD	(SEKLBA+2),HL	; CLEAR SECOND WORD
;
	; CHECK MBR OF PHYSICAL DISK BEING SELECTED
	; WILL UPDATE MEDID AND LBAOFF IF VALID CP/M PARTITION EXISTS
	CALL	DSK_MBR		; UPDATE MEDIA FROM MBR
	JR	NZ,DSK_SELERR	; ABORT ON I/O ERROR
	LD	HL,(SEKLBA)	; DE:HL := LBA
	LD	DE,(SEKLBA+2)	; ... OFFSET OF SLICE
	LD	A,(MEDID)	; A := MEDIA ID
;
#ELSE
;
	; GET MEDIA ID AND LBA OFFSET OF THE SLICE FROM HBIOS
	LD	B,BF_EXTSLICE	; HBIOS FUNC: SLICE
	RST	08		; DO IT, B=ATTR, C=MEDIA ID, DE:HL=LBA
	JR	NZ,DSK_SELERR	; ABORT ON ERROR
	BIT	7,B		; FLOPPY DEVICE?
	JR	NZ,DSK_SELECT2	; IF SO, USE CHS ADDRESSING
	SET	7,D		; ELSE SET LBA ACCESS FLAG
DSK_SELECT2:
	LD	A,C		; A := MEDIA ID
;
#ENDIF
;
	; LOCATE DPB FOR MEDIA ID.  THE DPBS ARE IN MEDIA ID ORDER, ALL THE
	; SAME SIZE, STARTING WITH MID_MDROM (LIKE THE ROMWBW BPBIOS).
	DEC	A		; MEDIA ID 1..DPBCNT -> 0..DPBCNT-1
	CP	DPBCNT		; IN RANGE? (ALSO CATCHES MID_NONE)
	JP	NC,DSK_SELERR	; IF NOT, SELECT ERROR
	PUSH	DE		; SAVE LBA HIWORD
	PUSH	HL		; SAVE LBA LOWORD
	INC	A		; BACK TO 1..DPBCNT FOR LOOP COUNT
	LD	B,A		; LOOP COUNTER
	LD	HL,DPB_ROM - DPBSIZ ; LOCATE DPB
	LD	DE,DPBSIZ	; ... FOR THIS
DSK_SELECT3:
	ADD	HL,DE		; ... MEDIA
	DJNZ	DSK_SELECT3	; ... ID
	EX	DE,HL		; DE := DPB
;
	; ATTACH DPB AND LBA OFFSET TO THE XDPH
	LD	HL,(SEKDPH)	; POINT TO START OF DPH
	LD	BC,DPH_DPB	; OFFSET OF DPB IN DPH
	ADD	HL,BC		; HL := DPH.DPB
	LD	(HL),E		; SET LSB OF DPB IN DPH
	INC	HL		; BUMP TO MSB
	LD	(HL),D		; SET MSB OF DPB IN DPH
	LD	BC,XD_LBA - DPH_DPB - 1
	ADD	HL,BC		; HL := XD_LBA
	LD	B,2		; TWO WORDS, LOWORD FIRST
DSK_SELECT4:
	POP	DE		; GET LBA WORD
	LD	(HL),E		; SAVE
	INC	HL		; ... IT
	LD	(HL),D		; ... IN
	INC	HL		; ... XDPH
	DJNZ	DSK_SELECT4	; LOOP
	LD	HL,(SEKDPH)	; HL = DPH ADDRESS FOR CP/M
;
DSK_SELECT9:
	XOR	A		; FLAG SUCCESS
	RET			; NORMAL RETURN
;
; DISK SELECT ERROR RETURN
; HL := 0 (SELECT ERROR), A := 1, NZ
; USED BY DSK_GETINF AND DSK_SELECT
;
DSK_SELERR:
	LD	HL,0		; DPH = $0000
	LD	DE,0		; UNIT/SLICE = 0/0
	OR	$FF		; SIGNAL ERROR
	RET
;
#IFDEF PLTUNA
;
; CHECK MBR OF DISK TO SEE IF IT HAS A PARTITION TABLE.
; IF SO, LOOK FOR A CP/M PARTITION.  IF FOUND, UPDATE
; THE PARTITION OFFSET (SEKLBA) AND THE MEDIA ID (MEDID).
;
DSK_MBR:
	; CHECK MEDIA TYPE, ONLY HARD DISK IS APPLICABLE
	LD	A,(MEDID)	; GET MEDIA ID
	CP	MID_HD		; HARD DISK?
	JR	Z,DSK_MBR1	; IF SO, CONTINUE
	XOR	A		; ELSE, N/A, SIGNAL SUCCESS
	RET			; AND RETURN
;
DSK_MBR1:
	; SET LEGACY SECTORS PER SLICE - USED IN CAPACITY CALC
	LD	HL,SPS_HD512	; LEGACY SECTORS PER SLICE
	LD	(SPS),HL	; SAVE IT
;
	; FLUSH DSKBUF TO MAKE SURE IT IS SAFE TO USE IT.
	CALL	BLKFLSH		; MAKE SURE DISK BUFFER IS NOT DIRTY
	RET	NZ		; ABORT ON I/O ERROR
	XOR	A		; CLEAR ACCUM
	LD	(HSTACT),A	; CLEAR HOST BUFFER ACTIVE FLAG
;
	; READ SECTOR ZERO (MBR)
	LD	B,BF_DIOREAD	; READ FUNCTION
	LD	A,(SEKUNIT)	; GET UNIT
	LD	C,A		; PUT IN C
	LD	DE,0		; LBA SECTOR ZERO
	LD	HL,0		; ...
	CALL	DSK_IO2		; DO IT
	RET	NZ		; ABORT ON ERROR
;
	; CHECK SIGNATURE
	LD	HL,(DSKBUF)	; DSKBUF ADR
	LD	DE,$1FE		; OFFSET TO SIGNATURE
	ADD	HL,DE		; POINT TO SIGNATURE
	LD	A,(HL)		; GET FIRST BYTE
	CP	$55		; CHECK FIRST BYTE
	JR	NZ,DSK_MBR5	; NO MATCH, NO PART TABLE
	INC	HL		; NEXT BYTE
	LD	A,(HL)		; GET SECOND BYTE
	CP	$AA		; CHECK SECOND BYTE
	JR	NZ,DSK_MBR5	; NO MATCH, NO PART TABLE, ABORT
;
	; TRY TO FIND OUR ENTRY IN PART TABLE AND CAPTURE LBA OFFSET
	LD	B,4		; FOUR ENTRIES IN PART TABLE
	LD	HL,(DSKBUF)	; DSKBUF ADR
	LD	DE,$1BE+4	; OFFSET OF FIRST ENTRY PART TYPE
	ADD	HL,DE		; POINT TO IT
DSK_MBR2:
	LD	A,(HL)		; GET PART TYPE
	CP	$2E		; CP/M PARTITION?
	JR	Z,DSK_MBR3	; COOL, GRAB THE LBA OFFSET
	LD	DE,16		; PART TABLE ENTRY SIZE
	ADD	HL,DE		; BUMP TO NEXT ENTRY PART TYPE
	DJNZ	DSK_MBR2	; LOOP THRU TABLE
	JR	DSK_MBR5	; TOO BAD, NO CP/M PARTITION
;
DSK_MBR3:
	; WE HAVE LOCATED A VALID CP/M PARTITION
	; HL POINTS TO PART TYPE FIELD OF PART ENTRY
;
	; CAPTURE THE LBA OFFSET
	LD	DE,4		; LBA IS 4 BYTES AFTER PART TYPE
	ADD	HL,DE		; POINT TO IT
	LD	DE,SEKLBA	; LOC TO STORE LBA OFFSET
	LD	BC,4		; 4 BYTES (32 BITS)
	LDIR			; COPY IT
;
	; CHECK THAT REQUESTED SLICE IS "INSIDE" PARTITION
	; SLICE SIZE IS EXACTLY 16,384 SECTORS (8MB), SO WE CAN JUST
	; RIGHT SHIFT PARTITION SECTOR COUNT BY 14 BITS
	; IMPLEMENTED BY : LEFT SHIFT BY 2, AND TAKE HIGH ORDER WORD
	; SAME AS DISCARDING THE LOWER 14 BITS, SINCE KEEP 2 BY SHIFT
	LD	E,(HL)		; HL POINTS TO FIRST BYTE
	INC	HL		; ... OF 32 BIT PARTITION
	LD	D,(HL)		; ... SECTOR COUNT,
	INC	HL		; ... LOAD SECTOR COUNT
	PUSH	DE		; ... INTO DE:HL
	LD	E,(HL)		; ...
	INC	HL		; ...
	LD	D,(HL)		; ...
	POP	HL		; ... DE:HL = PART SIZE IN SECTORS
	LD	B,2		; DE = DE:HL >> 2  (TRICKY!)
	CALL	RL32		; DE = SLICECNT
	EX	DE,HL		; HL = SLICECNT
	LD	A,(SLICE)	; GET TARGET SLICE
	LD	C,A		; PUT IN C
	LD	B,0		; BC := REQUESTED SLICE #
	SCF			; SET CARRY!
	SBC	HL,BC		; MAX SLICES - SLICE - 1
	JR	NC,DSK_MBR4	; NO OVERFLOW, OK TO CONTINUE
	OR	$FF		; SLICE TOO HIGH, SIGNAL ERROR
	RET			; AND BAIL OUT
;
DSK_MBR4:
	; IF BOOT FROM PARTITION, USE NEW SECTORS PER SLICE VALUE
	LD	HL,SPS_HD1K	; NEW SECTORS PER SLICE
	LD	(SPS),HL	; SAVE IT

	; UPDATE MEDIA ID
	LD	A,MID_HDNEW	; NEW MEDIA ID
	LD	(MEDID),A	; SAVE IT
;
DSK_MBR5:
	; ADJUST LBA OFFSET BASED ON TARGET SLICE
	; ALSO JP HERE IF NO PARTITION TABLE, OR NO CPM PARTITION
	LD	A,(SLICE)	; GET SLICE, A IS LOOP CNT
	LD	HL,(SEKLBA)	; SET DE:HL
	LD	DE,(SEKLBA+2)	; ... TO STARTING LBA
	LD	BC,(SPS)	; SECTORS PER SLICE
	RES	7,D		; CLEAR LBA MODE BIT
DSK_MBR6:
	OR	A		; SET FLAGS TO CHECK LOOP CNTR
	JR	Z,DSK_MBR8	; DONE IF COUNTER EXHAUSTED
	ADD	HL,BC		; ADD ONE SLICE TO LOW WORD
	JR	NC,DSK_MBR7	; CHECK FOR CARRY
	INC	DE		; IF SO, BUMP HIGH WORD
DSK_MBR7:
	DEC	A		; DEC LOOP DOWNCOUNTER
	JR	DSK_MBR6	; AND LOOP
DSK_MBR8:
	; LBA OFFSET OF DESIRED SLICE IS NOW IN DE:HL
	; NEED TO CHECK IF THE SLICE IS BEYOND CAPACITY OF MEDIA
	; IF LBA_OFF + SPS >= DSK_CAP, ERROR!
;
	; SAVE LBA_OFF
	PUSH	DE		; MSW
	PUSH	HL		; LSW
;
	; ADD SPS TO COMPUTE LBA_REQ
	LD	BC,(SPS)	; SECTORS PER SLICE
	ADD	HL,BC		; ADD ONE SLICE TO LOW WORD
	JR	NC,DSK_MBR9	; CHECK FOR CARRY
	INC	DE		; IF SO, BUMP HIGH WORD
DSK_MBR9:
	; SAVE CAP_REQ
	LD	(CAP_REQ),HL	; LSW
	LD	(CAP_REQ+2),DE	; MSW
;
	; GET DSK_CAP (DE:HL)
	LD	C,$45		; UBIOS DISK INFO FUNC
	LD	A,(SEKUNIT)	; DISK UNIT NUMBER
	LD	B,A		; ... INTO B
	RST	08		; CALL UNA (DE:HL = CAPACITY)
;
	; SAVE DSK_CAP (DE:HL)
	PUSH	DE		; SAVE DSK_CAP (MSW)
	PUSH	HL		; SAVE DSK_CAP (LSW)
;
	; CHECK DSK_CAP >= CAP_REQ, CF SET ON OVERFLOW
	; NO NEED SAVE ACTUAL RESULT
	OR	A		; CLEAR CARRY FOR SBC
	POP	HL		; DSK_CAP LSW
	LD	DE,(CAP_REQ)	; CAP_REQ LSW
	SBC	HL,DE		; DSK_CAP - LBA_REQ (LSW)
	POP	HL		; DSK_CAP MSW
	LD	DE,(CAP_REQ+2)	; CAP_REQ MSW
	SBC	HL,DE		; DSK_CAP - LBA_REQ (MSW)
;
	; RESTORE LBA_OFF
	POP	HL		; LSW
	POP	DE		; MSW
;
	; ABORT ON OVERFLOW WITH ERROR!
	JR	NC,DSK_MBR10	; IF NO OVERFLOW, CONTINUE
	OR	$FF		; SIGNAL ERROR
	RET			; DONE
;
DSK_MBR10:
	; FINALIZE SLICE LBA
	SET	7,D		; SET LBA ACCESS FLAG
	; RESAVE IT
	LD	(SEKLBA),HL	; LOWORD
	LD	(SEKLBA+2),DE	; HIWORD
	; SUCCESSFUL FINISH
	XOR	A		; SUCCESS
	RET			; DONE
;
#ENDIF
;
; CHECK DISK STATUS OF CPM DRIVE IN C (USED BY GOCPM AT COLD AND WARM BOOT)
;
DSK_STATUS:
#IFDEF PLTUNA
	XOR	A		; ASSUME OK FOR NOW
	RET			; RETURN
#ELSE
	; C HAS CPM DRIVE, LOOKUP UNIT AND CHECK FOR INVALID DRIVE
	CALL	DSK_GETINF	; D := UNIT
	RET	NZ		; INVALID DRIVE ERROR

	; VALID DRIVE, DISPATCH TO DRIVER
	LD	C,D		; C := UNIT
	LD	B,BF_DIOSTATUS	; B := FUNCTION: STATUS
	RST	08
	RET
#ENDIF
;
; READ PHYSICAL SECTOR INTO BUFFER
;
DSK_READ:
	; SET B = FUNCTION: READ
	LD	B,BF_DIOREAD
	JR	DSK_IO
;
; WRITE PHYSICAL SECTOR FROM BUFFER
;
DSK_WRITE:
	; SET B = FUNCTION: WRITE
	LD	B,BF_DIOWRITE
	JR	DSK_IO
;
; READ/WRITE PHYSICAL SECTOR
;
DSK_IO:
	LD	A,(HSTUNIT)		; GET UNIT
	LD	C,A			; UNIT -> C
;
#IFDEF PLTWBW
	LD	A,(HSTLBA+3)		; GET HIGH ORDER BYTE
	BIT	7,A			; LBA ACCESS?
	JR	NZ,LBA_IO		; IF SET, GO TO LBA I/O
;
; FLOPPY SPECIFIC TRANSLATION ASSUMES FLOPPY IS DOUBLE-SIDED AND
; USES LOW ORDER BIT OF TRACK AS HEAD VALUE
;
; HBIOS SEEK: HL=CYLINDER, D=HEAD, E=SECTOR
;
	LD	DE,(HSTSEC)		; SECTOR -> DE, HEAD(D) BECOMES ZERO
	LD	HL,(HSTTRK)		; TRACK -> HL (LOW BIT HAS HEAD)
	SRL	H			; SHIFT HEAD BIT OUT OF HL
	RR	L			; ... AND INTO CARRY
	RL	D			; CARRY BIT (HEAD) INTO D
	JR	DSK_IO2			; DO THE DISK I/O
;
#ENDIF
;
LBA_IO:
	PUSH	BC			; SAVE FUNC/UNIT
	; GET TRACK AND SHIFT TO MAKE ROOM FOR 4 BIT SECTOR VALUE
	LD	HL,(HSTTRK)		; GET TRACK
	LD	DE,0			; CLEAR HIWORD
	LD	B,4			; X16 (16 SPT ASSUMED)
	CALL	RL32			; DO IT
	; COMBINE WITH SECTOR
	LD	A,(HSTSEC)		; GET SECTOR
	OR	L
	LD	L,A
	; ADD IN LBA OFFSET FOR PARTITION AND/OR SLICE
	LD	BC,(HSTLBA)		; LBA OFFSET LOWORD
	ADD	HL,BC
	EX	DE,HL
	LD	BC,(HSTLBA+2)		; LBA OFFSET HIWORD
	ADC	HL,BC
	EX	DE,HL
	POP	BC			; RESTORE FUNC/UNIT
	;JR	DSK_IO2			; DO THE DISK I/O (FALL THRU)
;
#IFDEF PLTUNA
;
; MAKE UNA UBIOS CALL
; HBIOS FUNC SHOULD STILL BE IN B
; UNIT SHOULD STILL BE IN C
;
DSK_IO2:
	PUSH	BC			; SAVE INCOMING FUNCTION, UNIT
	RES	7,D			; CLEAR LBA BIT FOR UNA
	LD	B,C			; UNIT TO B
	LD	C,$41			; UNA SET LBA
	RST	08			; CALL UNA
	POP	BC			; RECOVER B=FUNC, C=UNIT
	RET	NZ			; ABORT IF SEEK RETURNED AN ERROR W/ ERROR IN A
	LD	E,C			; UNIT TO E
	LD	C,B			; FUNC TO C
	LD	B,E			; UNIT TO B
	LD	DE,(DSKBUF)		; SET BUFFER ADDRESS
	LD	HL,1			; 1 SECTOR
	; DISPATCH TO UBIOS
	RST	08			; CALL UNA
	RET				; DONE
;
#ELSE
;
; MAKE HBIOS CALL
; HBIOS FUNC SHOULD STILL BE IN B
; UNIT SHOULD STILL BE IN C
;
DSK_IO2:
	PUSH	BC			; SAVE INCOMING FUNCTION, UNIT
	LD	B,BF_DIOSEEK		; SETUP FOR NEW SEEK CALL
	RST	08			; DO IT
	POP	BC			; RESTORE INCOMING FUNCTION, DEVICE/UNIT
	RET	NZ			; ABORT IF SEEK RETURNED AN ERROR W/ ERROR IN A
	LD	HL,(DSKBUF)		; GET BUFFER ADDRESS
	LD	A,(BNKBIOS)		; GET BIOS BANK
	LD	D,A			; TRANSFER TO/FROM BIOS BANK
	LD	E,1			; TRANSFER ONE SECTOR
	RST	08			; DO IT
	OR	A			; SET FLAGS
	RET				; DONE
;
#ENDIF
;
;==================================================================================================
; TIMDAT ROUTINE FOR QP/M
;==================================================================================================
;
#IFDEF PLTWBW
  #IF QPMTIMDAT
;
TIMDAT:
	; GET CURRENT DATE/TIME FROM RTC INTO BUFFER
	LD	B,BF_RTCGETTIM		; HBIOS GET TIME FUNCTION
	LD	HL,CLKDAT		; POINTER TO BUFFER
	RST	08			; DO IT
;
	; CONVERT ALL BYTES FROM BCD TO BINARY
	LD	HL,CLKDAT		; BUFFER
	LD	B,7			; DO 7 BYTES
TIMDAT1:
	LD	A,(HL)
	CALL	BCD2BIN
	LD	(HL),A
	INC	HL
	DJNZ	TIMDAT1
;
	; SWAP BYTES 0 & 2 TO MAKE BUFFER INTO QP/M ORDER
	LD	HL,CLKDAT
	LD	A,(HL)
	INC	HL
	INC	HL
	LD	C,(HL)
	LD	(HL),A
	DEC	HL
	DEC	HL
	LD	(HL),C
;
	RET				; HL STILL POINTS TO CLKDAT
;
; CONVERT BCD VALUE IN A TO BINARY IN A ([00H..99H] -> [0..99])
; DESTROYS D, E
;
BCD2BIN:
	LD	E,A			; SAVE ORIGINAL (16*HI + LO)
	AND	$F0			; 16*HI, CLEARS CARRY
	RRA				; 8*HI
	LD	D,A			; SAVE IT
	RRA				; 4*HI
	RRA				; 2*HI
	SUB	D			; -6*HI
	ADD	A,E			; 16*HI + LO - 6*HI = 10*HI + LO
	RET
;
CLKDAT	.FILL	7,0			; RTC CLOCK DATA BUFFER
;
  #ENDIF
#ENDIF
;
;==================================================================================================
; UTILITY FUNCTIONS
;==================================================================================================
;
; ADD HL,A  (A REGISTER IS DESTROYED)
;
ADDHLA:
	ADD	A,L
	LD	L,A
	RET	NC
	INC	H
	RET
;
; FILL MEMORY AT HL WITH VALUE A, LENGTH IN BC, ALL REGS USED
; LENGTH *MUST* BE GREATER THAN 1 FOR PROPER OPERATION!!!
;
FILL:
	LD	D,H		; SET DE TO HL
	LD	E,L		; SO DESTINATION EQUALS SOURCE
	LD	(HL),A		; FILL THE FIRST BYTE WITH DESIRED VALUE
	INC	DE		; INCREMENT DESTINATION
	DEC	BC		; DECREMENT THE COUNT
	LDIR			; DO THE REST
	RET			; RETURN
;
; LEFT SHIFT DE:HL BY B BITS (B > 0)
;
RL32:
	OR	A			; CLEAR CARRY
	RL	L
	RL	H
	RL	E
	RL	D
	DJNZ	RL32
	RET
;
; THE CONSOLE OUTPUT AND DIAGNOSTIC ROUTINES (UTIL.ASM) ARE ONLY NEEDED
; DURING COLD BOOT, SO THEY ARE PLACED IN THE COLD BOOT INITIALIZATION
; AREA (BELOW), UNLESS THE DEBUG OR DSKTRACE OUTPUT NEEDS THEM LATER.
;
#IF (DEBUG | DSKTRACE)
ORG_UTIL	.EQU	$
#INCLUDE "util.asm"
SIZ_UTIL	.EQU	$ - ORG_UTIL
		.ECHO	"UTIL (resident) occupies "
		.ECHO	SIZ_UTIL
		.ECHO	" bytes.\n"
#ENDIF
;
;==================================================================================================
; DIAGNOSTICS
;==================================================================================================
;
#IF DSKTRACE
;__________________________________________________________________________________________________
;
; THE TRACE ROUTINES ARE CALLED FROM THE BIOS ENTRY POINTS, USUALLY BY
; THE BDOS, WHOSE STACK IS SMALL (48 BYTES FOR CP/M 2.2, ABOUT 56 FOR
; ZSDOS).  THE OUTPUT ROUTINES NEST DEEPLY, SO THE TRACE OUTPUT RUNS ON
; A PRIVATE STACK AND ONLY THE CALL ITSELF USES THE CALLER'S STACK.
; A LITTLE MESSY, BUT ONLY APPLIES TO DEBUG BUILDS.
; HL IS DESTROYED, ALL OTHER REGISTERS ARE PRESERVED.
;
PRTSELDSK:
	LD	HL,TRC_SELDSK		; SELDSK TRACE
	JR	TRC_RUN			; RUN IT ON PRIVATE STACK
;
PRTHOME:
	LD	HL,TRC_HOME		; HOME TRACE
	JR	TRC_RUN			; RUN IT ON PRIVATE STACK
;
PRTDSKOP:
	LD	HL,TRC_DSKOP		; READ/WRITE TRACE
	;JR	TRC_RUN			; RUN IT ON PRIVATE STACK (FALL THRU)
;
TRC_RUN:
	LD	(TRC_SPSAV),SP		; SAVE CALLER'S STACK
	LD	SP,TRC_STACK		; SWITCH TO PRIVATE STACK
	PUSH	AF			; SAVE REGISTERS
	PUSH	BC
	PUSH	DE
	CALL	JPHL			; RUN THE TRACE ROUTINE IN HL
	POP	DE			; RESTORE REGISTERS
	POP	BC
	POP	AF
	LD	SP,(TRC_SPSAV)		; BACK TO CALLER'S STACK
	RET
;
;__________________________________________________________________________________________________
TRC_SELDSK:
	CALL	NEWLINE
	LD	B,E
	LD	DE,STR_SELDSK
	CALL	WRITESTR
	CALL	PC_SPACE
	LD	A,C
	CALL	PRTHEXBYTE
	CALL	PC_SPACE
	CALL	PC_LBKT
	LD	A,B
	CALL	PRTHEXBYTE
	JP	PC_RBKT
;
;__________________________________________________________________________________________________
TRC_HOME:
	CALL	NEWLINE
	LD	DE,STR_HOME
	JP	WRITESTR
;
;__________________________________________________________________________________________________
TRC_DSKOP:
	CALL	NEWLINE
	LD	A,(DSKOP)
	LD	DE,STR_READ
	CP	DOP_READ
	CALL	Z,WRITESTR
	LD	DE,STR_WRITE
	CP	DOP_WRITE
	CALL	Z,WRITESTR
	LD	A,C
	CALL	Z,PRTHEXBYTE
	LD	DE,STR_DSK
	CALL	WRITESTR
	LD	A,(SEKDSK)
	CALL	PRTHEXBYTE
	LD	DE,STR_TRK
	CALL	WRITESTR
	LD	BC,(SEKTRK)
	CALL	PRTHEXWORD
	LD	DE,STR_SEC
	CALL	WRITESTR
	LD	BC,(SEKSEC)
	JP	PRTHEXWORD
;
; PRIVATE TRACE STACK.  DEEPEST USE IS ABOUT 32 BYTES (REGISTERS SAVED BY
; TRC_RUN, PRTHEXWORD -> PRTHEXBYTE -> COUT -> CONOUT -> HBIOS) PLUS
; 4 BYTES FOR AN INTERRUPT.
;
TRC_SPSAV	.DW	0		; CALLER'S STACK POINTER
		.FILL	48,$FF		; 24 LEVEL PRIVATE STACK
TRC_STACK	.EQU	$
;
STR_SELDSK	.DB	"SELDSK$"
STR_HOME	.DB	"HOME$"
STR_READ	.DB	"READ$"
STR_WRITE	.DB	"WRITE$"
STR_DSK		.DB	" DSK=$"
STR_TRK		.DB	" TRK=$"
STR_SEC		.DB	" SEC=$"
;
#ENDIF
;
;==================================================================================================
; DATA
;==================================================================================================
;
;STR_READONLY	.DB	"\r\nCBIOS Err: Read Only Drive$"
;STR_STALE	.DB	"\r\nCBIOS Err: Stale Drive$"
;
;SECADR		.DW	0		; ADDRESS OF SECTOR IN ROM/RAM PAGE
DEFDRIVE	.DB	0		; DEFAULT DRIVE
CCPBUF		.DW	0		; ADDRESS OF CCP BUF IN BIOS BANK
#IFDEF PLTUNA
MEDID		.DB	0		; TEMP STORAGE FOR MEDIA ID
SEKUNIT		.DB	0		; DISK UNIT BEING SELECTED
SLICE		.DB	0		; SLICE BEING SELECTED
SEKLBA		.FILL	4,0		; LBA OFFSET OF SLICE BEING SELECTED
SPS		.DW	0		; SECTORS PER SLICE
CAP_REQ		.DW	0,0		; LBA CAP REQUIRED FOR SLICE
#ENDIF
;
#IFDEF PLTWBW
BNKBIOS		.DB	0		; BIOS BANK ID
BNKUSER		.DB	0		; USER BANK ID
#ENDIF
;
#IFDEF PLTUNA
BNKBIOS		.DW	0		; BIOS BANK ID
BNKUSER		.DW	0		; USER BANK ID
#ENDIF
;
; DOS DISK VARIABLES
;
DSKOP		.DB	0		; DISK OPERATION (DOP_READ/DOP_WRITE)
WRTYPE		.DB	0		; WRITE TYPE (0=NORMAL, 1=DIR (FORCE), 2=FIRST RECORD OF BLOCK)
DMAADR		.DW	0		; DIRECT MEMORY ADDRESS
HSTWRT		.DB	0		; TRUE = BUFFER IS DIRTY
DSKBUF		.DW	0		; ADDRESS OF PHYSICAL SECTOR BUFFER
;
; LOGICAL DISK I/O REQUEST PENDING
;
SEK:
SEKDSK		.DB	0		; DISK NUMBER 0-15
SEKTRK		.DW	0		; TWO BYTES FOR TRACK # (LOGICAL)
SEKSEC		.DW	0		; TWO BYTES FOR SECTOR # (LOGICAL)
SEKDPH		.DW	0		; ADDRESS OF ACTIVE (SELECTED) DPH
SEKACT		.DB	TRUE		; ALWAYS TRUE!
;
; RESULT OF CPM TO PHYSICAL TRANSLATION
;
XLT:
XLTDSK		.DB	0
XLTTRK		.DW	0
XLTSEC		.DW	0
XLTDPH		.DW	0
XLTACT		.DB	TRUE		; ALWAYS TRUE!
;
XLTSIZ		.EQU	$ - XLT
;
; DSK/TRK/SEC IN BUFFER (VALID WHEN HSTACT=TRUE)
;
HST:
HSTDSK		.DB	0		; DISK IN BUFFER
HSTTRK		.DW	0		; TRACK IN BUFFER
HSTSEC		.DW	0		; SECTOR IN BUFFER
HSTDPH		.DW	0		; CURRENT DPH ADDRESS
HSTACT		.DB	0		; TRUE = BUFFER HAS VALID DATA
;
; PHYSICAL LOCATION OF THE BUFFER, COPIED FROM THE XDPH (XD_UNIT, XD_SLICE,
; XD_LBA) BY BLK_SAV.  A PENDING WRITE GOES HERE EVEN IF THE XDPH CHANGES.
;
HSTUNIT		.DB	0		; DISK UNIT IN BUFFER
HSTSLICE	.DB	0		; SLICE IN BUFFER (NOT USED)
HSTLBA		.FILL	4,0		; LBA OFFSET
;
#IF ((HSTUNIT - HST) != XLTSIZ)
	.ECHO	"*** HSTUNIT MUST FOLLOW THE HST... COPY OF XLT... ***\n"
	.DW	HSTUNIT_ERROR
#ENDIF
#IF (((HSTSLICE - HSTUNIT) != (XD_SLICE - XD_UNIT)) | ((HSTLBA - HSTUNIT) != (XD_LBA - XD_UNIT)))
	.ECHO	"*** HSTUNIT/HSTSLICE/HSTLBA MUST MATCH THE XDPH ***\n"
	.DW	HSTLBA_ERROR
#ENDIF
;
; SEQUENTIAL WRITE TRACKING FOR (UNA)LLOCATED BLOCK
;
UNA:
UNADSK		.DB	0		; DISK NUMBER 0-15
UNATRK		.DW	0		; TWO BYTES FOR TRACK # (LOGICAL)
UNASEC		.DW	0		; TWO BYTES FOR SECTOR # (LOGICAL)
;
UNASIZ		.EQU	$ - UNA
;
UNACNT		.DB	0		; COUNT DOWN UNALLOCATED RECORDS IN BLOCK
UNASPT		.DW	0		; SECTORS PER TRACK
;
;==================================================================================================
; DISK BUFFER ALLOCATION
;==================================================================================================
;
; DSKBLD - (RE)BUILD THE CSV/ALV BUFFERS FOR ALL DRIVES IN THE DPH TABLE.
;
; FOR EACH DRIVE IN THE DPH TABLE, THE DISK UNIT IS CHECKED TO DETERMINE
; THE CLASS OF DEVICE (FLOPPY, MEMORY DISK OR HARD DISK) AND CSV/ALV
; BUFFERS LARGE ENOUGH FOR ANY MEDIA THE DEVICE MAY CONTAIN ARE ALLOCATED
; FROM THE BUFFER POOL (BUFPOOL - HEAPEND).  DRIVES THAT ARE NOT ASSIGNED,
; REFER TO AN INVALID UNIT, OR DO NOT FIT IN THE BUFFER POOL ARE REMOVED
; FROM THE DPH TABLE.  THE DPB POINTER OF EVERY XDPH IS CLEARED SO THE
; MEDIA IS CHECKED AGAIN AT THE NEXT LOGIN (DSK_SELECT).
;
; THIS IS CALLED AT COLD BOOT AND BY ASSIGN (THROUGH THE CBX) AFTER IT
; CHANGES THE XDPHS AND DPH TABLE.  A WARM BOOT SHOULD FOLLOW IT.  THIS
; IS KEPT AS CLOSE AS POSSIBLE TO DSKBLD IN THE ROMWBW BPBIOS.  UNLIKE
; BPBIOS, ANY PENDING HOST BUFFER WRITE IS FLUSHED HERE (THERE IS NO BIOS
; FLUSH FUNCTION FOR ASSIGN TO CALL FIRST).
;
; EXIT: A = NUMBER OF DRIVES REMOVED, Z IF NONE
;
DSKBLD:
	CALL	BLKFLSH			; WRITE PENDING, ERRORS IGNORED, LOST ANYWAY
	CALL	BLKRES			; HOST BUFFER NO LONGER VALID
	XOR	A			; NO DRIVES
	LD	(DBDROP),A		; ... REMOVED YET
	LD	HL,BUFPOOL		; START ALLOCATING
	LD	(DBTOP),HL		; ... AT THE BASE
;
	; LOOP THROUGH ALL DRIVES
	LD	HL,DPHTBL		; DPH TABLE
	LD	B,NDRVS			; ALL DRIVES
DSKB1:
	PUSH	BC			; SAVE LOOP CONTROL
	PUSH	HL			; SAVE DPH TABLE PTR
	LD	E,(HL)			; GET DPH
	INC	HL			; ... FROM
	LD	D,(HL)			; ... DPH TABLE
	LD	A,D			; DRIVE
	OR	E			; ... DEFINED?
	CALL	NZ,DBXDPH		; IF SO, SET IT UP (NZ IF REMOVED)
	POP	HL			; RESTORE DPH TABLE PTR
	JR	Z,DSKB2			; JUMP IF OK
	LD	(HL),0			; ELSE REMOVE DRIVE
	INC	HL			; ... FROM
	LD	(HL),0			; ... DPH TABLE
	DEC	HL			; ...
	LD	A,(DBDROP)		; COUNT
	INC	A			; ... DRIVES
	LD	(DBDROP),A		; ... REMOVED
DSKB2:
	INC	HL			; NEXT
	INC	HL			; ... DPH TABLE ENTRY
	POP	BC			; RESTORE LOOP CONTROL
	DJNZ	DSKB1			; LOOP THRU ALL
;
	LD	A,(DBDROP)		; RETURN COUNT OF DRIVES REMOVED
	OR	A			; SET FLAGS
	RET
;
; SET UP ONE XDPH.  ENTER WITH DE = DPH.  RETURNS Z IF OK, OR NZ IF THE
; DRIVE IS NOT USABLE AND SHOULD BE REMOVED FROM THE DPH TABLE.
;
DBXDPH:
	LD	(HBDPH),DE		; SAVE DPH
	LD	HL,DPH_DPB		; CLEAR DPB POINTER TO
	ADD	HL,DE			; ... FORCE MEDIA CHECK
	LD	(HL),0			; ... AT NEXT LOGIN
	INC	HL			; ... (DSK_SELECT)
	LD	(HL),0			; ...
	LD	HL,XD_UNIT		; POINT
	ADD	HL,DE			; ... TO DISK UNIT
	LD	A,(HL)			; GET IT
	CP	$FF			; ASSIGNED?
	JP	Z,DBNO			; REMOVE IF NOT
;
#IFDEF PLTUNA
;
	LD	B,A			; UNIT TO B
	LD	C,$48			; UNA FUNC: GET DISK TYPE
	CALL	$FFFD			; CALL UNA, D := DISK TYPE
	LD	A,D			; DISK TYPE TO A
	CP	$40			; RAM/ROM?
	JR	NZ,DBHD			; IF NOT, TREAT AS HARD DISK
	LD	C,$45			; UNA FUNC: GET DISK INFO
	LD	DE,SECBUF		; 512 BYTE BUFFER (HOST BUFFER, FLUSHED ABOVE)
	CALL	$FFFD			; CALL UNA
	LD	HL,DPB_ROM+5		; ASSUME ROM, POINT TO DSM
	BIT	7,B			; TEST RAM DRIVE BIT
	JR	Z,DBMD1			; IF NOT SET, ROM DRIVE
	LD	HL,DPB_RAM+5		; ELSE RAM DRIVE, POINT TO DSM
	JR	DBMD1			; CONTINUE
;
#ELSE
;
	LD	C,A			; UNIT TO C
	LD	B,BF_DIODEVICE		; HBIOS FUNC: REPORT DEVICE INFO
	RST	08			; C := ATTRIBUTES, D := TYPE, E := PHYS UNIT
	OR	A			; ERROR?
	JP	NZ,DBNO			; REMOVE IF SO
	BIT	7,C			; FLOPPY?
	JR	NZ,DBFLP		; JUMP IF SO
	LD	A,D			; DEVICE TYPE
	CP	DIODEV_MD		; MEMORY DISK?
	JR	Z,DBMD			; JUMP IF SO
;
#ENDIF
;
DBHD:	; HARD DISK (AND RAM FLOPPY)
	LD	HL,ALS_HD		; ALV SIZE
	LD	C,CKS_HD		; CSV SIZE
	JR	DBALOC			; ALLOCATE
;
#IFDEF PLTWBW
;
DBFLP:	; FLOPPY
	LD	HL,ALS_FD		; ALV SIZE
	LD	C,CKS_FD		; CSV SIZE
	JR	DBALOC			; ALLOCATE
;
DBMD:	; MEMORY DISK, PHYSICAL UNIT 0 IS RAM, 1 IS ROM
	LD	HL,DPB_RAM+5		; ASSUME RAM, POINT TO DSM
	LD	A,E			; PHYSICAL UNIT
	OR	A			; RAM?
	JR	Z,DBMD1			; IF SO, CONTINUE
	LD	HL,DPB_ROM+5		; ASSUME ROM, POINT TO DSM
	DEC	A			; ROM?
	JP	NZ,DBNO			; IF NOT, UNKNOWN, REMOVE DRIVE
;
#ENDIF
;
DBMD1:	; HL POINTS TO DSM OF MEMORY DISK DPB
	LD	A,(HL)			; GET
	INC	HL			; ... DSM
	LD	H,(HL)			; ... INTO
	LD	L,A			; ... HL
	SRL	H			; DIVIDE
	RR	L			; ... BY 8
	SRL	H			; ...
	RR	L			; ...
	SRL	H			; ...
	RR	L			; ...
	INC	HL			; HL := ALV SIZE = DSM / 8 + 1
	LD	C,0			; NO CSV
;
	; FALL THRU
;
; ALLOCATE BUFFERS.  HL = ALV SIZE, C = CSV SIZE
;
DBALOC:
	LD	(DBALVZ),HL		; SAVE ALV SIZE
	LD	A,C			; ... AND
	LD	(DBCSVZ),A		; ... CSV SIZE
	LD	DE,(DBTOP)		; CURRENT TOP
	ADD	HL,DE			; ADD ALV SIZE
	JR	C,DBNO			; REMOVE ON OVERFLOW
	LD	E,C			; ADD
	LD	D,0			; ... CSV
	ADD	HL,DE			; ... SIZE
	JR	C,DBNO			; REMOVE ON OVERFLOW
	EX	DE,HL			; DE := NEW TOP
	LD	HL,HEAPEND		; SPACE
	OR	A			; ...
	SBC	HL,DE			; ... AVAILABLE?
	JR	C,DBNO			; REMOVE IF IT DOES NOT FIT
	PUSH	DE			; SAVE NEW TOP
;
	LD	HL,(DBTOP)		; ALV ADDRESS
	LD	DE,(DBALVZ)		; ALV SIZE
	ADD	HL,DE			; HL := CSV ADDRESS
	LD	A,(DBCSVZ)		; CSV
	OR	A			; ... NEEDED?
	JR	NZ,DBAL2		; IF SO, CONTINUE
	LD	H,A			; IF NOT, CSV
	LD	L,A			; ... POINTER IS ZERO
DBAL2:
	EX	DE,HL			; DE := CSV ADDRESS
	LD	HL,(HBDPH)		; DPH
	LD	BC,DPH_CSV		; OFFSET OF CSV POINTER
	ADD	HL,BC			; POINT TO IT
	LD	(HL),E			; SAVE
	INC	HL			; ... CSV
	LD	(HL),D			; ... POINTER
	INC	HL			; POINT TO ALV POINTER
	LD	DE,(DBTOP)		; ALV ADDRESS
	LD	(HL),E			; SAVE
	INC	HL			; ... ALV
	LD	(HL),D			; ... POINTER
;
	POP	HL			; RECOVER NEW TOP
	LD	(DBTOP),HL		; ... AND SAVE IT
	XOR	A			; SIGNAL OK (Z)
	RET
;
DBNO:
	LD	HL,(HBDPH)		; MARK
	LD	BC,XD_UNIT		; ... XDPH
	ADD	HL,BC			; ... AS NOT
	LD	(HL),$FF		; ... ASSIGNED
	OR	$FF			; SIGNAL REMOVED (NZ)
	RET
;
DBTOP	.DW	BUFPOOL			; NEXT FREE BYTE OF BUFFER POOL
DBALVZ	.DW	0			; ALV SIZE OF DRIVE BEING SET UP
DBCSVZ	.DB	0			; CSV SIZE OF DRIVE BEING SET UP
HBDPH	.DW	0			; DPH BEING SET UP BY DSKBLD
DBDROP	.DB	0			; NUMBER OF DRIVES REMOVED BY DSKBLD
;
;==================================================================================================
; DISK CONTROL STRUCTURES (DPB, DPH)
;==================================================================================================
;
; CSV/ALV BUFFER SIZES BY DEVICE CLASS (SEE DSKBLD).  EACH IS LARGE
; ENOUGH FOR ANY MEDIA THE CLASS OF DEVICE MAY CONTAIN.  THE ALV SIZE OF
; A MEMORY DISK IS DERIVED FROM THE DSM OF ITS DPB.
;
CKS_FD		.EQU	64	; CKS: DIR ENT / 4 = 256 / 4 = 64
ALS_FD		.EQU	710 / 8 + 1 ; ALS: (DSM / 8) + 1, LARGEST FLOPPY DSM IS 710 (1.44M)
;
CKS_HD		.EQU	0	; CKS: 0 FOR NON-REMOVABLE MEDIA
ALS_HD		.EQU	256	; ALS: BLKS / 8 = 2048 / 8 = 256 (ROUNDED UP)
;
ALS_MDMAX	.EQU	(255 * 16) / 8 + 1 ; LARGEST MEMORY DISK ALV (255 BANKS, NO CSV)
;
; DISK PARAMETER BLOCKS
;
; BLS		BSH	BLM	EXM (DSM<256)	EXM (DSM>255)
; ----------	---	---	-------------	-------------
; 1,024		3	7	0		N/A
; 2,048		4	15	1		0
; 4,096		5	31	3		1
; 8,192		6	63	7		3
; 16,384	7	127	15		7
;
; AL0/1: EACH BIT SET ALLOCATES A BLOCK OF DIR ENTRIES.	 EACH DIR ENTRY
;	 IS 32 BYTES.  BIT COUNT = (((DRM + 1) * 32) / BLS)
;
; CKS = (DIR ENT / 4), ZERO FOR NON-REMOVABLE MEDIA
;
; ALS = TOTAL BLKS (DSM + 1) / 8
;
; NOTE THAT THE DPB ENTRIES BELOW ARE LOGICAL AND USE 128 BYTES PER
; SECTOR.  THE DISK I/O ROUTINES WILL TRANSLATE TO THE PHYSICAL DISK
; FORMAT OF 512 BYTES PER SECTOR.
;__________________________________________________________________________________________________
;
; ROM DISK, 4 TRKS PER 32K BANK, 64 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 256
; ROM DISK SIZE = TOTAL ROM - 128K RESERVED FOR SYSTEM USE
;
; EXM, DSM MUST BE FILLED DYNAMICALLY (MD_INIT):
;  - EXM := (BANKS <= 16) ? 1 : 0
;  - DSM := (BANKS * 16) - 1
;
; DEFAULT VALUES BELOW ARE FOR 512K ROM, BUT ARE ADJUSTED DURING INIT
; BASED ON ACTUAL SIZE OF ROM DISK.  SEE MD_INIT.
;
DPB_ROM:
	.DW	64		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	1		; EXM: (BLKS <= 256) ? 1 : 0
	.DW	192 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = (384K / 2K BLS) - 1 = 191
	.DW	255		; DRM: DIR ENTRIES - 1 = 255
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	0		; CKS: ZERO FOR NON-REMOVABLE MEDIA
	.DW	0		; OFF: RESERVED TRACKS = 0 TRK
;__________________________________________________________________________________________________
;
; RAM DISK, 4 TRKS PER 32K BANK, 64 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 256
; RAM DISK SIZE = TOTAL RAM - 256K RESERVED FOR SYSTEM USE
;
; EXM, DSM MUST BE FILLED DYNAMICALLY (MD_INIT):
;  - EXM := (BANKS <= 16) ? 1 : 0
;  - DSM := (BANKS * 16) - 1
;
; DEFAULT VALUES BELOW ARE FOR 512K RAM, BUT ARE ADJUSTED DURING INIT
; BASED ON ACTUAL SIZE OF RAM DISK.  SEE MD_INIT.
;
DPB_RAM:
	.DW	64		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	1		; EXM: (BLKS <= 256) ? 1 : 0
	.DW	128 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = (256K / 2K BLS) - 1 = 127
	.DW	256 - 1		; DRM: DIR ENTRIES - 1 = 255
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	0		; CKS: ZERO FOR NON-REMOVABLE MEDIA
	.DW	0		; OFF: RESERVED TRACKS = 0 TRK
;__________________________________________________________________________________________________
;
; 4MB RAM FLOPPY DRIVE, 512 TRKS, 64 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 512
;
DPB_RF:
	.DW	64		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	0		; EXM: EXTENT MASK
	.DW	2048 - 1	; DSM: TOTAL STORAGE IN BLOCKS - 1 = (4MB / 2K BLS) - 1 = 2047
	.DW	512 - 1		; DRM: DIR ENTRIES - 1 = 512 - 1 = 511
	.DB	11111111B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	0		; CKS: ZERO FOR NON-REMOVABLE MEDIA
	.DW	0		; OFF: RESERVED TRACKS = 0 TRK
;__________________________________________________________________________________________________
;
; GENERIC HARD DISK DRIVE (8MB DATA SPACE + 128K RESERVED SPACE)
; 1040 TRKS (16 RESERVED), 64 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 4K, DIRECTORY ENTRIES = 512
;
DPB_HD:
	.DW	64		; SPT: SECTORS PER TRACK
	.DB	5		; BSH: BLOCK SHIFT FACTOR
	.DB	31		; BLM: BLOCK MASK
	.DB	1		; EXM: EXTENT MASK
	.DW	2048 - 1	; DSM: TOTAL STORAGE IN BLOCKS - 1 = (8MB / 4K BLS) - 1 = 2047
	.DW	512 - 1		; DRM: DIR ENTRIES - 1 = 512 - 1 = 511
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	0		; CKS: ZERO FOR NON-REMOVABLE MEDIA
	.DW	16		; OFF: RESERVED TRACKS = 16 TRKS * (128 B/SEC * 64 SEC/TRK) = 128K
;__________________________________________________________________________________________________
;
; IBM 720KB 3.5" FLOPPY DRIVE, 160 TRKS, 36 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 128
;
DPB_FD720:
	.DW	36		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	0		; EXM: EXTENT MASK
	.DW	351 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((720K - 18K OFF) / 2K BLS) - 1 = 350
	.DW	128 - 1		; DRM: DIR ENTRIES - 1 = 128 - 1 = 127
	.DB	11000000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	32		; CKS: DIRECTORY CHECK VECTOR SIZE = 128 / 4
	.DW	4		; OFF: RESERVED TRACKS = 4 TRKS * (128 B/SEC * 36 SEC/TRK) = 18K
;__________________________________________________________________________________________________
;
; IBM 1.44MB 3.5" FLOPPY DRIVE, 160 TRKS, 72 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 256
;
DPB_FD144:
	.DW	72		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	0		; EXM: EXTENT MASK
	.DW	711 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((1,440K - 18K OFF) / 2K BLS) - 1 = 710
	.DW	256 - 1		; DRM: DIR ENTRIES - 1 = 256 - 1 = 255
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	64		; CKS: DIRECTORY CHECK VECTOR SIZE = 256 / 4
	.DW	2		; OFF: RESERVED TRACKS = 2 TRKS * (128 B/SEC * 72 SEC/TRK) = 18K
;__________________________________________________________________________________________________
;
; IBM 360KB 5.25" FLOPPY DRIVE, 80 TRKS, 36 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 128
;
DPB_FD360:
	.DW	36		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	1		; EXM: EXTENT MASK
	.DW	171 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((360K - 18K OFF) / 2K BLS) - 1 = 170
	.DW	128 - 1		; DRM: DIR ENTRIES - 1 = 128 - 1 = 127
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	32		; CKS: DIRECTORY CHECK VECTOR SIZE = 128 / 4
	.DW	4		; OFF: RESERVED TRACKS = 4 TRKS * (128 B/SEC * 36 SEC/TRK) = 18K
;__________________________________________________________________________________________________
;
; IBM 1.20MB 5.25" FLOPPY DRIVE, 160 TRKS, 60 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 256
;
DPB_FD120:
	.DW	60		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	0		; EXM: EXTENT MASK
	.DW	592 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((1,200K - 15K OFF) / 2K BLS) - 1 = 591
	.DW	256 - 1		; DRM: DIR ENTRIES - 1 = 256 - 1 = 255
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	64		; CKS: DIRECTORY CHECK VECTOR SIZE = 256 / 4
	.DW	2		; OFF: RESERVED TRACKS = 2 TRKS * (128 B/SEC * 60 SEC/TRK) = 15K
;__________________________________________________________________________________________________
;
; IBM 1.11MB 8" FLOPPY DRIVE, 154 TRKS, 60 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 2K, DIRECTORY ENTRIES = 256
;
DPB_FD111:
	.DW	60		; SPT: SECTORS PER TRACK
	.DB	4		; BSH: BLOCK SHIFT FACTOR
	.DB	15		; BLM: BLOCK MASK
	.DB	0		; EXM: EXTENT MASK
	.DW	570 - 1		; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((1,155K - 15K OFF) / 2K BLS) - 1 = 569
	.DW	256 - 1		; DRM: DIR ENTRIES - 1 = 256 - 1 = 255
	.DB	11110000B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	64		; CKS: DIRECTORY CHECK VECTOR SIZE = 256 / 4
	.DW	2		; OFF: RESERVED TRACKS = 2 TRKS * (128 B/SEC * 60 SEC/TRK) = 15K
;__________________________________________________________________________________________________
;
; GENERIC HARD DISK DRIVE, NEW FORMAT (MID_HDNEW, 8MB INCLUDING RESERVED SPACE)
; 1024 TRKS (2 RESERVED), 64 SECS/TRK, 128 BYTES/SEC
; BLOCKSIZE (BLS) = 4K, DIRECTORY ENTRIES = 1024
;
DPB_HDNEW:
	.DW	64		; SPT: SECTORS PER TRACK
	.DB	5		; BSH: BLOCK SHIFT FACTOR
	.DB	31		; BLM: BLOCK MASK
	.DB	1		; EXM: EXTENT MASK
	.DW	2044 - 1	; DSM: TOTAL STORAGE IN BLOCKS - 1 = ((8MB - 16K OFF) / 4K BLS) - 1 = 2043
	.DW	1024 - 1	; DRM: DIR ENTRIES - 1 = 1024 - 1 = 1023
	.DB	11111111B	; AL0: DIR BLK BIT MAP, FIRST BYTE
	.DB	00000000B	; AL1: DIR BLK BIT MAP, SECOND BYTE
	.DW	0		; CKS: ZERO FOR NON-REMOVABLE MEDIA
	.DW	2		; OFF: RESERVED TRACKS = 2 TRKS * (128 B/SEC * 64 SEC/TRK) = 16K
;
; THE DPBS ABOVE MUST BE IN MEDIA ID ORDER (MID_MDROM FIRST, NO GAPS) AND
; ALL THE SAME SIZE.  DSK_SELECT LOCATES THEM BY MEDIA ID WITH SIMPLE
; ARITHMETIC (LIKE THE ROMWBW BPBIOS AND CP/M 3 BIOS) AND ASSIGN FINDS THE
; RAM/ROM DISK DPBS THE SAME WAY (CBX+13).
;
DPBEND	.EQU	$				; END OF DPBS
DPBSIZ	.EQU	DPB_RAM - DPB_ROM		; SIZE OF ONE DPB
DPBCNT	.EQU	MID_HDNEW			; NUMBER OF DPBS (MEDIA IDS 1..N)
;
#IF ((DPB_RF - DPB_ROM) != ((MID_RF - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_RF OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_HD - DPB_ROM) != ((MID_HD - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_HD OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_FD720 - DPB_ROM) != ((MID_FD720 - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_FD720 OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_FD144 - DPB_ROM) != ((MID_FD144 - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_FD144 OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_FD360 - DPB_ROM) != ((MID_FD360 - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_FD360 OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_FD120 - DPB_ROM) != ((MID_FD120 - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_FD120 OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_FD111 - DPB_ROM) != ((MID_FD111 - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_FD111 OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPB_HDNEW - DPB_ROM) != ((MID_HDNEW - 1) * DPBSIZ))
	.ECHO	"*** ERROR: DPB_HDNEW OUT OF MEDIA ID ORDER ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPBEND - DPB_HDNEW) != DPBSIZ)
	.ECHO	"*** ERROR: CBIOS DPBS NOT ALL THE SAME SIZE ***\n"
	.DW	DPB_ORDER_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
;
#IFDEF PLTUNA
SECBUF	.FILL	512,0	; PHYSICAL DISK SECTOR BUFFER
#ENDIF
;
;==================================================================================================
; CBIOS BUFFERS
;==================================================================================================
;
; DPH TABLE (DRIVE MAP), INDEXED BY DRIVE LETTER, 0 = NOT ASSIGNED.  AT
; BOOT, DRVMAP ASSIGNS THE XDPHS IN ORDER AND DSKBLD REMOVES THE ONES
; THAT ARE NOT ASSIGNED.
;
DPHTBL	.DW	DPH0,DPH1,DPH2,DPH3,DPH4,DPH5,DPH6,DPH7		; A-H
	.DW	DPH8,DPH9,DPH10,DPH11,DPH12,DPH13,DPH14,DPH15	; I-P
;
; EXTENDED DPHS (XDPHS), ONE PER DRIVE LETTER, LABELED AT THE DPH (LIKE
; THE ROMWBW BPBIOS).  SEE XD_xxx ABOVE FOR THE LAYOUT.
;
;DPHN	.DW	0,0,0,0,DIRBUF,0,0,0	; DPH (DPB, CSV, ALV SET LATER)
;	.DB	$FF,0			; XD_UNIT (NOT ASSIGNED), XD_SLICE
;	.DW	0,0			; XD_LBA
;
#DEFINE		DPH(LBL) \
#DEFCONT	LBL	.DW	0,0,0,0,DIRBUF,0,0,0	\
#DEFCONT		.DB	$FF,0			\
#DEFCONT		.DW	0,0
;
DPH(DPH0)
DPH(DPH1)
DPH(DPH2)
DPH(DPH3)
DPH(DPH4)
DPH(DPH5)
DPH(DPH6)
DPH(DPH7)
DPH(DPH8)
DPH(DPH9)
DPH(DPH10)
DPH(DPH11)
DPH(DPH12)
DPH(DPH13)
DPH(DPH14)
DPH(DPH15)
;
#IF (XD_SLICE != (XD_UNIT + 1))
	.ECHO	"*** ERROR: XD_SLICE MUST FOLLOW XD_UNIT (SEE DMASGN, DMPRT) ***\n"
	.DW	XD_SLICE_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
#IF ((DPH1 - DPH0) != XD_SIZE)
	.ECHO	"*** ERROR: XDPH SIZE DOES NOT MATCH XD_SIZE ***\n"
	.DW	XDPH_SIZE_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
;
DIRBUF	.FILL	128,0		; DIRECTORY BUFFER
WBOOTSTK .EQU	$		; WARM BOOT STACK, GROWS DOWN INTO DIRBUF
;
; THE CSV/ALV BUFFERS ARE ALLOCATED BY DSKBLD FROM THE BUFFER POOL,
; BUFPOOL - HEAPEND.  THE COLD BOOT INITIALIZATION CODE (BELOW) IS
; LOADED HERE AND RUNS IN PLACE, SO IT DOES NOT TAKE ANY SPACE.
;
BUFPOOL	.EQU	$		; START OF BUFFER POOL
;
;==================================================================================================
; COLD BOOT INITIALIZATION
;
; THIS CODE IS PLACED IN THE DISK BUFFER POOL TO CONSERVE SPACE AND RUNS
; IN PLACE.  THIS IS SAFE BECAUSE DSKBLD ONLY SETS THE CSV/ALV POINTERS.
; THE BUFFERS ARE FIRST WRITTEN WHEN THE BDOS LOGS IN A DRIVE.  THE ONLY
; DISK ACCESS BEFORE CP/M STARTS IS AUTOSUB, WHICH IS PLACED AT THE END
; OF THIS CODE, ABOVE THE BUFFERS OF THE DRIVES IT LOGS IN (SEE AUTOSUB).
;
;==================================================================================================
;
HEAPEND	.EQU	CBIOS_END		; TOP OF HEAP MEM IS END OF CBIOS
;
INIT:
;
#IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nStarting INIT....$"
#ENDIF
;
	;DI				; NO INTERRUPTS FOR NOW

	; ADJUST BOOT VECTOR TO REBOOT ROUTINE
	LD	HL,REBOOT		; GET REBOOT ADDRESS
	LD	(CBIOS_LOC + 1),HL	; STORE IT IN FIRST ENTRY OF CBIOS JUMP TABLE

#IFDEF PLTUNA
	; GET CRITICAL BANK ID'S
	LD	BC,$03FA		; UNA FUNC = GET CUR EXEC ENV
	CALL	$FFFD			; DE = CUR EXEC PAGE, HL = UBIOS PAGE
	LD	(BNKBIOS),HL		; SAVE UBIOS PAGE
	LD	BC,$05FA		; UNA FUNC = GET USER EXEC ENV
	CALL	$FFFD			; DE = USER LOW PAGE, HL = USER HIGH PAGE (COMMON)
	LD	(BNKUSER),DE		; SAVE USER PAGE
	LD	DE,$8000		; RAM DRIVE STARTS AT FIRST RAM BANK
	LD	(BNKRAMD),DE		; SAVE STARTING RAM DRIVE BANK

	; MAKE SURE UNA EXEC PAGE IS ACTIVE
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKUSER)			; SWITCH BACK TO EXEC BANK
	CALL	$FFFD			; DO IT (RST 08 NOT YET INSTALLED)

	; COPY BIOS PAGE ZERO TO USER BANK
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKBIOS)		; UBIOS_PAGE (SEE PAGES.INC)
	CALL	$FFFD			; DO IT (RST 08 NOT YET INSTALLED)
	PUSH	DE			; SAVE PREVIOUS BANK

	LD	HL,0			; FROM ADDRESS 0 (PAGE ZERO)
	LD	DE,SECBUF		; USE SECBUF AS BOUNCE BUFFER
	LD	BC,256			; ONE PAGE IS 256 BYTES
	LDIR				; DO IT

	LD	BC,$01FB		; UNA FUNC = SET BANK
	POP	DE			; RECOVER OPERATING BANK
	CALL	$FFFD			; DO IT (RST 08 NOT YET INSTALLED)

	LD	HL,SECBUF		; FROM SECBUF (BOUNCE BUFFER)
	LD	DE,0			; TO PAGE ZERO OF OPERATING BANK
	LD	BC,256			; ONE PAGE IS 256 BYTES
	LDIR				; DO IT

	; INSTALL UNA INVOCATION VECTOR FOR RST 08
	LD	A,$C3			; JP INSTRUCTION
	LD	(8),A			; STORE AT 0x0008
	LD	HL,($FFFE)		; UNA ENTRY VECTOR
	LD	(9),HL			; STORE AT 0x0009

#ELSE
	; GET CRITICAL BANK ID'S
	LD	BC,BC_SYSGET_BNKINFO	; HBIOS FUNC=GET SYS INFO;GET BANK ASSIGNMENTS
	RST	08			; CALL HBIOS
	LD	A,D			; GET HBIOS BANK RETURNED IN D
	LD	(BNKBIOS),A		; ... AND SAVE IT
	LD	A,E			; GET USER BANK RETURNED IN E
	LD	(BNKUSER),A		; ... AND SAVE IT
;
  #IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nReseting HBIOS....$"
  #ENDIF
;
	; SOFT RESET HBIOS
	LD	BC,BC_SYSRES_INT	; HB FUNC: RESET; INTERNAL RESET
	RST	08			; DO IT
;
  #IF DEBUG
	CALL	PRTSTRD
	.DB	"\r\nCopying HCB....$"
  #ENDIF
	; CREATE A TEMP COPY OF THE HBIOS CONFIG BLOCK (HCB)
	; FOR REFERENCE USE DURING INIT
	LD	B,BF_SYSSETCPY		; HBIOS FUNC: SETUP BANK COPY
	LD	DE,(BNKBIOS)		; D = DEST (USER BANK), E = SOURCE (BIOS BANK)
	LD	HL,HCB_SIZ		; HL = COPY LEN = SIZE OF HCB
	RST	08			; DO IT
	LD	B,BF_SYSBNKCPY		; HBIOS FUNC: PERFORM BANK COPY
	LD	HL,HCB_LOC		; COPY FROM FIXED LOCATION IN HB BANK
	LD	DE,HCB			; TO TEMP LOCATION IN USR BANK
	RST	08			; DO IT

	; CAPTURE RAM DRIVE STARTING BANK
	LD	A,(HCB + HCB_BIDRAMD0)
	LD	(BNKRAMD),A
#ENDIF

	; PARAMETER INITIALIZATION
	LD	A,DEF_IOBYTE		; LOAD DEFAULT IOBYTE
	LD	(IOBYTE),A		; STORE IT

	; CBIOS BANNER
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_BANNER		; POINT TO BANNER
	CALL	WRITESTR		; DISPLAY IT

#IFDEF PLTWBW
	; CHECK FOR HBIOS/CBIOS VERSION MISMATCH
	LD	B,BF_SYSVER		; HBIOS VERSION
	RST	08			; DO IT, DE=MAJ/MIN/UP/PAT
	LD	A,D			; A := MAJ/MIN
	CP	((RMJ << 4) | RMN)	; MATCH?
	JR	Z,INIT2			; ALL GOOD, CONTINUE
	; DISPLAY VERSION MISMATCH
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_VERMIS		; VERSION MISMATCH
	CALL	WRITESTR		; DISPLAY IT
INIT2:
#ENDIF
;
#IFDEF PLTUNA
	; SAVE COMMAND PROCESSOR IMAGE TO MALLOCED CACHE IN UNA BIOS PAGE
	LD	C,$F7		; UNA MALLOC
	LD	DE,CCP_SIZ	; SIZE OF CCP
	RST	08		; DO IT
	CALL	NZ,ERR_BIOMEM	; BIG PROBLEM
	LD	(CCPBUF),HL	; SAVE THE ADDRESS (IN BIOS MEM)

	LD	BC,$01FB	; UNA FUNC = SET BANK
	LD	DE,(BNKBIOS)	; UBIOS_PAGE (SEE PAGES.INC)
	RST	08		; DO IT
	PUSH	DE		; SAVE PREVIOUS BANK

	LD	HL,CCP_LOC	; ADDRESS IN HI MEM OF CCP
	LD	DE,(CCPBUF)	; ADDRESS OF CCP BUF IN BIOS MEM
	LD	BC,CCP_SIZ	; SIZE OF CCP
	LDIR			; DO IT

	LD	BC,$01FB	; UNA FUNC = SET BANK
	POP	DE		; RECOVER OPERATING BANK
	RST	08		; DO IT
#ELSE
	; SAVE COMMAND PROCESSOR TO ALLOCATED CACHE IN RAM BANK 1
	LD	B,BF_SYSALLOC	; HBIOS FUNC: ALLOCATE HEAP MEMORY
	LD	HL,CCP_SIZ	; SIZE TO ALLOC (SIZE OF CCP)
	RST	08		; DO IT
	CALL	NZ,ERR_BIOMEM	; BIG PROBLEM
	LD	(CCPBUF),HL	; SAVE THE ADDRESS (IN BIOS MEM)
	LD	B,BF_SYSSETCPY	; HBIOS FUNC: SETUP BANK COPY
	LD	A,(BNKUSER)	; GET USER BANK
	LD	E,A		; E = SOURCE (USER BANK)
	LD	A,(BNKBIOS)	; GET BIOS BANK
	LD	D,A		; D = DEST (BIOS BANK)
	LD	HL,CCP_SIZ	; HL = COPY LEN = SIZE OF COMMAND PROCESSOR
	RST	08		; DO IT
	LD	B,BF_SYSBNKCPY	; HBIOS FUNC: PERFORM BANK COPY
	LD	HL,CCP_LOC	; COPY FROM CCP LOCATION IN USR BANK
	LD	DE,(CCPBUF)	; TO ALLOCATED LOCATION IN HB BANK
	RST	08		; DO IT
#ENDIF

	; SET THE DEFAULT DRIVE (DRVMAP MAY CHANGE IT UNDER UNA)
	XOR	A		; ZERO ACCUM
	LD	(DEFDRIVE),A	; SET DEFAULT DRIVE TO A: TO START
;
	; DISK SYSTEM INITIALIZATION
	CALL	BLKRES		; RESET DISK (DE)BLOCKING ALGORITHM
	CALL	DEV_INIT	; INITIALIZE CHARACTER DEVICE MAP
	CALL	MD_INIT		; INITIALIZE MEMORY DISK DRIVER (RAM/ROM)
	CALL	DRVMAP		; ASSIGN DRIVE LETTERS
	CALL	DSKBLD		; ALLOCATE BUFFERS, DROP DRIVES THAT DO NOT FIT
	CALL	NEWLINE2	; FORMATTING
	LD	DE,STR_DPHINIT	; POINT TO MSG
	CALL	WRITESTR	; DISPLAY IT
	CALL	NEWLINE		; FORMATTING
	CALL	DMPRT		; SHOW DRIVE ASSIGNMENTS
;
#IFDEF PLTWBW
;
	; IF WE HAVE MULTIPLE DRIVES AND THE FIRST DRIVE IS RAM DRIVE
	; AND THE SECOND DRIVE IS ROM DRIVE OR FLASH DRIVE
	; THEN MAKE OUR DEFAULT STARTUP DRIVE THE SECOND DRIVE (B:)
;
	; CHECK IF FIRST UNIT IS RAM
	LD	C,0		; FIRST DRIVE (A:)
	CALL	DSK_GETINF	; D := UNIT
	JR	NZ,INIT2X	; IF NOT ASSIGNED, THEN DONE
	LD	B,BF_DIODEVICE	; HBIOS FUNC: REPORT DEVICE INFO
	LD	C,D		; PUT UNIT NUM IN C
	RST	08		; CALL HBIOS
	LD	A,C		; GET ATTRIBUTES
	AND	%10001111	; ISOLATE TYPE BITS
	CP	%00000101	; NOT FLOPPY, TYPE = RAM?
	JR	NZ,INIT2X	; IF NOT THEN DONE
;
	; CHECK IF SECOND UNIT IS ROM OR FLASH
	LD	C,1		; SECOND DRIVE (B:)
	CALL	DSK_GETINF	; D := UNIT
	JR	NZ,INIT2X	; IF NOT ASSIGNED, THEN DONE
	LD	B,BF_DIODEVICE	; HBIOS FUNC: REPORT DEVICE INFO
	LD	C,D		; PUT UNIT NUM IN C
	RST	08		; CALL HBIOS
	LD	A,C		; GET ATTRIBUTES
	AND	%10001101	; ISOLATE TYPE BITS, NOT FLOPPY
	CP	%00000100	; TYPE=ROM/FLASH ; Att="0xxx01x0"
	JR	NZ,INIT2X	; IF NOT THEN DONE
;
	; CRITERIA MET, ADJUST DEF DRIVE TO B:
	LD	A,1		; USE SECOND DRIVE AS DEFAULT
	LD	(DEFDRIVE),A	; RECORD DEFAULT DRIVE
;
INIT2X:
;
#ENDIF
;
#IFDEF PLTUNA
	; USE A DEDICATED BUFFER FOR UNA PHYSICAL DISK I/O
	LD	HL,SECBUF		; ADDRESS OF PHYSICAL SECTOR BUFFER
	LD	(DSKBUF),HL		; SAVE IT IN DSKBUF FOR LATER
#ELSE
	; ALLOCATE A SINGLE SECTOR DISK BUFFER ON THE HBIOS HEAP
	LD	B,BF_SYSALLOC		; BIOS FUNC: ALLOCATE HEAP MEMORY
	LD	HL,512			; 1 SECTOR, 512 BYTES
	RST	08			; DO IT
	CALL	NZ,ERR_BIOMEM		; HANDLE ERROR
	LD	(DSKBUF),HL		; RECORD THE BUFFER ADDRESS
#ENDIF
;
	; DISPLAY FREE MEMORY
	LD	DE,STR_LDR2		; FORMATTING
	CALL	WRITESTR		; AND PRINT IT
	LD	HL,HEAPEND		; SUBTRACT HIGH WATER
	LD	DE,(DBTOP)		; ... FROM TOP OF CBIOS
	OR	A			; ... WITH CF CLEAR
	SBC	HL,DE			; ... SO HL GETS BYTES FREE
	CALL	PRTDEC			; PRINT IT
	LD	DE,STR_MEMFREE		; ADD DESCRIPTION
	CALL	WRITESTR		; AND PRINT IT
;
	LD	A,(DEFDRIVE)		; GET DEFAULT DRIVE
	LD	(CDISK),A		; ... AND SETUP CDISK
;
	; OS BANNER
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_CPM		; DEFAULT TO CP/M LABEL
	LD	A,(BDOS_LOC)		; GET FIRST BYTE OF BDOS
	CP	'Z'			; IS IT A 'Z' (FOR ZSDOS)?
	JR	NZ,INIT3		; NOPE, CP/M IS RIGHT
	LD	DE,STR_ZSDOS		; SWITCH TO ZSDOS LABEL
INIT3:
	CALL	WRITESTR		; DISPLAY OS LABEL
	LD	DE,STR_TPA1		; TPA PREFIX
	CALL	WRITESTR
	LD	A,BDOS_LOC / 1024	; TPA SIZE IS START OF BDOS
	CALL	PRTDECB			; PRINT IT
	CALL	PC_PERIOD		; DECIMAL POINT
	LD	A,0 + (((BDOS_LOC % 1024) * 100) / 1024)
	CALL	PRTDECB			; MANTISSA
	LD	DE,STR_TPA2		; AND TPA SUFFIX
	CALL	WRITESTR
	CALL	NEWLINE			; FORMATTING
;
; SETUP QP/M TIMDAT ROUTINE VECTOR IN ZERO PAGE AT 0x0010
;
#IFDEF PLTWBW
  #IF QPMTIMDAT
	LD	A,$C3			; JP INSTRUCTION
	LD	($0010),A		; STORE AT 0x0010
	LD	HL,TIMDAT		; ROUTINE ADDRESS
	LD	($0011),HL		; SET VECTOR
  #ENDIF
#ENDIF
;
	RET				; DONE
;
ERR_BIOMEM:
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_HEAPOVF		; HBIOS HEAP MEM OVERFLOW
	CALL	WRITESTR		; TELL THE USER
	CALL	PANIC			; AND GRIND TO A SCREECHING HALT
;
;__________________________________________________________________________________________________
;
;
;
;__________________________________________________________________________________________________
DEV_INIT:
;
#IFDEF PLTWBW
;
	; PATCH IN CRT: DEVICE
	LD	A,(HCB + HCB_CRTDEV)	; GET CONSOLE DEVICE
	CP	$FF			; NUL MEANS NO CRT DEVICE
	JR	Z,DEV_INIT000		; IF SO, LEAVE IT ALONE
	LD	(DEVMAP + 1),A		; CONSOLE CRT
	LD	(DEVMAP + 13),A		; LIST CRT
;
	; UPDATE IOBYTE IF CRT DEVICE IS ACTIVE
	LD	A,(HCB + HCB_CRTDEV)	; GET CRT DEVICE
	LD	B,A			; SAVE IN B
	LD	A,(HCB + HCB_CONDEV)	; GET CONSOLE DEVICE
	CP	B			; COMPARE
	JR	NZ,DEV_INIT000		; IF DIFFERENT (CRT NOT ACTIVE), LEAVE IOBYTE ALONE
	LD	A,1			; IF SAME (CRT ACTIVE), SET IOBYTE FOR CON: = CRT:
	LD	(IOBYTE),A		; STORE IN IOBYTE
	LD	HL,DEV_INIT1		; INIT FIRST DEV ASSIGN ADR
	JR	DEV_INIT00		; SKIP AHEAD
;
DEV_INIT000:
	; CONSOLE IS NOT THE CRT, SO
	; ASSIGN CURRENT CONSOLE AS TTY
	LD	A,(HCB + HCB_CONDEV)	; GET CONSOLE DEVICE
	CALL	DEV_INIT1		; ASSIGN AS TTY
;
DEV_INIT00:
	; LOOP THRU DEVICES ADDING DEVICES TO DEVMAP
	; CONSOLE DEVICE WAS ALREADY DONE, SO IT IS SKIPPED HERE
	LD	BC,BC_SYSGET_CIOCNT	; HBIOS FUNC: GET SYS INFO; GET CIO UNIT COUNT
	RST	08			; E := SERIAL UNIT COUNT
	LD	B,E			; COUNT TO B
	LD	C,0			; UNIT INDEX
DEV_INIT0:
	LD	A,(HCB + HCB_CONDEV)	; CURRENT CONSOLE UNIT
	CP	C			; IS CURRENT CONSOLE?
	LD	A,C			; UNIT INDEX TO ACCUM
	CALL	NZ,JPHL			; DO IF NOT CURRENT CONSOLE
	INC	C			; NEXT UNIT
	DJNZ	DEV_INIT0		; LOOP TILL DONE
	RET				; ALL DONE
;
DEV_INIT1:
	; PATCH IN COM0: DEVICE ENTRIES, COM0: IS TTY:
	LD	(DEVMAP + 0),A		; TTY: @ CON:
	LD	(DEVMAP + 4),A		; TTY: @ RDR:
	LD	(DEVMAP + 8),A		; TTY: @ PUN:
	LD	(DEVMAP + 12),A		; TTY: @ LST:
	LD	HL,DEV_INIT2		; HL := CODE FOR NEXT DEVICE
	RET
;
DEV_INIT2:
	; PATCH IN COM1: DEVICE ENTRIES, COM1: IS UC1:, PTR:, PTP:, LPT:
	LD	(DEVMAP + 3),A		; UC1: @ CON:
	LD	(DEVMAP + 5),A		; PTR: @ RDR:
	LD	(DEVMAP + 9),A		; PTP: @ PUN:
	LD	(DEVMAP + 14),A		; LPT: @ LST:
	LD	HL,DEV_INIT3		; HL := CODE FOR NEXT DEVICE
	RET
;
DEV_INIT3:
	; PATCH IN COM2: DEVICE ENTRIES, COM2: IS UR1:, UP1:, UL1:
	LD	(DEVMAP + 6),A		; UR1: @ RDR:
	LD	(DEVMAP + 10),A		; UP1: @ PUN:
	LD	(DEVMAP + 15),A		; UL1: @ LST:
	LD	HL,DEV_INIT4		; HL := CODE FOR NEXT DEVICE
	RET
;
DEV_INIT4:
	; PATCH IN COM3: DEVICE ENTRIES, COM3: IS UR2:, UP2:
	LD	(DEVMAP + 7),A		; UR2: @ RDR:
	LD	(DEVMAP + 11),A		; UP2: @ PUN:
	LD	HL,DEV_INIT5		; HL := CODE FOR NEXT DEVICE
	RET
;
DEV_INIT5:				; FAILSAFE IN CASE MORE THAN 4 COM DEVICES
	; FALL THRU
;
#ENDIF
	RET
;
;
;
;__________________________________________________________________________________________________
MD_INIT:
;
; UPDATE THE RAM/ROM DPB STRUCTURES BASED ON HARDWARE
;
#IFDEF PLTWBW
	; NOTE: ROM AND/OR RAM DISK MAY NOT BE ACTIVE, BUT WE GO
	; AHEAD AND UPDATE BOTH DPBS ANYWAY.  IT CAUSES NO HARM SINCE
	; INACTIVE RAM/ROM DISK WILL NEVER BE ACCESSED.
;
	; ROM DISK
	LD	A,(HCB + HCB_ROMD_BNKS)	; ROM DISK SIZE IN BANKS
	LD	IX,DPB_ROM		; ADDRESS OF DPB
	CALL	MD_INIT1		; FIX IT UP
;
	; RAM DISK
	LD	A,(HCB + HCB_RAMD_BNKS)	; RAM DISK SIZE IN BANKS
	LD	IX,DPB_RAM		; ADDRESS OF DPB
	CALL	MD_INIT1		; FIX IT UP
;
	JR	MD_INIT4		; DONE
;
MD_INIT1:
;
	; PUT USABLE BANK COUNT IN HL
	LD	L,A		; PUT IN LSB OF HL
	LD	H,0		; MSB IS ALWAYS ZERO
;
	; UPDATE EXM FIELD
	LD	A,L		; LSB OF PAGE COUNT
	CP	16 + 1		; COMPARE TO EXM THRESHOLD
	LD	A,1		; ASSUME <= 16 BANKS, EXM := 1
	JR	C,MD_INIT2
	XOR	A		; > 16 BANKS, EXM := 0
MD_INIT2:
	LD	(IX + 4),A	; SAVE EXM VALUE
;
	; UPDATE DSM FIELD
	LD	B,4		; ROTATE 4 TIMES TO MULTIPLY BY 16
MD_INIT3:
	SLA	L		; SHIFT LSB
	RL	H		; SHIFT MSB W/ CARRY
	DJNZ	MD_INIT3	; REPEAT AS NEEDED
	DEC	HL		; SUBTRACT 1 FOR PROPER DSM VALUE
	LD	(IX+5),L	; SAVE UPDATED
	LD	(IX+6),H	; ... DSM VALUE
	RET
;
MD_INIT4:
;
#ENDIF
;
#IFDEF PLTUNA
;
; INITIALIZE RAM DISK BY FILLING DIRECTORY WITH 'E5' BYTES
; FILL FIRST 8K OF RAM DISK TRACK 1 WITH 'E5'
;
#IF (CLRRAMDISK != CLR_NEVER)
	DI				; NO INTERRUPTS
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKRAMD)		; FIRST BANK OF RAM DISK
	CALL	$FFFD			; DO IT (RST 08 NOT SAFE HERE)
;
#IF (CLRRAMDISK == CLR_AUTO)
	; CHECK THE FIRST SECTOR (512 BYTES) FOR ALL ZEROES.  IF SO,
	; IT IMPLIES THE RAM IS UNINITIALIZED.
	LD	HL,0			; START AT BEGINING OF RAM DISK
	LD	BC,512			; COMPARE 512 BYTES
	XOR	A			; COMPARE TO ZERO
CLRRAM000:
	CPI				; A - (HL), HL++, BC--
	JR	NZ,CLRRAM00		; IF NOT ZERO, GO TO NEXT TEST
	JP	PE,CLRRAM000		; LOOP THRU ALL BYTES
	JR	CLRRAM2			; ALL ZEROES, JUMP TO INIT
CLRRAM00:
	; CHECK FIRST 32 DIRECTORY ENTRIES.  IF ANY START WITH AN INVALID
	; VALUE, INIT THE RAM DISK.  VALID ENTRIES ARE E5 (EMPTY ENTRY),
	; 0-31 (USER NUMBER, ZSDOS ALLOWS 16-31), $20 (DIRECTORY LABEL) OR
	; $21 (DATE STAMPS).
	LD	HL,0
	LD	DE,32
	LD	B,32
CLRRAM0:
	LD	A,(HL)
	CP	$E5
	JR	Z,CLRRAM1		; E5 IS VALID
	CP	$21 + 1
	JR	C,CLRRAM1		; 0-$21 IS ALSO VALID
	JR	CLRRAM2			; INVALID ENTRY! JUMP TO INIT
CLRRAM1:
	ADD	HL,DE			; LOOP FOR 32 ENTRIES
	DJNZ	CLRRAM0
;	JR	CLRRAM2			; *DEBUG*
	JR	CLRRAM3			; ALL ENTRIES VALID, BYPASS INIT
CLRRAM2:
#ENDIF
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKUSER)		; SWITCH BACK TO EXEC BANK FOR WRITESTR
	CALL	$FFFD			; DO IT (RST 08 NOT SAFE HERE)
;
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_INITRAMDISK	; RAM DISK INIT MESSAGE
	CALL	WRITESTR		; DISPLAY IT
;
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKRAMD)		; FIRST BANK OF RAM DISK
	CALL	$FFFD			; DO IT (RST 08 NOT SAFE HERE)
;
	LD	HL,0			; SOURCE ADR FOR FILL
	LD	BC,$2000		; LENGTH OF FILL IS 8K
	LD	A,$E5			; FILL VALUE
	CALL	FILL			; DO IT
CLRRAM3:
	LD	BC,$01FB		; UNA FUNC = SET BANK
	LD	DE,(BNKUSER)		; SWITCH BACK TO EXEC BANK
	CALL	$FFFD			; DO IT (RST 08 NOT SAFE HERE)
	EI				; RESUME INTERRUPTS
;
#ENDIF
;
#ELSE
;
; INITIALIZE RAM DISK BY FILLING DIRECTORY WITH 'E5' BYTES
; FILL FIRST 8K OF RAM DISK TRACK 1 WITH 'E5'
;
#IF (CLRRAMDISK != CLR_NEVER)
	LD	A,(BNKRAMD)		; FIRST BANK OF RAM DISK
	CP	$FF			; $FF SIGNIFIES NO RAM DISK
	RET	Z			; BAIL OUT IF NO RAM DISK
	DI				; NO INTERRUPTS
	CALL	HB_BNKSEL		; SELECT BANK

#IF (CLRRAMDISK == CLR_AUTO)
	; CHECK THE FIRST SECTOR (512 BYTES) FOR ALL ZEROES.  IF SO,
	; IT IMPLIES THE RAM IS UNINITIALIZED.
	LD	HL,0			; START AT BEGINING OF RAM DISK
	LD	BC,512			; COMPARE 512 BYTES
	XOR	A			; COMPARE TO ZERO
CLRRAM000:
	CPI				; A - (HL), HL++, BC--
	JR	NZ,CLRRAM00		; IF NOT ZERO, GO TO NEXT TEST
	JP	PE,CLRRAM000		; LOOP THRU ALL BYTES
	JR	CLRRAM2			; ALL ZEROES, JUMP TO INIT
CLRRAM00:
	; CHECK FIRST 32 DIRECTORY ENTRIES.  IF ANY START WITH AN INVALID
	; VALUE, INIT THE RAM DISK.  VALID ENTRIES ARE E5 (EMPTY ENTRY),
	; 0-31 (USER NUMBER, ZSDOS ALLOWS 16-31), $20 (DIRECTORY LABEL) OR
	; $21 (DATE STAMPS).
	LD	HL,0
	LD	DE,32
	LD	B,32
CLRRAM0:
	LD	A,(HL)
	CP	$E5
	JR	Z,CLRRAM1		; E5 IS VALID
	CP	$21 + 1
	JR	C,CLRRAM1		; 0-$21 IS ALSO VALID
	JR	CLRRAM2			; INVALID ENTRY! JUMP TO INIT
CLRRAM1:
	ADD	HL,DE			; LOOP FOR 32 ENTRIES
	DJNZ	CLRRAM0
;	JR	CLRRAM2			; *DEBUG*
	JR	CLRRAM3			; ALL ENTRIES VALID, BYPASS INIT
CLRRAM2:
#ENDIF
	LD	A,(BNKUSER)		; SWITCH BACK TO USER BANK
	CALL	HB_BNKSEL		; SELECT BANK
	EI				; INTERRUPTS OK AGAIN
	CALL	NEWLINE2		; FORMATTING
	LD	DE,STR_INITRAMDISK	; RAM DISK INIT MESSAGE
	CALL	WRITESTR		; DISPLAY IT
	DI				; DISABLE INTERRUPTS AGAIN
	LD	A,(BNKRAMD)		; SWITCH BACK TO FIRST RAM BANK
	CALL	HB_BNKSEL		; SELECT BANK
	LD	HL,0			; SOURCE ADR FOR FILL
	LD	BC,$2000		; LENGTH OF FILL IS 8K
	LD	A,$E5			; FILL VALUE
	CALL	FILL			; DO IT
CLRRAM3:
	LD	A,(BNKUSER)		; USR BANK (TPA)
	CALL	HB_BNKSEL		; SELECT BANK
	EI				; RESUME INTERRUPTS
#ENDIF
;
#ENDIF
;
	RET
;
;
;__________________________________________________________________________________________________
;
; ASSIGN DRIVE LETTERS TO DISK UNITS AND SLICES.  THE BOOT UNIT/SLICE IS
; A:, THEN THE REMAINING DISK UNITS IN UNIT ORDER.  HARD DISKS GET 8, 4
; OR 2 SLICES FOR 1, 2 OR MORE HARD DISKS.  DMASGN STORES THE UNIT AND
; SLICE IN THE XDPH OF EACH DRIVE.  DSKBLD THEN ALLOCATES THE CSV/ALV
; BUFFERS AND REMOVES THE DRIVES THAT ARE NOT ASSIGNED.
;
; FIRST, A PLATFORM SPECIFIC PART BUILDS THE LIST OF USABLE UNITS
; (DRVLST, BIT 7 SET IF A HARD DISK).  THE COMMON PART THEN ASSIGNS THE
; DRIVE LETTERS.  THE HBIOS VERSION IS KEPT AS CLOSE AS POSSIBLE TO
; DRVMAP IN THE ROMWBW BPBIOS AND CP/M 3 BIOS.
;
DRVMAP:	; NEXT DRIVE LETTER TO ASSIGN IS A: (FIRST DPHTBL ENTRY)
	LD	HL,DPHTBL		; FIRST DPHTBL ENTRY
	LD	(DMDTBL),HL		; ... IS NEXT TO ASSIGN
	LD	A,NDRVS			; ALL DRIVE LETTERS
	LD	(DMLEFT),A		; ... ARE LEFT TO ASSIGN
;
#IFDEF PLTUNA
;
; UNA: ALL UNITS ARE USABLE.  RAM/ROM UNITS GET ONE SLICE, ALL OTHERS
; ARE TREATED AS HARD DISKS.  IF BOOTED FROM ROM, THERE IS NO BOOT
; VOLUME TO PUT FIRST (BOOTVOL := $FFFF) AND THE DEFAULT DRIVE IS B:
; (DEFDRIVE IS ZEROED BEFORE DRVMAP IS CALLED).
;
	; GET THE BOOT UNIT/SLICE (BECOMES A:)
	LD	BC,$00FC		; UNA FUNC: GET BOOTSTRAP HISTORY
	RST	08			; CALL UNA
	LD	A,L			; PUT IN ACCUM
	AND	$0F			; UNIT IN LOW NIBBLE
	LD	D,A			; UNIT NUM TO D
	LD	A,L			; GET ORIGINAL VALUE BACK
	RLCA				; MOVE SLICE TO LOW NIBBLE
	RLCA				; ...
	RLCA				; ...
	RLCA				; ...
	AND	$0F			; SLICE NOW IN LOW NIBBLE
	LD	E,A			; SLICE TO E
	LD	A,D			; BOOT UNIT
	CP	1			; ROM BOOT?
	JR	NZ,DMAPU1		; IF NOT, BOOT VOLUME IS A:
	LD	(DEFDRIVE),A		; ROM BOOT, DEFAULT DRIVE IS B: (A = 1)
	LD	DE,$FFFF		; ... AND NO BOOT VOLUME TO PUT FIRST
DMAPU1:
	LD	(BOOTVOL),DE		; D -> UNIT, E -> SLICE
;
	; BUILD THE LIST OF USABLE UNITS (DRVLST)
	LD	B,0			; START WITH UNIT 0
	LD	HL,DRVLST		; INIT HL PTR TO DRIVE LIST
DMAPU2:
	LD	A,B			; UNIT
	CP	16			; LIST FULL?
	JR	NC,DMAPU4		; IF SO, DONE
	PUSH	HL			; SAVE LIST PTR
	LD	C,$48			; UNA FUNC: GET DISK TYPE
	LD	L,0			; PRESET UNIT COUNT TO ZERO
	CALL	$FFFD			; CALL UNA, B IS ASSUMED TO BE UNTOUCHED!!!
	LD	A,L			; UNIT COUNT TO A
	POP	HL			; RESTORE LIST PTR
	OR	A			; PAST END?
	JR	Z,DMAPU4		; IF SO, DONE
	LD	A,D			; DISK TYPE
	CP	$40			; RAM/ROM?
	LD	A,B			; A := UNIT
	JR	Z,DMAPU3		; IF SO, NOT A HARD DISK
	OR	$80			; FLAG HARD DISK IN THE LIST
DMAPU3:
	LD	(HL),A			; ADD UNIT TO LIST
	INC	HL			; BUMP PTR
	INC	B			; NEXT UNIT
	JR	DMAPU2		; LOOP
;
DMAPU4:
	; COUNT THE UNITS (D) AND THE HARD DISKS AMONG THEM (E)
	LD	D,B			; ALL UNITS ARE USABLE
	LD	E,0			; INIT HARD DISK COUNT
	LD	A,B			; UNIT COUNT
	OR	A			; ANY DISKS?
	RET	Z			; DONE IF NOT
	LD	HL,DRVLST		; DRIVE LIST
DMAPU5:
	BIT	7,(HL)			; HARD DISK?
	JR	Z,DMAPU6		; IF NOT, SKIP
	INC	E			; COUNT HARD DISK
DMAPU6:
	INC	HL			; NEXT LIST ENTRY
	DJNZ	DMAPU5		; LOOP
;
#ELSE
;
; HBIOS: REMOVABLE UNITS ARE ALWAYS USABLE, OTHERS ONLY IF ONLINE.
; HIGH CAPACITY UNITS ARE HARD DISKS.
;
	; GET THE BOOT UNIT/SLICE (BECOMES A:)
	LD	DE,(HCB + HCB_BOOTVOL)	; D := BOOT UNIT, E := BOOT SLICE
	LD	(BOOTVOL),DE		; SAVE BOTH
;
	; GET THE TOTAL COUNT OF HBIOS DISK UNITS
	LD	BC,BC_SYSGET_DIOCNT	; HBIOS FUNC: DISK UNIT COUNT
	RST	08			; E := UNIT COUNT
	LD	A,E			; COUNT TO A
	OR	A			; ANY DISKS?
	RET	Z			; DONE IF NOT
;
	; BUILD THE LIST OF USABLE UNITS (DRVLST), COUNTING THE USABLE
	; UNITS (D) AND THE HARD DISKS AMONG THEM (E)
	LD	B,A			; LOOP COUNTER
	LD	C,0			; UNIT
	LD	HL,DRVLST		; INIT HL PTR TO DRIVE LIST
	LD	DE,0			; INIT COUNTS
DMAP1:
	PUSH	BC			; SAVE LOOP CONTROL
	CALL	DMCHK			; ADD UNIT TO LIST IF USABLE
	POP	BC			; RESTORE LOOP CONTROL
	INC	C			; NEXT UNIT
	DJNZ	DMAP1		; LOOP
;
#ENDIF
;
	; COMMON PART: D = NUMBER OF UNITS IN DRVLST, E = NUMBER OF HARD DISKS
	LD	A,D			; UNIT COUNT
	LD	(DRVLSC),A		; SAVE COUNT OF UNITS IN LIST
;
	; SLICES PER HARD DISK, 1 HD -> 8, 2 HD -> 4, 3+ HD -> 2
	LD	A,8			; 8 SLICES PER HARD DISK
	DEC	E			; ONE HARD DISK?
	JR	Z,DMAP2		; IF SO, DONE
	RRCA				; 4 SLICES PER HARD DISK
	DEC	E			; TWO HARD DISKS?
	JR	Z,DMAP2		; IF SO, DONE
	RRCA				; 2 SLICES PER HARD DISK
DMAP2:
	LD	(HDSPV),A		; SAVE SLICES PER HARD DISK
;
	; ALWAYS ASSIGN BOOT SLICE TO A:
	LD	DE,(BOOTVOL)		; BOOT UNIT/SLICE
#IFDEF PLTUNA
	LD	A,D			; BOOT UNIT
	INC	A			; NO BOOT VOLUME (ROM BOOT)?
	CALL	NZ,DMASGN		; IF NOT, ASSIGN TO DRIVE A:
#ELSE
	CALL	DMASGN		; ASSIGN TO DRIVE A:
#ENDIF
;
	; ASSIGN DRIVE LETTERS TO THE SLICES OF EACH UNIT IN THE LIST
	LD	A,(DRVLSC)		; UNIT COUNT
	OR	A			; ANY?
	RET	Z			; DONE IF NOT
	LD	B,A			; LOOP COUNTER
	LD	HL,DRVLST		; DRIVE LIST
DMAP3:
	PUSH	BC			; SAVE LOOP CONTROL
	PUSH	HL			; SAVE LIST PTR
	LD	A,(HL)			; LIST ENTRY
	AND	$7F			; STRIP HARD DISK FLAG
	LD	D,A			; D := UNIT
	LD	E,0			; E := SLICE
	LD	B,1			; ONE SLICE IF NOT A HARD DISK
	BIT	7,(HL)			; HARD DISK?
	JR	Z,DMAP4		; IF NOT, SKIP
	LD	A,(HDSPV)		; ELSE USE SLICES PER HARD DISK
	LD	B,A			; ... AS LOOP COUNTER
DMAP4:
	LD	HL,(BOOTVOL)		; H := BOOT UNIT, L := BOOT SLICE
	OR	A			; CLEAR CARRY
	SBC	HL,DE			; BOOT UNIT/SLICE?
	CALL	NZ,DMASGN		; IF NOT, ASSIGN IT (ALREADY A:)
	INC	E			; NEXT SLICE
	DJNZ	DMAP4		; LOOP
	POP	HL			; RESTORE LIST PTR
	INC	HL			; NEXT UNIT IN LIST
	POP	BC			; RESTORE LOOP CONTROL
	DJNZ	DMAP3		; LOOP
	RET				; DONE
;
#IFDEF PLTWBW
;
; CHECK HBIOS DISK UNIT C.  IF IT IS USABLE, ADD IT TO THE LIST AT HL
; (BIT 7 SET IF A HARD DISK) AND COUNT IT IN D (AND IN E IF A HARD
; DISK).  REMOVABLE UNITS ARE ALWAYS USABLE, OTHERS ONLY IF ONLINE.
; USES AF, B.
;
DMCHK:
	PUSH	DE			; SAVE COUNTS
	PUSH	HL			; SAVE LIST PTR
	PUSH	BC			; SAVE UNIT
	LD	B,BF_DIODEVICE		; HBIOS FUNC: REPORT DEVICE INFO
	RST	08			; C := ATTRIBUTES
	LD	A,C			; ATTRIBUTES TO A
	POP	BC			; RESTORE UNIT
	POP	HL			; RESTORE LIST PTR
	POP	DE			; RESTORE COUNTS
;
	LD	B,A			; B := ATTRIBUTES
	BIT	6,B			; REMOVABLE?
	JR	NZ,DMCHK1		; IF SO, SKIP MEDIA CHECK
;
	PUSH	DE			; SAVE COUNTS
	PUSH	HL			; SAVE LIST PTR
	PUSH	BC			; SAVE UNIT
	LD	B,BF_DIOMEDIA		; HBIOS FUNC: SENSE MEDIA
	LD	E,1			; PERFORM MEDIA DISCOVERY
	RST	08			; DO IT
	OR	A			; ONLINE?
	POP	BC			; RESTORE UNIT
	POP	HL			; RESTORE LIST PTR
	POP	DE			; RESTORE COUNTS
	RET	NZ			; SKIP UNIT IF NOT
;
DMCHK1:
	INC	D			; COUNT USABLE UNIT
	LD	A,C			; A := UNIT
	BIT	5,B			; HIGH CAPACITY (HARD DISK)?
	JR	Z,DMCHK2		; IF NOT, SKIP
	INC	E			; COUNT HARD DISK
	OR	$80			; ... AND FLAG IT IN THE LIST
DMCHK2:
	LD	(HL),A			; ADD UNIT TO LIST
	INC	HL			; BUMP PTR
	RET
;
#ENDIF
;
; ASSIGN UNIT D, SLICE E TO THE NEXT DRIVE LETTER (DPHTBL ENTRY), IF ANY
; ARE LEFT.  PRESERVES BC, DE.  THE XDPH OF THE DRIVE LETTER IS USED.
;
; THIS IS KEPT AS CLOSE AS POSSIBLE TO DMASGN IN THE ROMWBW BPBIOS.
;
DMASGN:
	LD	A,(DMLEFT)		; DRIVE LETTERS LEFT
	OR	A			; ANY?
	RET	Z			; IGNORE IF NOT
	DEC	A			; COUNT THIS ONE
	LD	(DMLEFT),A		; ... AND SAVE
	PUSH	BC			; PRESERVE BC
	LD	HL,(DMDTBL)		; HL := NEXT DPHTBL ENTRY
	LD	C,(HL)			; BC := DPH
	INC	HL			; ...
	LD	B,(HL)			; ...
	INC	HL			; ADVANCE TO
	LD	(DMDTBL),HL		; ... FOLLOWING DPHTBL ENTRY
	LD	HL,XD_UNIT		; SET
	ADD	HL,BC			; ...
	LD	(HL),D			; ... UNIT
	INC	HL			; BUMP TO SLICE FIELD
	LD	(HL),E			; SET SLICE
	POP	BC			; RESTORE BC
	RET
;
; DISPLAY THE DRIVE ASSIGNMENTS.  THIS IS KEPT AS CLOSE AS POSSIBLE TO
; DMPRT IN THE ROMWBW BPBIOS AND CP/M 3 BIOS.
;
DMPRT:
	LD	HL,DPHTBL		; POINT TO DRIVE TABLE
	LD	B,NDRVS			; LOOP THRU ALL
	LD	C,'A'			; FIRST DRIVE LETTER
DMPR1:
	PUSH	BC			; SAVE LOOP CONTROL
	PUSH	HL			; SAVE DPHTBL PTR
	LD	E,(HL)			; GET DPH POINTER
	INC	HL			; ... FROM
	LD	D,(HL)			; ... DPHTBL
	LD	A,D			; DRIVE
	OR	E			; ... DEFINED?
	JR	Z,DMPR9			; SKIP IF NOT
	PUSH	DE			; SAVE DPH
	LD	DE,STR_LDR		; PRINT PREFIX (NEWLINE, 2 SPACES)
	CALL	WRITESTR		; ...
	LD	A,C			; DRIVE LETTER
	CALL	COUT			; PRINT IT
	CALL	PC_COLON		; FORMATTING
	LD	A,'='			; ...
	CALL	COUT			; ...
	POP	HL			; DPH
	LD	BC,XD_UNIT		; POINT
	ADD	HL,BC			; ... TO XD_UNIT
	PUSH	HL			; SAVE POINTER
	LD	A,(HL)			; GET DISK UNIT NUMBER
	CALL	PDEV			; PRINT DEVICE TAG AND NUMBER
	CALL	PC_COLON		; SEPARATOR
	POP	HL			; RECOVER UNIT POINTER
	INC	HL			; BUMP TO SLICE
	LD	A,(HL)			; GET SLICE NUMBER
	CALL	PRTDECB			; ... AND PRINT IT
DMPR9:
	POP	HL			; RESTORE DPHTBL PTR
	INC	HL			; NEXT
	INC	HL			; ... ENTRY
	POP	BC			; RESTORE LOOP CONTROL
	INC	C			; NEXT DRIVE LETTER
	DJNZ	DMPR1			; LOOP THRU ALL
	RET
;
PDEV:
;
; PRINT THE DEVICE MNEMONIC AND UNIT NUMBER FOR DISK UNIT IN A
; DESTROY NO REGISTERS OTHER THAN A
;
; THIS IS KEPT AS CLOSE AS POSSIBLE TO PRTDEV IN ASSIGN AND PDEV IN THE
; ROMWBW BPBIOS AND CP/M 3 BIOS.
;
	PUSH	BC		; PRESERVE BC
	PUSH	DE		; PRESERVE DE
	PUSH	HL		; PRESERVE HL
;
#IFDEF PLTUNA
;
PDEVU:	; UNA MODE
	LD	B,A		; B := UNIT NUM
	PUSH	BC		; SAVE FOR LATER
	LD	C,$48		; UNA FUNC: GET DISK TYPE
	CALL	$FFFD		; CALL UNA
	LD	A,D		; DISK TYPE TO A
	POP	BC		; RECOVER UNIT NUM IN B
;
	; PICK STRING BASED ON DISK TYPE
	CP	$40		; RAM/ROM?
	JR	Z,PDEVU1	; IF SO, HANDLE IT
	LD	DE,DEVIDE	; IDE STRING
	CP	$41		; IDE?
	JR	Z,PDEVU2	; IF SO, PRINT IT
	LD	DE,DEVPPIDE	; PPIDE STRING
	CP	$42		; PPIDE?
	JR	Z,PDEVU2	; IF SO, PRINT IT
	LD	DE,DEVSD	; SD STRING
	CP	$43		; SD?
	JR	Z,PDEVU2	; IF SO, PRINT IT
	LD	DE,DEVDSD	; DSD STRING
	CP	$44		; DSD?
	JR	Z,PDEVU2	; IF SO, PRINT IT
	LD	DE,DEVUNK	; OTHERWISE, UNKNOWN
	JR	PDEVU2	; PRINT IT
;
PDEVU1:	; HANDLE RAM/ROM
	PUSH	BC		; SAVE UNIT NUM
	LD	C,$45		; UNA FUNC: GET DISK INFO
	LD	DE,INIBUF	; 512 BYTE BUFFER
	CALL	$FFFD		; CALL UNA
	BIT	7,B		; TEST RAM DRIVE BIT
	POP	BC		; RECOVER UNIT NUM
	LD	DE,DEVROM	; ASSUME ROM
	JR	Z,PDEVU2	; IF SO, PRINT IT
	LD	DE,DEVRAM	; ELSE RAM
;
PDEVU2:
	CALL	WRITESTR	; PRINT THE DEVICE MNEMONIC
	LD	A,B		; LOAD UNIT NUM
	JR	PDEVX		; PRINT IT AND RETURN
;
#ELSE
;
PDEVW:	; WBW MODE
	LD	E,A		; UNIT TO E
	PUSH	DE		; SAVE UNIT (IN E)
	LD	BC,BC_SYSGET_DIOTAG ; HBIOS FUNC: GET DISK UNIT TAG
	LD	HL,TAGBUF	; BUFFER FOR TAG
	RST	08		; CALL HBIOS
	LD	DE,TAGBUF	; TAG STRING
	OR	A		; SUCCESS?
	JR	Z,PDEVW1	; IF SO, USE IT
	LD	DE,DEVUNK	; ELSE UNKNOWN
PDEVW1:
	CALL	WRITESTR	; PRINT THE DEVICE MNEMONIC
	POP	BC		; C := UNIT
	LD	B,BF_DIODEVICE	; HBIOS FUNC: REPORT DEVICE INFO
	RST	08		; CALL HBIOS, E := DEVICE NUMBER
	LD	A,E		; LOAD DEVICE NUMBER
;
#ENDIF
;
PDEVX:
	CALL	PRTDECB		; PRINT UNIT NUMBER
	POP	HL		; RECOVER HL
	POP	DE		; RECOVER DE
	POP	BC		; RECOVER BC
	RET
;
#IFDEF PLTUNA
;
DEVUNK		.DB	"???$"
DEVRAM		.DB	"RAM$"
DEVROM		.DB	"ROM$"
DEVIDE		.DB	"IDE$"
DEVPPIDE	.DB	"PPIDE$"
DEVSD		.DB	"SD$"
DEVDSD		.DB	"DSD$"
;
#ELSE
;
DEVUNK	.DB	"???$"
;
#ENDIF
;
;
;
;
;__________________________________________________________________________________________________
;
; INITIALIZATION Utilities
;
; PRINT VALUE OF A IN DECIMAL WITH LEADING ZERO SUPPRESSION
;
PRTDECB:
	PUSH	HL
	PUSH	AF
	LD	L,A
	LD	H,0
	CALL	PRTDEC
	POP	AF
	POP	HL
	RET
;
; PRINT VALUE OF HL IN DECIMAL WITH LEADING ZERO SUPPRESSION
;
PRTDEC:
	PUSH	BC
	PUSH	DE
	PUSH	HL
	LD	E,'0'
	LD	BC,-10000
	CALL	PRTDEC1
	LD	BC,-1000
	CALL	PRTDEC1
	LD	BC,-100
	CALL	PRTDEC1
	LD	C,-10
	CALL	PRTDEC1
	LD	E,0
	LD	C,-1
	CALL	PRTDEC1
	POP	HL
	POP	DE
	POP	BC
	RET
PRTDEC1:
	LD	A,'0' - 1
PRTDEC2:
	INC	A
	ADD	HL,BC
	JR	C,PRTDEC2
	SBC	HL,BC
	CP	E
	JR	Z,PRTDEC3
	LD	E,0
	CALL	COUT
PRTDEC3:
	RET
;
#IF ((DEBUG | DSKTRACE) == 0)
ORG_UTIL	.EQU	$
#INCLUDE "util.asm"
SIZ_UTIL	.EQU	$ - ORG_UTIL
		.ECHO	"UTIL (init) occupies "
		.ECHO	SIZ_UTIL
		.ECHO	" bytes.\n"
#ENDIF
;
;__________________________________________________________________________________________________
;
; INITIALIZATION Working Storage
;
BOOTVOL	.DW	0			; BOOT VOLUME, MSB=BOOT UNIT, LSB=BOOT SLICE
HDSPV	.DB	2			; SLICES PER VOLUME FOR HARD DISKS (MUST BE >= 1)
DRVLSC	.DB	0			; NUMBER OF UNITS IN DRVLST
DRVLST	.FILL	16			; USABLE DISK UNITS (BIT 7 = HARD DISK)
					; (AT MOST 16 DISK UNITS)
DMDTBL	.DW	0			; NEXT DPH TABLE ENTRY TO ASSIGN
DMLEFT	.DB	0			; NUMBER OF DRIVE LETTERS LEFT TO ASSIGN
;
#IFDEF PLTWBW
BNKRAMD	.DB	0			; STARTING BANK ID FOR RAM DRIVE (WBW)
#ENDIF
#IFDEF PLTUNA
BNKRAMD	.DW	0			; STARTING BANK ID FOR RAM DRIVE (UNA)
#ENDIF
;
STR_BANNER	.DB	"CBIOS v", BIOSVER, " [", PLTSTR, "]$"
STR_INITRAMDISK	.DB	"Formatting RAMDISK...$"
STR_LDR2	.DB	"\r\n"
STR_LDR		.DB	"\r\n  $"
STR_DPHINIT	.DB	"Configuring Drives...$"
STR_HEAPOVF	.DB	" *** Insufficient HBIOS Heap Memory ***$"
STR_VERMIS	.DB	7,"*** WARNING: HBIOS/CBIOS Version Mismatch ***$"
STR_MEMFREE	.DB	" Disk Buffer Bytes Free$"
STR_CPM		.DB	"CP/M-80 v2.2$"
STR_ZSDOS	.DB	"ZSDOS v1.1$"
STR_TPA1	.DB	", $"
STR_TPA2	.DB	"K TPA$"

#IFDEF PLTUNA
INIBUF	.FILL	512,0			; LOCATION OF TEMP WORK BUF DURING INIT (512 BYTES)
#ELSE
HCB	.FILL	HCB_SIZ,0		; LOCATION OF TEMP COPY OF HCB DURING INIT (256 BYTES)
TAGBUF	.FILL	16,0			; DRIVER TAG FROM HBIOS (DIOTAG) DURING INIT
#ENDIF
;
#IF AUTOSUBMIT
;
; AUTOSUB CALLS THE BDOS, WHICH LOGS IN DRIVE A: (RESET) AND THE DEFAULT
; DRIVE (A: OR B:) AND BUILDS THEIR ALV/CSV.  THESE ARE THE FIRST TWO
; DRIVES ALLOCATED BY DSKBLD, AT THE BOTTOM OF THE BUFFER POOL.  AUTOSUB
; AND ITS DATA MUST BE ABOVE THEM, SO THEY ARE AT THE END OF THE INIT CODE.
;
AUTOSUB:
;
	; SETUP AUTO SUBMIT COMMAND (IF REQUIRED FILES EXIST)
	LD	A,(DEFDRIVE)		; GET DEFAULT DRIVE
	INC	A			; CONVERT FROM DRIVE NUM TO FCB DRIVE CODE
	LD	(FCB_SUB),A		; SET DRIVE OF SUBMIT.COM FCB
	LD	(FCB_PRO),A		; SET DRIVE OF PROFILE.SUB FCB
;
	LD	C,13			; RESET DISK SYSTEM
	CALL	BDOS			; DO IT
;
	LD	C,17			; BDOS FUNCTION: FIND FIRST
	LD	DE,FCB_SUB		; CHECK FOR SUBMIT.COM
	CALL	BDOS			; INVOKE BDOS TO LOOK FOR FILE
	INC	A			; CHECK FOR ERR, $FF --> $00
	RET	Z			; ERR, DO NOT ATTEMPT AUTO SUBMIT
;
	LD	C,17			; BDOS FUNCTION: FIND FIRST
	LD	DE,FCB_PRO		; CHECK FOR PROFILE.SUB
	CALL	BDOS			; INVOKE BDOS TO LOOK FOR FILE
	INC	A			; CHECK FOR ERR, $FF --> $00
	RET	Z			; ERR, DO NOT ATTEMPT AUTO SUBMIT
;
	LD	HL,CMD			; ADDRESS OF STARTUP COMMANDS
	LD	DE,CCP_LOC + 7		; START OF COMMAND BUFFER IN CCP
	LD	BC,CMDLEN		; LENGTH OF AUTOSTART COMMAND
	LDIR				; PATCH COMMAND LINE INTO CCP
	RET				; DONE
;
CMD	.DB	CMDLEN - 2
	.TEXT	"SUBMIT PROFILE"
	.DB	0
CMDLEN	.EQU	$ - CMD
;
FCB_SUB	.DB	'?'			; DRIVE CODE, SET BY AUTOSUB
	.DB	"SUBMIT  "		; FILE NAME, 8 CHARS
	.DB	"COM"			; FILE TYPE, 3 CHARS
	.FILL	36-($-FCB_SUB),0	; ZERO FILL REMAINDER OF FCB
;
FCB_PRO	.DB	'?'			; DRIVE CODE, SET BY AUTOSUB
	.DB	"PROFILE "		; FILE NAME, 8 CHARS
	.DB	"SUB"			; FILE TYPE, 3 CHARS
	.FILL	36-($-FCB_PRO),0	; ZERO FILL REMAINDER OF FCB
;
	; CHECK THAT AUTOSUB IS ABOVE THE ALV/CSV BUFFERS OF TWO DRIVES.  THE
	; LARGEST IS A MEMORY DISK OF 255 BANKS (ALV ONLY, SEE ALS_MDMAX).
#IF ((AUTOSUB - BUFPOOL) < (2 * ALS_MDMAX))
	.ECHO	"*** AUTOSUB MUST BE ABOVE THE FIRST TWO DRIVE BUFFERS ***\n"
	.DW	AUTOSUB_ERROR
#ENDIF
;
#ENDIF
;
;==================================================================================================
; END OF COLD BOOT INITIALIZATION
;==================================================================================================
;
SLACK	.EQU	(CBIOS_END - $)
	.ECHO	"INIT code slack space: "
	.ECHO	SLACK
	.ECHO	" bytes.\n"
;
	; THE COLD BOOT STACK (BOOTSTK) GROWS DOWN FROM CBIOS_END INTO THIS
	; SLACK SPACE, SO IT MUST NOT REACH THE INIT CODE BELOW.
#IF (SLACK < 128)
	.ECHO	"*** INIT CODE TOO LARGE, NO ROOM FOR COLD BOOT STACK ***\n"
	.DW	BOOTSTK_ERROR		; FORCE AN ASSEMBLY ERROR
#ENDIF
;
	.FILL	SLACK,$00
;
HEAPS	.EQU	(CBIOS_END - BUFPOOL)
	.ECHO	"HEAP space: "
	.ECHO	HEAPS
	.ECHO	" bytes.\n"
;
	.ECHO	"CBIOS total space used: "
	.ECHO	$ - CBIOS_LOC
	.ECHO	" bytes.\n"
;
	; PAD OUT AREA RESERVED FOR HBIOS PROXY
	.FILL	MEMTOP - $
;
	.END
