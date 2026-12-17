;===============================================================================
; TIMER - Display system timer value
; Version 1.4 25-September-2025
;===============================================================================
;
;	Author:  Wayne Warthen (wwarthen@gmail.com)
;	Updated: MartinR (September 2025) - A user of uppercase Z80 mnemonics
;_______________________________________________________________________________
;
; This source code would benefit from a complete resstructuring to aid clarity.
;_______________________________________________________________________________
;
; Usage:
;   TIMER [/C] [Z] [/?]
;     ex: TIMER		Display current timer value
;         TIMER /?	Display version and usage
;         TIMER /C	Display timer value continuously
;	  TIMER /Z	Set the system timer to zero
;
; Operation:
;   Reads and displays system timer value.
;
; This code will only execute on a Z80 CPU (or derivitive)
;
; This source code assembles with TASM V3.2 under Windows-11 using the
; following command line:
;	tasm -80 -g3 -l TIMER.ASM TIMER.COM
;	ie: Z80 CPU, output format 'binary' named .COM (rather than .OBJ)
;	and includes a symbol table as part of the listing file.
;_______________________________________________________________________________
;
; Change Log:
;   2018-01-14 [WBW] Initial release
;   2018-01-17 [WBW] Add HBIOS check
;   2019-11-08 [WBW] Add seconds support
;   2024-06-30 [MR ] Display values in decimal rather than hexadecimal
;   2024-07-24 [MR ] Also display value in Hours-Mins-Secs format
;   2025-09-25 [MR ] Add the option to set the system timer back to zero
;   2026-12-16 [WBW] Improve B2D routine
;_______________________________________________________________________________
;
; Includes binary-to-decimal subroutine by Alwin Henseler
; Located at: https://www.msx.org/forum/development/msx-development/32-bit-long-ascii
;_______________________________________________________________________________
;
; Includes division subroutines from: https://wikiti.brandonw.net/
;;_______________________________________________________________________________
;
#include "../../ver.inc"		; Used for building RomWBW
;#include "ver.inc"			; Used for testing purposes during code development
;
;===============================================================================
; Definitions
;===============================================================================
;
STKSIZ		.EQU	$60		; Working stack size (B2D recursion)
;
RESTART		.EQU	$0000		; CP/M restart vector
BDOS		.EQU	$0005		; BDOS invocation vector
;
IDENT		.EQU	$FFFC		; loc of RomWBW HBIOS ident ptr
;
BF_SYSVER	.EQU	$F1		; BIOS: VER function
BF_SYSGET	.EQU	$F8		; HBIOS: SYSGET function
BF_SYSSET	.EQU	$F9		; HBIOS: SYSSET function
BF_SYSGETTIMER	.EQU	$D0		; TIMER subfunction
BF_SYSSETTIMER	.EQU	$D0		; TIMER subfunction
BF_SYSGETSECS	.EQU	$D1		; SECONDS subfunction
BF_SYSSETSECS	.EQU	$D1		; SECONDS subfunction
;
;ASCII Control Characters
LF		.EQU 	$0A		; Line Feed
CR		.EQU 	$0D		; Carriage Return
;
;===============================================================================
; Code Section
;===============================================================================
;
	.ORG	$0100
;
	; setup stack (save old value)
	LD	(STKSAV),SP		; save stack
	LD	SP,STACK		; set new stack
;
	; initialization
	CALL	INIT			; initialize
	JR	NZ,EXIT			; abort if init fails
;
	; process
	CALL 	PROCESS			; do main processing
	JR	NZ,EXIT			; abort on error
;
EXIT:	; clean up and return to command processor
	CALL	CRLF			; formatting
	LD	SP,(STKSAV)		; restore stack
	;JP	RESTART			; return to CP/M via restart
	RET				; return to CP/M w/o restart
;
; Initialization
;
INIT:
	CALL	CRLF			; formatting
	LD	DE,MSGBAN		; point to version message part 1
	CALL	PRTSTR			; print it
;
	CALL	IDBIO			; identify active BIOS
	CP	1			; check for HBIOS
	JP	NZ,ERRBIO		; handle BIOS error
;
	LD	A,RMJ << 4 | RMN	; expected HBIOS ver
	CP	D			; compare with result above
	JP	NZ,ERRBIO		; handle BIOS error
;
INITX:
	; initialization complete
	XOR	A			; signal success
	RET				; return
;
; Process
;
PROCESS:
	; look for start of parms
	LD	HL,$81			; point to start of parm area (past len byte)
;
PROCESS00:
	CALL	NONBLANK		; skip to next non-blank char
	JP	Z,PROCESS0		; no more parms, go to display
;
	; check for option, introduced by a "/"
	CP	'/'			; start of options?
	JP	NZ,USAGE		; yes, handle option
	CALL	OPTION			; do option processing
	RET	NZ			; done if non-zero return
	JR	PROCESS00		; continue looking for options
;
PROCESS0:
;
	; Test of API function to set seconds value
	;LD	B,BF_SYSSET		; HBIOS SYSGET function
	;LD	C,BF_SYSSETSECS		; SECONDS subfunction
	;LD	DE,0			; set seconds value
	;LD	HL,1000			; ... to 1000
	;RST	08			; call HBIOS, DE:HL := seconds value
;
	; get and print seconds value
	CALL	CRLF2			; formatting
;
PROCESS1:
	LD	B,BF_SYSGET		; HBIOS SYSGET function
	LD	C,BF_SYSGETTIMER	; TIMER subfunction
	RST	08			; call HBIOS, DE:HL := timer value

	LD	A,(FIRST)
	OR	A
	LD	A,0
	LD	(FIRST),A
	JR	NZ,PROCESS1A

	; TEST FOR NEW VALUE
	LD	A,(LAST)		; last LSB value to A
	CP	L			; compare to current LSB
	JP	Z,PROCESS2		; if equal, bypass display

;*******************************************************************************
;*******************************************************************************

; Formatting code added/amended to print values in decimal and Hours-Mins-Secs
; MartinR June & July-2024

PROCESS1A:
; Save and print new value
	LD	A,L			; new LSB value to A
	LD	(LAST),A		; save as last value
	CALL	PRTCR			; back to start of line

	CALL	B2D32			; Convert DE:HL into ASCII; Start of ASCII buffer returned in HL
	EX	DE,HL
	CALL	PRTSTR			; Display the value

	LD	DE,STRTICK		; "Ticks" message
	CALL	PRTSTR			; Display it

; Get and print seconds value in decimal

	LD	B,BF_SYSGET		; HBIOS SYSGET function
	LD	C,BF_SYSGETSECS		; SECONDS subfunction
	RST	08			; Call HBIOS; DE:HL := seconds value; C := fractional part

	LD	(SEC_MS),DE		; Store the most significant part of the 'seconds' value
	LD	(SEC_LS),HL		; And the less significant......
	LD	A,C			; And also the fractional part
	SLA	A			; But double the 50Hz 'ticks' value to give 1/100ths of a second
	LD	(SEC_FR),A

	CALL	B2D32			; Convert DE:HL into ASCII; Start of ASCII buffer returned in HL
	EX	DE,HL
	CALL	PRTSTR			; Display the value

	CALL	PRTDOT			; Print a '.' seperator

	LD	A,(SEC_FR)		; Retrieve fractional part (1/100ths second)
	CALL	B2D8			; Convert into ASCII - up to 3 digits. Umber of digits returned C
	CALL	PRT_LEAD0		; Print a leading zero if there is exactly 1 character in the string
	EX	DE,HL			; Start of ASCII buffer returned in HL
	CALL	PRTSTR			; Display fractional part of the value

	LD	DE,STRSEC		; "Seconds" message
	CALL	PRTSTR			; Display it

; Now print the seconds value as HMS

	LD	BC,(SEC_MS)		; Retrive the 'seconds' value into AC:IX
	LD	A,B
	LD	IX,(SEC_LS)
	LD	DE,3600			; 3600 seconds in an hour
	CALL	DIV32BY16		; AC:IX divided by DE; Answer in AC:IX; Remainder in HL

	PUSH	HL			; Preserve the remainder on the stack

	LD	D,A			; Shuffle registers around ready for conversion to ASCII
	LD	A,C			; AC:IX into DE:HL
	LD	E,A
	PUSH	IX
	POP	HL

	CALL	B2D32			; Convert DE:HL into ASCII; Start of ASCII buffer returned in HL
	EX	DE,HL
	CALL	PRTSTR			; Display the hours value

	CALL	PRTCOLON		; Print a ':' seperator

	POP	HL			; Retrive the remainder (seconds)

	LD	C,60			; 60 seconds in a minute
	CALL	DIV_HL_C		; HL divided by C; Answer in HL; Remainder in A

	PUSH	AF			; Preserve the remainder (seconds) on the stack

	CALL	B2D16			; Convert HL into ASCII; Start of ASCII buffer returned in HL; Count in C
	CALL	PRT_LEAD0		; Print a leading zero if there is exactly 1 character in the string
	EX	DE,HL
	CALL	PRTSTR			; Display the minutes value

	CALL	PRTCOLON		; Print a ':' seperator

	POP	AF			; Retrive the remainder (seconds)

	CALL	B2D8			; Convert A into ASCII; Start of ASCII buffer returned in HL; Count in C
	CALL	PRT_LEAD0		; Print a leading zero if there is exactly 1 character in the string
	EX	DE,HL
	CALL	PRTSTR			; Display the seconds value

	CALL	PRTDOT			; Print a '.' seperator

	LD	A,(SEC_FR)		; Retrieve the fractional part (1/100ths) of the seconds
	CALL	B2D8			; Convert A into ASCII; Start of ASCII buffer returned in HL
	CALL	PRT_LEAD0		; Print a leading zero if there is exactly 1 character in the string
	EX	DE,HL
	CALL	PRTSTR			; Display the value

	LD	DE,STRHMS		; Print "HH:MM:SS" message
	CALL	PRTSTR

;*******************************************************************************
;*******************************************************************************

PROCESS2:
	LD	A,(CONT)		; continuous display?
	OR	A			; test for true/false
	JR	Z,PROCESS3		; if false, get out
;
	LD	C,6			; BDOS: direct console I/O
	LD	E,$FF			; input char
	CALL	BDOS			; call BDOS, A := char
	OR	A			; test for zero
	JP	Z,PROCESS1		; loop until char pressed
;
PROCESS3:
	XOR	A			; signal success
	RET
;
; Handle special options
;
OPTION:
	INC	HL			; next char
	LD	A,(HL)			; get it
	OR	A			; zero terminator?
	RET	Z			; done if so
	CP	' '			; blank?
	RET	Z			; done if so
	CP	'?'			; Is it a '?' for 'help' command?
	JP	Z,USAGE			; Yes, display usage
	CP	'C'			; Is it a 'C' for 'continuous' command?
	JP	Z,SETCONT		; Yes, set continuous display mode
	CP	'Z'			; Is it a 'Z' for 'zero timer' command?
	JR	Z,ZEROISE		; Set the timer to zero
	JP	ERRPRM			; anything else is an error
;
USAGE:
	JP	ERRUSE			; display usage and get out
;
SETCONT:
;
	OR	$FF			; Set A to true
	LD	(CONT),A		; and set CONT(inous) flag
	JR	OPTION			; Check for any more option letters.
;
ZEROISE:
;
	LD	DE,MSGZERO		; Confirm resetting system timer to zero
	CALL	PRTSTR	
;
	LD	B,BF_SYSSET		; HBIOS SYSSET function
	LD	C,BF_SYSSETSECS		; SETSECS subfunction
	LD	DE,$0000		; set seconds value
	LD	HL,$0000		; ... to zero
	RST	08			; Call HBIOS, DE:HL := seconds value
	JP	EXIT			; Done - so exit back to CCP
;
; Identify active BIOS.  RomWBW HBIOS=1, UNA UBIOS=2, else 0
;
IDBIO:
;
	; CHECK FOR UNA (UBIOS)
	LD	A,($FFFD)		; fixed location of UNA API vector
	CP	$C3			; jp instruction?
	JR	NZ,IDBIO1		; if not, not UNA
	LD	HL,($FFFE)		; get jp address
	LD	A,(HL)			; get byte at target address
	CP	$FD			; first byte of UNA push ix instruction
	JR	NZ,IDBIO1		; if not, not UNA
	INC	HL			; point to next byte
	LD	A,(HL)			; get next byte
	CP	$E5			; second byte of UNA push ix instruction
	JR	NZ,IDBIO1		; if not, not UNA, check others
;
	LD	BC,$04FA		; UNA: get BIOS date and version
	RST	08			; DE := ver, HL := date
;
	LD	A,2			; UNA BIOS id = 2
	RET				; and done
;
IDBIO1:
	; Check for RomWBW (HBIOS)
	LD	HL,(IDENT)		; HL := HBIOS ident location
	LD	A,'W'			; First byte of ident
	CP	(HL)			; Compare
	JR	NZ,IDBIO2		; Not HBIOS
	INC	HL				; Next byte of ident
	LD	A,~'W'			; Second byte of ident
	CP	(HL)			; Compare
	JR	NZ,IDBIO2		; Not HBIOS
;	
	LD	B,BF_SYSVER		; HBIOS: VER function
	LD	C,0			; required reserved value
	RST	08			; DE := version, L := platform id
;
	LD	A,1			; HBIOS BIOS id = 1
	RET				; and done
;
IDBIO2:
	; No idea what this is
	XOR	A			; Setup return value of 0
	RET				; and done
;
; Print character in A without destroying any registers
;
PRTCHR:
	PUSH	BC			; save registers
	PUSH	DE
	PUSH	HL
	LD	E,A			; character to print in E
	LD	C,$02			; BDOS function to output a character
	CALL	BDOS			; do it
	POP	HL			; restore registers
	POP	DE
	POP	BC
	RET
;
; Print a 0 if C=1
;
PRT_LEAD0:
	DEC	C			; Decrement C, and a value of 1 becomee zero
	RET	NZ			; If C wasn't 1, then no leading space required
	LD	A,'0'			; Print the leading zero
	JR	Z,PRTCHR
;
PRTDOT:
;
	; shortcut to print a dot preserving all regs
	PUSH	AF			; save af
	LD	A,'.'			; load dot char
	CALL	PRTCHR			; print it
	POP	AF			; restore af
	RET				; done
;
PRTCOLON:
;
	; shortcut to print a colon preserving all regs
	PUSH	AF			; save af
	LD	A,':'			; load colon char
	CALL	PRTCHR			; print it
	POP	AF			; restore af
	RET				; done
;
PRTCR:
;
	; shortcut to print a CR preserving all regs
	PUSH	AF			; save af
	LD	A,13			; load CR value
	CALL	PRTCHR			; print it
	POP	AF			; restore af
	RET				; done
;
; Print a zero terminated string at (DE) without destroying any registers
;
PRTSTR:
	PUSH	DE
;
PRTSTR1:
	LD	A,(DE)			; get next char
	OR	A
	JR	Z,PRTSTR2
	CALL	PRTCHR
	INC	DE
	JR	PRTSTR1
;
PRTSTR2:
	POP	DE			; restore registers
	RET
;
; Print the value in A in hex without destroying any registers
;
PRTHEX:
	PUSH	AF			; save AF
	PUSH	DE			; save DE
	CALL	HEXASCII		; convert value in A to hex chars in DE
	LD	A,D			; get the high order hex char
	CALL	PRTCHR			; print it
	LD	A,E			; get the low order hex char
	CALL	PRTCHR			; print it
	POP	DE			; restore DE
	POP	AF			; restore AF
	RET				; done
;
; print the hex word value in bc
;
PRTHEXWORD:
	PUSH	AF
	LD	A,B
	CALL	PRTHEX
	LD	A,C
	CALL	PRTHEX
	POP	AF
	RET
;
; print the hex dword value in de:hl
;
PRTHEX32:
	PUSH	BC
	PUSH	DE
	POP	BC
	CALL	PRTHEXWORD
	PUSH	HL
	POP	BC
	CALL	PRTHEXWORD
	POP	BC
	RET
;
; Convert binary value in A to ascii hex characters in DE
;
HEXASCII:
	LD	D,A			; save A in D
	CALL	HEXCONV			; convert low nibble of A to hex
	LD	E,A			; save it in E
	LD	A,D			; get original value back
	RLCA				; rotate high order nibble to low bits
	RLCA
	RLCA
	RLCA
	CALL	HEXCONV			; convert nibble
	LD	D,A			; save it in D
	RET				; done
;
; Convert low nibble of A to ascii hex
;
HEXCONV:
	AND	$0F			; low nibble only
	ADD	A,$90
	DAA
	ADC	A,$40
	DAA
	RET
;
; Start a new line
;
CRLF2:
	CALL	CRLF			; two of them
CRLF:
	PUSH	AF			; preserve AF
	LD	A,CR
	CALL	PRTCHR			; print CR
	LD	A,LF
	CALL	PRTCHR			; print LF
	POP	AF			; restore AF
	RET
;
; Get the next non-blank character from (HL).
;
NONBLANK:
	LD	A,(HL)			; load next character
	OR	A			; string ends with a null
	RET	Z			; if null, return pointing to null
	CP	' '			; check for blank
	RET	NZ			; return if not blank
	INC	HL			; if blank, increment character pointer
	JR	NONBLANK		; and loop
;
; Convert character in A to uppercase
;
UCASE:
	CP	'a'			; if below 'a'
	RET	C			; ... do nothing and return
	CP	'z' + 1			; if above 'z'
	RET	NC			; ... do nothing and return
	RES	5,A			; clear bit 5 to make lower case -> upper case
	RET				; and return
;
; Add the value in A to HL (HL := HL + A)
;
ADDHL:
	ADD	A,L			; A := A + L
	LD	L,A			; Put result back in L
	RET	NC			; if no carry, we are done
	INC	H			; if carry, increment H
	RET				; and return
;
; Jump indirect to address in HL
;
JPHL:
	JP	(HL)
;
; Errors
;
ERRUSE:	; command usage error (syntax)
	LD	DE,MSGUSE
	JR	ERR
;
ERRPRM:	; command parameter error (syntax)
	LD	DE,MSGPRM
	JR	ERR
;
ERRBIO:	; invalid BIOS or version
	LD	DE,MSGBIO
	JR	ERR
;
ERR:	; print error string and return error signal
	CALL	CRLF2			; print newline
;
ERR1:	; without the leading crlf
	CALL	PRTSTR			; print error string
;
ERR2:	; without the string
;	CALL	CRLF			; print newline
	OR	$FF			; signal error
	RET				; done
;
;
;===============================================================================
; Subroutine to print decimal numbers
;===============================================================================
;
; Convert A (B2D8), HL (B2D16) or DE:HL (B2D32) to a null terminated
; decimal string with no leading zeroes in B2DBUF.
; On exit HL points to the first digit, C = number of digits.
; Changes: AF,BC,DE,HL
;
B2D8:	LD	L,A			; HL := A
	LD	H,0
B2D16:	LD	DE,0			; DE:HL := HL
B2D32:	CALL	B2D1			; convert, HL := end of digits
	LD	(HL),0			; terminate string
	LD	HL,B2DBUF		; return start of string
	RET
;
; Divide DE:HL by 10 and store the remainder as the last digit, after
; first calling itself to store the quotient if it is not zero.  Uses
; up to 4 bytes of stack per digit (40 bytes for 10 digits).
; On exit HL = next buffer position, C = number of digits stored.
;
B2D1:	; DE:HL := DE:HL / 10, A := remainder
	LD	B,32			; 32 bits
	XOR	A			; remainder := 0
B2D2:	ADD	HL,HL			; shift DE:HL left
	RL	E			; ...
	RL	D			; ... high bit into carry
	RLA				; ... and into remainder
	CP	10			; remainder >= 10?
	JR	C,B2D3			; if not, quotient bit is 0
	SUB	10			; else subtract 10
	INC	L			; ... and set quotient bit
B2D3:	DJNZ	B2D2			; loop for all bits
	PUSH	AF			; save this digit
	LD	A,H			; quotient zero?
	OR	L
	OR	D
	OR	E
	JR	Z,B2D4			; if so, this is the first digit
	CALL	B2D1			; else store higher digits first
	JR	B2D5			; HL := next buffer position
B2D4:	LD	HL,B2DBUF		; first digit goes at start of buffer
	LD	C,0			; digit count := 0
B2D5:	POP	AF			; recover digit
	ADD	A,'0'			; make it ASCII
	LD	(HL),A			; store it
	INC	HL			; bump buffer position
	INC	C			; count it
	RET
;
B2DBUF:	.FILL	11			; 10 decimal digits + terminating null

;*******************************************************************************

; The following routine divides AC:IX by DE and places the quotient
; in AC:IX and the remainder in HL

; https://wikiti.brandonw.net/

; IN:	ACIX=dividend, DE=divisor
; OUT:	ACIX=quotient, DE=divisor, HL=remainder, B=0

DIV32BY16:
	LD	HL,0
	LD	B,32
DIV32BY16_LOOP:
	ADD	IX,IX
	RL	C
	RLA
	ADC	HL,HL
	JR	C,DIV32BY16_OVERFLOW
	SBC	HL,DE
	JR	NC,DIV32BY16_SETBIT
	ADD	HL,DE
	DJNZ	DIV32BY16_LOOP
	RET
DIV32BY16_OVERFLOW:
	OR	A
	SBC	HL,DE
DIV32BY16_SETBIT:
	INC	IX
	DJNZ	DIV32BY16_LOOP
	RET

;*******************************************************************************

; The following routine divides HL by C and places the quotient in HL
; and the remainder in A

; https://wikiti.brandonw.net/

DIV_HL_C:
	XOR	A
	LD	B, 16

LOOPDIV1:
	ADD	HL, HL
	RLA
	JR	C, $+5
	CP	C
	JR	C, $+4

	SUB	C
	INC	L

	DJNZ	LOOPDIV1

	RET

;===============================================================================
; Messages Section
;===============================================================================

MSGBAN	.DB	"TIMER v1.5, 16-Dec-2026",CR,LF
	.DB	"Copyright (C) 2026, Wayne Warthen, GNU GPL v3",CR,LF
	.DB	"Updated by MartinR 2024 & 2025",CR,LF,0
MSGUSE	.DB	"Usage: TIMER [/C] [Z] [/?]",CR,LF
	.DB	"  ex. TIMER           Display current timer value",CR,LF
	.DB	"      TIMER /?        Display version and usage",CR,LF
	.DB	"      TIMER /C        Display timer value continuously",CR,LF
	.DB	"      TIMER /Z        Set the timer to zero",0
MSGPRM	.DB	"Parameter error (TIMER /? for usage)",0
MSGZERO	.DB	"Setting system timer to zero",0
MSGBIO	.DB	"Incompatible BIOS or version, "
	.DB	"HBIOS v", '0' + rmj, ".", '0' + rmn, " required",0
STRTICK	.DB	" Ticks   ",0
STRSEC	.DB	" Seconds   ",0
STRHMS	.DB	" HH:MM:SS",0

;===============================================================================
; Storage Section
;===============================================================================

SEC_MS	.DW	0			; Storage space to preserve the seconds value as
SEC_LS	.DW	0			; most and less significant parts
SEC_FR	.DB	0			; And the fractional part (1/100s of a second)

LAST	.DB	0			; last LSB of timer value
CONT	.DB	0			; non-zero indicates continuous display
FIRST	.DB	$FF			; first pass flag (true at start)

STKSAV	.DW	0			; stack pointer saved at start
	.FILL STKSIZ,0			; stack
STACK	.EQU $				; new stack top

	.END
