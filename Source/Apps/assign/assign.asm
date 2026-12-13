;===============================================================================
; ASSIGN - Display and/or modify drive letter assignments
;
;===============================================================================
;
;	Author:  Wayne Warthen (wwarthen@gmail.com)
;_______________________________________________________________________________
;
; Usage: ASSIGN D:[=[{D:|<device>[<unitnum>]:[<slicenum>]|<unit>.<slice>]}][,...]
;   ex. ASSIGN           (display all active assignments)
;       ASSIGN /?        (display version and usage)
;       ASSIGN /L        (display all known devices)
;       ASSIGN /B=<OPTS> (perform assignment based on options)
;       ASSIGN C:        (display assignment for C:)
;       ASSIGN C:=D:     (swaps C: and D:)
;       ASSIGN C:=FD0:   (assign C: to floppy unit 0)
;       ASSIGN C:=IDE0:1 (assign C: to IDE unit 0, slice 1)
;       ASSIGN C:=3.1    (assign C: to HBIOS disk unit 3, slice 1)
;       ASSIGN C:=       (unassign C:)
;_______________________________________________________________________________
;
; Change Log:
;   2016-03-21 [WBW] Updated for HBIOS 2.8
;   2016-04-08 [WBW] Determine key memory addresses dynamically
;   2019-08-07 [WBW] Fixed DPB selection error
;   2019-11-17 [WBW] Added preliminary CP/M 3 support
;   2019-12-24 [WBW] Fixed location of BIOS save area
;   2020-04-29 [WBW] Updated for larger DPH (16 -> 20 bytes)
;   2020-05-06 [WBW] Add patch level to version compare
;   2020-05-10 [WBW] Set media change flag in XDPH for CP/M 3
;   2020-05-12 [WBW] Back out media change flag
;   2021-12-06 [WBW] Fix inverted ROM/RAM DPB mapping in buffer alloc
;   2022-02-28 [WBW] Use HBIOS to swap banks under CP/M 3
;                    Use CPM3 BDOS direct BIOS call to get DRVTBL adr
;   2023-06-19 [WBW] Update for revised DIODEVICE API
;   2023-09-19 [WBW] Added CHUSB & CHSD device support
;   2023-10-13 [WBW] Fixed DPH creation to select correct DPB
;   2024-12-17 [MAP] Added new /B=opt feaure to assign drives
;   2024-12-21 [MAP] Added CBIOS heap estimation to /B to prevent
;                    overflow when the drives are finally added
;   2025-07-19 [D?N] Support for native USB drivers
;   2025-08-09 [WBW] Support for ESPSD driver
;   2025-11-10 [WBW] Support for SCSI driver
;   2026-09-15 [WBW] Support <unit>.<slice> specification
;   2026-09-24 [WBW] Include <unit>.<slice> specification in assignment list
;   2026-09-27 [WBW] Handle numerics in device names
;                    Improve formatting of assigned output
;   2026-09-28 [WBW] Add column header for full assignment listing
;   2026-12-04 [WBW] Support for BPBIOS
;   2026-12-07 [WBW] Use new drive map rebuild routines in OS
;                    Device names from HBIOS DIOTAG
;                    Improved buffer requirement calc and print
;                    Handle edge cases in /B
;   2026-12-11 [WBW] <unit> without .<slice> assigns slice 0 (it unassigned
;                    the drive)
;
;===============================================================================
; Definitions
;===============================================================================
;
stksiz	.equ	$40		; Working stack size
;
ndrvs	.equ	16		; number of drive letters (A: - P:)
;
restart	.equ	$0000		; CP/M restart vector
bdos	.equ	$0005		; BDOS invocation vector
bnksel	.equ	$FFF3		; HBIOS bank select vector
;
stamp	.equ	$40		; loc of RomWBW CBIOS/BPBIOS zero page stamp
;
cr	.equ	13		; carriage return char
lf	.equ	10		; line feed char
;
#include "../../ver.inc"
#include "../../HBIOS/hbios.inc"
;
;===============================================================================
; Code Section
;===============================================================================
;
; This application runs in high (common) memory because at some points
; it must select OS banks into low memory to get or manipulate OS
; disk structures.
;
	.org	$100
;
	; relocate to high memory
	ld	hl,image
	ld	de,$8000
	ld	bc,modsize
	ldir
	jp	start
;
image	.equ	$
;
	.org	$8000
;
start:
	; setup stack (save old value)
	ld	(stksav),sp	; save stack
	ld	sp,stack	; set new stack
;
	; initialization
	call	init		; initialize
	jr	nz,exit		; abort if init fails
;
	; do the real work
	call	process		; parse and process command line
	jr	nz,exit		; done if error or no action
;
	; perform table integrity check
	call	valid
	jr	nz,exit
;
	; install the new drive map if changes were made
	ld	a,(modcnt)	; get the mod count
	or	a		; set flags
	call	nz,install	; install new drive map
;
exit:	; clean up and return to command processor
	call	crlf		; formatting
	ld	sp,(stksav)	; restore stack
	jp	restart		; return to CP/M via restart
	ret			; return to CP/M w/o restart
;
; Initialization
;
init:
;
	; locate start of cbios (function jump table)
	ld	hl,(restart+1)	; load address of CP/M restart vector
	ld	de,-3		; adjustment for start of table
	add	hl,de		; HL now has start of table
	ld	(bioloc),hl	; save it
;
	; get CP/M version and save it
	ld	c,$0C		; function number
	call	bdos		; do it, HL := version
	ld	(cpmver),hl	; save it
;
	; check for valid stamp
	; CPM2/3: 'W', ~'W', BPBIOS: 'B',~'B'
	ld	hl,stamp	; HL := adr or RomWBW zero page stamp
	ld	a,(hl)		; get first byte of RomWBW marker
	cp	'W'		; match?
	jr	nz,init1	; if not, look for BPBIOS stamp
	inc	hl		; next byte (marker byte 2)
	ld	a,(hl)		; load it
	cp	~'W'		; match?
	jp	nz,errinv	; abort with invalid config block
	jr	init2		; good to go
;
init1:
	; check for BPBIOS stamp
	cp	'B'		; match?
	jp	nz,errinv	; abort with invalid config block
	inc	hl		; next byte (marker byte 2)
	ld	a,(hl)		; load it
	cp	~'B'		; match?
	jp	nz,errinv	; abort with invalid config block
	ld	a,$FF		; set BPBIOS
	ld	(bpmod),a	; ... mode flag
	jr	init2		; good to go
;
init2:
	; ensure we have expected OS version
	inc	hl		; next byte (major/minor version)
	call	chkver		; check version, bump past it, HL incremented
	ret	nz		; abort with invalid os version
;
	; verify and grab a local copy of the CBIOS/BPBIOS extension block
	ld	a,(hl)		; dereference HL
	inc	hl		;   ... to point to
	ld	h,(hl)		;   ... CBIOS/BPBIOS extension
	ld	l,a		;   ... block
	call	bpxget		; copy and check it
	ret	nz		; abort on error
;
	; branch to OS-specific initialization
	ld	a,(stamp)	; get first byte of stamp
	cp	'B'		; BPBIOS?
	jr	z,initbp	; if so, do BPBIOS init
	ld	a,(cpmver)	; low byte of cpm version
	cp	$30		; CP/M 3.0?
	jp	nc,initcpm3	; handle CP/M 3.0 or greater
	; fall-thru to CP/M 2 init
;
; CP/M 2.2 (CBIOS) initialization
;
initcpm2:
;
; The CP/M 2.2 drive table is in common memory 
;
	call	getmap		; do it
;
	; check for UNA (UBIOS)
	ld	a,($FFFD)	; fixed location of UNA API vector
	cp	$C3		; jp instruction?
	jr	nz,initcpm2_z	; if not, not UNA
	ld	hl,($FFFE)	; get jp address
	ld	a,(hl)		; get byte at target address
	cp	$FD		; first byte of UNA push ix instruction
	jr	nz,initcpm2_z	; if not, not UNA
	inc	hl		; point to next byte
	ld	a,(hl)		; get next byte
	cp	$E5		; second byte of UNA push ix instruction
	jr	nz,initcpm2_z	; if not, not UNA
	ld	a,$FF		; set UNA
	ld	(unamod),a	; ... mode flag
;
initcpm2_z:
	xor	a		; signal success
	ret			; return
;
; CP/M 3 initialization
;
initcpm3:
;
; The CP/M 3 drvtbl is in common memory, but the XDPHs are not.
; So, here we temporarily swap the bank to the CP/M 3 system
; bank.  We cannot use the CP/M Direct BIOS call because it
; explicitly blocks use of SELMEM, so we are forced to use
; HBIOS call.  The CP/M 3 system bank is always the HBIOS
; user bank.
;
	; switch to sysbnk
	ld	a,($FFE0)	; get current bank
	push	af		; save it
	ld	bc,BC_SYSGET_BNKINFO ; HBIOS Get Bank Info
	rst	08		; call HBIOS, E=User Bank
	ld	a,e		; put in A
	call	bnksel		; switch to CPM3 system bank
	call	getmap		; build working drive map from XDPHs
	pop	af		; recover prev bank
	call	bnksel		; ... and select it
	xor	a		; signal success
	ret			; return
;
; BPBIOS initialization
;
; BPBIOS (running ZSDOS, so it reports CP/M 2.2) places a stamp in
; page zero like CBIOS, but with a marker of 'B',~'B'.  The stamp
; points to the BPBIOS extension block which describes the XDPHs.
; Everything is in common memory.
;
initbp:
	call	getmap		; build working drive map from XDPHs
	xor	a		; signal success
	ret			; return
;
; Copy the extension block (BPBIOS BPX, or CBX for CBIOS and CP/M 3)
; at HL to bpxdat and check it.  All of them have the same layout.
; Returns NZ on error (reported).
;
bpxget:
	ld	a,(hl)		; get block version
	cp	2		; expected version?
	jp	nz,errver	; abort with invalid os version
	inc	hl		; bump past version
	ld	de,bpxdat	; local copy of extension block
	ld	bc,bpxsiz	; size of extension block data
	ldir			; copy it
	ld	a,(bpndrv)	; number of XDPHs
	cp	ndrvs		; must be 16
	jp	nz,errver	; abort with invalid os version
	xor	a		; signal success
	ret
;
; Build the working drive map from the DPH table and XDPHs described
; by bpxdat.  Under CP/M 3, the system bank must be selected by the caller.
;
getmap:
	ld	hl,(bpdtbl)	; DPH pointer table
	ld	de,mapwrk	; working drive map
	ld	b,ndrvs		; 16 drives
getmap1:
	push	bc		; save loop control
	ld	c,(hl)		; BC := DPH
	inc	hl		; ...
	ld	b,(hl)		; ...
	inc	hl		; bump to next DPH table entry
	push	hl		; save it
	ld	a,b		; check for
	or	c		; ... zero
	jr	z,getmap2	; if zero, drive not assigned
	ld	a,(bpunit)	; offset of unit in XDPH
	call	bpfld		; HL := adr of unit
	ld	a,(hl)		; get unit
	ld	(de),a		; save to drive map
	inc	de		; bump to slice
	ld	a,(bpslic)	; offset of slice in XDPH
	call	bpfld		; HL := adr of slice
	ld	a,(hl)		; get slice
	ld	(de),a		; save to drive map
	dec	de		; back to start of entry
getmap2:
	ld	a,4		; size of drive map entry
	ex	de,hl		; bump DE
	call	addhl		; ... to next
	ex	de,hl		; ... drive map entry
	pop	hl		; recover DPH table pointer
	pop	bc		; recover loop control
	djnz	getmap1		; loop as needed
	ret
;
; Compute address of an XDPH field
; BC = DPH address, A = signed offset from DPH
; Returns HL = BC + A
;
bpfld:
	ld	l,a		; offset to L
	add	a,a		; sign bit to CF
	sbc	a,a		; A := $00 or $FF
	ld	h,a		; sign extend into H
	add	hl,bc		; add DPH address
	ret
;
; Check the RomWBW version bytes in the page zero stamp
; HL = address of version bytes
; Returns HL bumped past version bytes, NZ on error (reported)
;
chkver:
	ld	a,(hl)		; load it
	cp	RMJ << 4 | RMN	; match?
	jp	nz,errver	; abort with invalid os version
	inc	hl		; next byte (update/patch)
	ld	a,(hl)		; load it
	and	$F0		; eliminate patch num
	cp	RUP << 4	; match?
	jp	nz,errver	; abort with invalid os version
	inc	hl		; bump past version info
	xor	a		; signal success
	ret
;
; Process command line
;
process:
;
	; look for start of parms
	ld	hl,$81		; point to start of parm area (past len byte)
	call	nonblank	; skip to next non-blank char
	jp	z,showall	; no parms, show all active assignments
;
	; check for special option, introduced by a "/"
	cp	'/'		; start of usage request?
	jp	z,option	; yes, handle option
;
process0:
;
	sub	'A'		; make it binary
	ld	(dstdrv),a	; save it as destination drive
	inc	hl		; next char
	ld	a,(hl)		; get it
	cp	':'		; is it ':' as expected?
	jp	nz,errprm	; error if not
	inc	hl		; skip ':'
	call	nonblank	; skip possible blanks
	cp	'='		; proper delimiter?
	jr	z,process1	; yes, continue

	ld	de,drvshow	; show the drive
	ld	a,(dstdrv)	; load the drive
	jr	process4	; do it
;
process1:	; handle other side of '='
;
	inc	hl		; skip '='
	call	nonblank	; skip blanks as needed
;
	; if there is nothing after the '=', then this is
	; a delete operation
	ld	de,drvdel	; assume a drive delete
	jp	z,process4	; continue to processing
	cp	','		; comma?
	jp	z,process4	; continue to processing

	; if the next char is numeric, this is a <unit>.<slice>
	; style assignment
	call	isnum		; is this a number
	jr	z,process3	; if so, handle it
;
	; we now want all chars up to the a ':' which will be either
	; a device name or a drive letter
	ld	de,namestr	; use namestr as buffer
	call	getan		; gobble alphanumerics into namestr
	cp	':'		; check for mandatory trailing colon
	jp	nz,errprm	; handle unexpected character
	inc	hl		; bump past ':'
	dec	b		; decrement num chars parsed
	jr	nz,process2	; more than 1 char, handle as device name
;
	; handle as drive swap
	ld	a,(namestr)	; get the drive letter
	sub	'A'		; make it binary
	ld	(srcdrv),a	; assume it is a src drv and save it
	ld	de,drvswap	; put routine to call in DE
	jr	process4	; and continue
;
process2:	; handle a <devicename>:<slice> assignment
	push	hl		; save working string pointer
	call	findunit	; match namestr to hbios units (sets unit)
	pop	hl		; recover working string pointer
	jp	nz,errdev	; handle invalid device
	call	getnum		; get number from buffer
	jp	c,errnum	; abort on overflow
	ld	(slice),a	; save it as slice num
	ld	de,drvmap	; setup routine to do assignment
	jr	process4	; and continue
;
process3:	; handle <unit>.<slice> assignment
	xor	a		; zero accum
	ld	(slice),a	; set default slice to zero
	call	getnum		; get number from buffer (unit)
	jp	c,errnum	; abort on overflow
	ld	(unit),a	; save as disk unit num
	ld	de,drvmap	; setup routine to do assignment
	ld	a,(hl)		; get current character
	cp	'.'		; check for separator
	jr	nz,process4	; handle unit only spec (slice 0)
	inc	hl		; skip past '.'
	call	getnum		; get number from buffer (slice)
	jp	c,errnum	; abort on overflow
	ld	(slice),a	; save as slice number
	jr	process4	; and continue
;
process4:	; check for terminating null or comma
;
	call	nonblank	; skip possible blanks
	jr	z,process5	; null terminator OK
	cp	','		; check for comma
	jr	z,process5	; also OK
	jp	errprm		; otherwise parm error
;
process5:	; do the processing
;
	ex	de,hl		; move routine to call to HL
	push	de		; save command string pointer
	call	jphl		; do the work
	pop	hl		; recover command string pointer
	ret	nz		; abort on error
	ld	a,(hl)		; get the current cmd string char
	or	a		; set flags
	ret	z		; if null, we are done
	inc	hl		; otherwise, skip comma
	call	nonblank	; and possible blanks after comma
	ret	z		; get out if nothing more
	jp	process0	; we have more work, loop
;
; Find the HBIOS disk unit number from device name
; Enter with device name in namestr (e.g., "IDE3") w/o term colon
; Returns matching HBIOS disk unit number in A or 0xFF if no match
;
findunit:
	ld	de,namestr
	ld	bc,BC_SYSGET_DIOCNT ; hbios func: sysget subfunc: diocnt
	rst	08		; call hbios, E := device count
	ld	b,e		; use device count for loop count
	ld	c,0		; use C for device index
findunit1:
	; build device name (tag and device number) in tmpstr
	push	bc		; preserve loop control
	ld	a,c		; unit to a
	call	gettag		; de := device tag
	ex	de,hl		; hl := device tag
	ld	de,tmpstr	; destination is tmpstr
	call	strcpy		; copy to tmpstr, de := end of string
	pop	bc		; recover unit in c
	push	bc		; ... and save again
	push	de		; save end of string
	ld	b,BF_DIODEVICE	; hbios func: report device info
	rst	08		; call hbios, e := device number
	pop	iy		; iy := end of string
	ld	h,0		; msb always 0
	ld	l,e		; device number to l
	call	bindec		; convert to decimal, store at IY
	xor	a		; null
	ld	(iy),a		; terminate string
;
	; Compare to requested device name
	ld	hl,namestr	; Compare namestr
	ld	de,tmpstr	; ... to tmpstr
	call	strcmp		; ... using strcmp
	pop	bc		; recover loop control
	jr	z,findunit2	; if matched, all done
	inc	c		; next HBIOS disk unit
	djnz	findunit1	; loop through all disk units
	or	$ff		; no more, signal error
	ret			; done
;
findunit2:
	ld	a,c		; unit to A
	ld	(unit),a	; save in unit var
	xor	a		; signal success
	ret			; done
;
; Handle special options
;
option:
;
	inc	hl		; next char
	ld	a,(hl)		; get it
	cp	'?'		; is it a '?' as expected?
	jp	z,usage		; yes, display usage
	cp	'B'		; assign Boot Hard Drive Slices
	jp	z,bootdr	; yes, assign boot drive slices
	cp	'L'		; is it a 'L', display device list?
	jp	z,devlist	; yes, display device list
	jp	errprm		; anything else is an error
;
usage:
;
	call	crlf		; formatting
	ld	de,msgban1	; point to version message part 1
	call	prtstr		; print it
	ld	de,msgbp	; assume BPBIOS
	ld	a,(bpmod)	; get BPBIOS mode flag
	or	a		; set flags
	jr	nz,usage1	; if BPBIOS, jump ahead
	ld	de,msg22	; assume CP/M 2.2
	ld	a,(cpmver)	; low byte of ver
	cp	$30		; CP/M 3.0?
	jp	c,usage1	; if not, jump ahead
	ld	de,msg3		; CP/M 3
usage1:
	call	prtstr
	ld	de,msbban2	; next portion of banner
	call	prtstr
	ld	a,(unamod)	; get UNA flag
	or	a		; set flags
	ld	de,msghb	; point to HBIOS mode message
	call	z,prtstr	; if not UNA, say so
	ld	de,msgub	; point to UBIOS mode message
	call	nz,prtstr	; if UNA, say so
	call	crlf		; formatting
	ld	de,msgban3	; point to version message part 2
	call	prtstr		; print it
	call	crlf2		; blank line
	ld	de,msguse	; point to usage message
	call	prtstr		; print it
	or	$FF		; signal no action performed
	ret			; and return
;
devlist:
;
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	jr	nz,devlstu	; do UNA mode dev list
;
	ld	de,msglst	; header
	call	prtstr		; print it
;
	ld	bc,BC_SYSGET_DIOCNT ; hbios func: sysget subfunc: diocnt
	rst	08		; call hbios, E := device count
	ld	b,e		; use device count for loop count
	ld	c,0		; use C for device index
devlist1:
	call	crlf		; formatting
	ld	de,indent	; indent
	call	prtstr		; ... to look nice
	push	bc		; preserve loop control
	ld	de,msgdisk	; prefix
	call	prtstr		; print it
	ld	a,c		; device to A
	call	prtdecb		; print disk unit number
	ld	b,15		; pad to col 15
	call	pad		; do it
	ld	a,c		; device to A
	call	prtdev		; print device mnemonic
	ld	a,':'		; colon for device/unit format
	call	prtchr		; print it
	pop	bc		; restore loop control
	inc	c		; next device index
	djnz	devlist1	; loop as needed
	or	$FF		; signal no action taken
	ret			; done
;
devlstu:
	; UNA mode device list
	ld	b,0		; use unit 0 to get count
	ld	c,$48		; una func: get disk type
	ld	l,0		; preset unit count to zero
	rst	08		; call una, b is assumed to be untouched!!!
	ld	a,l		; unit count to a
	or	a		; set flags
	ret	z		; no units, return
	ld	b,l		; unit count to b
	ld	c,0		; init unit index
devlstu1:
	call	crlf		; formatting
	ld	de,indent	; indent
	call	prtstr		; ... to look nice
	push	bc		; save loop control vars
	ld	a,c		; put unit num in A
	call	prtdev		; print device mnemonic and unit num
	ld	a,':'		; colon delimiter
	call	prtchr		; print it
	pop	bc		; restore loop control
	inc	c		; next drive
	djnz	devlstu1	; loop as needed
	ret			; return
;
; -------------------------------------------------
; /B=XXX - Bootup drive Assignment
;
; Variable used across the entire bootdr: function
; - (mapwrk) working table of assignments
; - (mapadr) pointer to next drive assignment in mapwrk
; - (dstdrv) Drive letter of next assigment 0-15
; - (tmpstr) List of Option letters being processed
;
bootdr:
	; command line processing mapping options into (tmpstr)
	inc	hl		; next char after the /B expect a delimeter
	call	nonblank	; skip ws
	cp	'='
	inc	hl
	call	nonblank	; skip ws
	ld	de,tmpstr	; location to save chars
	call	getalpha	; options string into (tmpstr)
;
	; defaulting loop for normal disk boot starting at A:
	ld	hl,mapwrk	; DE := working drive map
	ld	(mapadr),hl	; save pointer o next drive maping
	xor	a		; next dest drive letter start at A:
	ld	(dstdrv),a
bootdr1:
	; H, S and L stop quietly when out of disk buffer space, so the flag
	; is cleared for each option
	xor	a		; not out of
	ld	(bootovf),a	; ... disk buffer space (yet)
	; process next letter in the cmd line options
	ld	a,(tmpstr)	; next letter
	res	5,a		; FORCE UPPERCASE (IMPERFECTLY)
	; Case Statement
	ld	hl,bootdr2	; return address for below JP
	push	hl		; when RET from below JP, return
	cp	'A'
	jp	z,bootdra	; RAM
	cp	'B'
	jp	z,bootdrb	; BOOT
	cp	'F'
	jp	z,bootdrf	; FLOPPY
	cp	'H'
	jp	z,bootdrh	; HARD DRIVES (improved)
	cp	'L'
	jp	z,bootdrl	; HARD DRIVES (legacy)
	cp	'O'
	jp	z,bootdro	; ROM
	cp	'P'
	jp	z,bootdrp	; PRESERVE/KEEP (SKIP)
	cp	'S'
	jp	z,bootdrs	; SLICES (OFF BOOT DRIVE)
	cp	'X'
	jp	z,bootdrx	; UNASSIGN
	cp	'Z'
	jp	z,bootdrz	; UNASSIGN ALL REMAINING
	; no valid option was found just ignore and continue
	; potentially signal an error
	pop	hl		; remove the return address, since no match
	or	a		; clear carry (left by cp), continue
bootdr2:
	; carry means the option could not assign a drive.  if out of disk
	; buffer space, report it and abort.  if out of drive letters, stop
	; and keep the drives assigned so far.
	jr	nc,bootdr2a	; continue if the option completed
	ld	a,(bootovf)	; out of disk buffer space?
	or	a		; set flags
	jp	nz,errbuf	; if so, report it and abort
	jr	bootdr3		; else out of drive letters, done
bootdr2a:
	; bump to next letter in tmp str, by shifing string left in buffer
	ld	hl,tmpstr+1	; copy from +1 in buffer
	ld	a,(hl)		; copy next char for Z check
	ld	de,tmpstr	; copy down to +0 in buffer
	ld	bc,16		; buffer is 16 bytes
	ldir
	or	a		; set flags based on next char
	jr	nz,bootdr1	; loop if character found
bootdr3:
	; if there are additional drives mapped beyond the ones that
	; /B touched, they can cause unintuitive issues like errors
	; due to multiple drives mapped to one unit/slice.
	; to avoid this, unassign the drive letters /B did not reach
	; (implied Z).
	jr	bootdrz
;
; -------------------------------------------------
; /B=XXX AGORITHMS START HERE
;
; PRESERVE, SKIP 1, JUST LOOP
bootdrp:
	call	bootinc		; Skip to next drive letter
	ret			; Finished
;
; EXCLUDE / UNASSIGNED / GAP
bootdrx:
	ld	a,$FF		; $FF (unit) signal a drive not assigned
	ld	(unit),a	; set unit
	xor	a		; slice 0
	ld	(slice),a	; save as slice to assign.
	call	bootadd 	; assign the slice
	ret			; Finished, returning error
;
; EXCLUDE / UNASSIGNED - ALL REMAINING
bootdrz:
	ld	a,$FF		; $FF (unit) signal a drive not assigned
	ld	(unit),a	; set unit
	xor	a		; slice 0
	ld	(slice),a	; save as slice to assign.
bootdrz1:
	ld	hl,(mapadr)	; current map entry
	ld	a,(hl)		; unit
	inc	a		; already unassigned ($FF)?
	jr	z,bootdrz2	; if so, just skip it
	call	bootadd 	; unassign and show it
	jr	bootdrz3	; check for more
bootdrz2:
	call	bootinc		; skip to next drive letter
bootdrz3:
	jr	nc,bootdrz1	; NC still can continue to allocate
	xor	a		; success
	ret			; Finished
;
; BOOT DRIVE
bootdrb:
	ld	bc,BC_SYSGET_BOOTINFO	; HBIOS SysGet; BootInfo
	rst	08		; Get boot disk unit/slice in DE
	ld	a,e		; boot slice returned in E
	ld	(slice),a	; save as slice to assign.
	ld	a,d		; boot unit id returned in D
	ld	(unit),a	; save as unit number
	call	bootadd 	; add the boot drive slice
	ret			; Finished, returning error
;
; RAM DRIVE
bootdra:
	ld	a,$FF		; specific mask to include all BITS
	ld	(atrmask),a	; mask for device attributes
	ld	a,%00010101	; specific mask for RAM DRIVE.
	ld	(atrcomp),a	; compare to after mask
	call	bootadds	; do single slice assignment
	ret			; Finished, returning error
;
; ROM DRIVE
; Note: if MDFFENABLE is enabled, this wont select the ROM since the
; driver returns MD_AFSH (%00010111), and we cannot generalise this mask
bootdro:
	ld	a,%11111101	; ROM mask, excluding Bit 1, which varies
	ld	(atrmask),a	; mask for device attributes
	ld	a,%00010100	; for values "MD_AROM", "MD_AFSH"; Att="000101x0"
	ld	(atrcomp),a	; compare to after mask
	call	bootadds	; do single slice assignment
	ret			; Finished, returning error
;
; FLOPPY DRIVE(S)
bootdrf:
	ld	a,%11000000	; device parameters (Removable Floppy)
	ld	(atrmask),a	; mask for device attributes
	ld	(atrcomp),a	; compare to after mask
	call	bootadds	; do single slice assignment
	ret			; Finished, returning error
;
; SLICES (From Boot Drive Only)
bootdrs:
	; find the boot drive, save unit /slice number
	ld	a,(mapwrk)	; boot drive unit number
	ld	(unit),a	; save as unit number to assign
	ld	a,0		; starting slice number
bootdrs1:
	; A is next slice to assign when entering here
	ld	(slice),a	; save as slice to assign.
	call	bootadd 	; add the slice, return Z - past the last drive
	jr	c,bootdrs2	; drives exhaused, finish up
	ld	a,(slice)	; get the slice just consumed
	inc	a		; next slice
	JR	bootdrs1	; loop round
bootdrs2:
	xor	a		; success
	ret
;
; HARD DRIVE(S) - Improved from CBIOS - More Drives
bootdrh:
	ld	a,%00100000	; device parameters (High Capacity)
	ld	(atrmask),a	; mask for device attributes
	ld	(atrcomp),a	; compare to after mask
	; count the number of drives matching criteria
	call	bootcnt		; return Drive count in A
	; compute Slices per volume from drv count in A
	call	bootdrh1	; return SPV in A
	ld	(slicec),a	; slice per volume count
	; do the drive assignment.  like S and L, stop quietly when out
	; of drive letters or disk buffer space
	call	bootaddn	; do the drive assignment
	xor	a		; success
	ret			; finished
;
; Input A contains device count return SPV (slices per volume) in A
bootdrh1:
	ld	e,a		; divide by by e, the number of devices
	ld	a,(dstdrv)	; next destination drive to map, 0-15
	ld	d,a		; put it in d
	ld	a,16 		; total number of drives
	sub	d		; less assigned = remaining
	; above assumes there is disk buffer space for all drives.  if
	; not, bootadd stops assigning when the space is used up.
	ld	d,a		; divides d - remaing drives
; The following routine divides d by e and places the quotient in d and the remainder in a
; https://wikiti.brandonw.net/index.php?title=Z80_Routines:Math:Division
	xor	a
	ld	b, 8
bootdrh2:
	sla	d
	rla
	cp	e
	jr	c, $+4
	sub	e
	inc	d
	djnz	bootdrh2
	ld	a,d		; end of the division the quotiant in A
	ret			; return it
;
; HARD DRIVE(S) - Legacy (from CBIOS)
bootdrl:
	ld	a,%00100000	; device parameters (High Capacity)
	ld	(atrmask),a	; mask for device attributes
	ld	(atrcomp),a	; compare to after mask
	;
	; count the number of drives matching criteria
	call	bootcnt		; return Drive count in A
	;
	; compute Slices per volume from drv count in A
	call	bootdrl1	; return SPV in A
	ld	(slicec),a	; slice per volume count
	;
	; do the drive assignment
	call	bootaddn	; do the drive assignment
	xor	a		; Success
	ret			; Finished
;
; Input A contains device count return SPV (slices per volume) in A
bootdrl1:
	ld	e,8		; ASSUME 8 SLICES PER VOLUME
	dec	a		; DEC ACCUM TO CHECK FOR COUNT = 1
	jr	z,bootdrl2	; YES, SKIP AHEAD TO IMPLEMENT 8 HDSPV
	ld	e,4		; NOW ASSUME 4 SLICES PER VOLUME
	dec	a		; DEC ACCUM TO CHECK FOR COUNT = 2
	jr	z,bootdrl2	; YES, SKIP AHEAD TO IMPLEMENT 4 HDSPV
	ld	e,2		; IN ALL OTHER CASES, WE USE 2 HDSPV
bootdrl2:
	ld	a,e
	ret
;
; -------------------------------------------------
; Disk buffer sizes by device class
;
; CSV/ALV buffer sizes by device class, must match the CBIOS and BPBIOS
;
CKS_FD		.EQU	64		; CKS: dir ent / 4 = 256 / 4 = 64
ALS_FD		.EQU	710 / 8 + 1	; ALS: (dsm / 8) + 1, largest floppy dsm is 710
CKS_HD		.EQU	0		; CKS: 0 for non-removable media
ALS_HD		.EQU	256		; ALS: blks / 8 = 2048 / 8 = 256
;
; -------------------------------------------------
; /B=XXX - General Purpose Functions
;
; Count Number of Devices
; (atrmask) mask the device attribtes
; (atrcomp) compare to set zero flag
; return A number of drives mathing the attributes
bootcnt:
	; loop thru hbios units looking for device type/unit match
	ld	bc,BC_SYSGET_DIOCNT ; hbios func: sysget subfunc: diocnt
	rst	08		; call hbios, E := device count
	ld	b,e		; use device count for loop count
	ld	c,0		; use C for device index C = 0
	ld	l,0		; will contain the drive count
bootcnt1:
	call	bootmat		; perform the match on device C, Z if match
	jr	nz,bootcnt2	; not matching, skip and continue loop
	inc	l		; same so incrment the counter
bootcnt2:
	inc	c		; next drive letter
	djnz	bootcnt1	; loop
	ld	a,l		; return the count in A register
	or	a		; ensure registers are set correctly
	ret			; Finished
;
; Loop though all devices add a single slice based on device attributes
; See method below for documentation. Noting (slice) is defaulted to 1
bootadds
	ld	a,1
	ld	(slicec),a
	; fall through to bootaddn
;
; Loop though all devices add N slice(s) based on device attributes
; (atrmask) mask the device attribtes
; (atrcomp) compare to set zero flag
; (slicec) number of slices
; return C flag
;   C have expended all drives
;  NC still can continue to allocate
;   Z otherwise successfully completed
bootaddn
	; loop thru hbios units looking for device type/unit match
	ld	bc,BC_SYSGET_DIOCNT ; hbios func: sysget subfunc: diocnt
	rst	08		; call hbios, E := device count
	ld	b,e		; use device count for loop count
	ld	c,0		; use C for device index C = 0
bootaddn1:
	call	bootmat		; perform the match on device C, Z if match
	jr	nz,bootaddn4	; not same skip volume, continue loop
	; save the disk unit
	ld	a,c		; get the unit id back into A
	ld	(unit),a	; unit to add, if we add it.
	; setup inner loop
	push	bc		; save loop control for outer loop
	ld	a,(slicec)	; count of slices to assign
	ld	b,a		; use device count for loop count
	ld	c,0		; use C for slice index slice = 0
bootaddn2:
	; entering here C contains updated slice
	ld	a,c		; slice number
	ld 	(slice),a	; slice number
	; assign the slice and loop
	push	bc		; save loop control
	call	bootadd 	; add the slice
	pop	bc		; restore loop
	jr	c,bootaddn3	; if bootadd, ran out of drives to allocate
	inc	c		; next slice
	djnz	bootaddn2	; inner loop
bootaddn3:
	; finish inner loop for next disk unit
	pop	bc		; restore loop control for outer
	ret	c		; return if no drives left to allocate
bootaddn4:
	; continue looping to next unit
	inc	c		; next device
	djnz	bootaddn1	; outer loop
	xor	a		; success
	ret			; Finished
;
; Add a Single Drive.
; based on (unit) and (slice) variables
; This routine will skip if drive already assigned
; return C flag
;   C have expended all drives
;  NC still can continue to allocate
bootadd:
	; check we are not already past last (P:) drive
	ld	hl,dstdrv	; destination drive
	ld	a,15
	cp	(hl)		; C set if >= 16
	ret	c		; Return with carry, cannot assign.
	; do we need to perform duplicate check
	ld	a,(dstdrv)	; next destination drive to map, could be A: (=0)
	or	a		; is it A:
	jr	z,bootadd1	; nothing to check, we are assigning the A: drive
	; perform duplicate check before assignment
	ld	b,a		; B number of entries to check
	ld	hl,mapwrk	; HL point to working drive map table to compare to
	ld	de,unit		; DE comparison, unit/slice are ordered (psudo mapwrk entry)
	call	valid3		; perform a duplicate check (REUSED)
	jr	z,bootinc1	; Z - found a duplicate, exit out
;
bootadd1:
	; assign it, saving the previous entry
	ld	hl,(mapadr)	; address of next map entry in table
	ld	e,(hl)		; de := previous
	inc	hl		; ... unit
	ld	d,(hl)		; ... and slice
	push	de		; save it
	ld	a,(slice)	; the slice
	ld	(hl),a		; write slice to the table
	dec	hl
	ld	a,(unit)	; the unit number
	ld	(hl),a		; write unit number to Table
	; check the drives assigned so far fit in the disk buffer space.
	; under CP/M 3, the buffers are preallocated (space is zero).
	ld	hl,(bpdbs)	; disk buffer space
	ld	a,h		; check for
	or	l		; ... zero
	jr	z,bootadd2	; if so, nothing to check
	ld	a,(dstdrv)	; drives A: thru
	inc	a		; ... this one
	ld	b,a		; ... are counted
	call	bufneedn	; hl := disk buffer space needed
	ex	de,hl		; de := needed
	ld	hl,(bpdbs)	; available
	or	a		; clear carry
	sbc	hl,de		; available - needed
	jr	nc,bootadd2	; if it fits, continue
	pop	de		; recover previous entry
	ld	hl,(mapadr)	; and restore
	ld	(hl),e		; ... it
	inc	hl		; ...
	ld	(hl),d		; ...
	ld	a,$FF		; flag out
	ld	(bootovf),a	; ... of disk buffer space
	scf			; not enough space, cannot assign
	ret
bootadd2:
	pop	de		; discard previous entry
	; show the new assignment
	push	bc
	push	de
	ld	a,(dstdrv)	; destination drive
	call	showone		; show it's new value
	pop	de
	pop	bc
	; signal the change has occured
	ld	hl,modcnt	; point to mod count
	inc	(hl)		; increment it
	; fall through to bootinc and inc target drive
;
; Increment to the next drive (A-P)
; return C flag
;   C have expended all drives
;  NC still can continue to allocate
bootinc:
	; check we are not already past last (P:) drive
	ld	hl,dstdrv	; destination drive
	ld	a,15
	cp	(hl)		; C set if >= 16
	ret	c		; Return with carry, cannot increment.
	; actually increment it
	inc	(hl)		; increment destination drive (A-P)
	ld	hl,(mapadr)	; address in working assignment table (mapwrk)
	ld	bc,4
	add	hl,bc
	ld	(mapadr),hl	; move address to next location in map
bootinc1:
	ld	hl,dstdrv	; destination drive
	ld	a,15
	cp	(hl)		; C set if >= 16
	ret
;
; Does Disk Unit Meet matching Criteria
; pass in C which is the unit, ret Z if matching:
;  * (atrmask) mask the device attribtes
;  * (atrcomp) compare to set zero flag
; registers BC DE HL are preserved
bootmat:
	push	hl
	push	de
	push	bc		; preserve
	; get the disk unit attributes
	ld	b,BF_DIODEVICE	; hbios func: diodevice C:= DISK UNIT
	rst	08		; call hbios, C := device attributes
	; do the attribute comparison
	ld	a,(atrmask)	; attribute bit mask
	and	c		; mask with device attributes from hbios
	ld	c,a		; move value back to c
	ld	a,(atrcomp)	; value parameter to compare with
	cp	c		; do the comparison : Z if matching
	jr	nz,bootmat3	; not matching, just return, NZ go no further
	; Attributes match - did caller request high capacity device
	bit	5,a		; high capacity flag passed in (atrcomp)
	jr	NZ,bootmat1	; IF hig capacity, test if hd is onlne
	; Attributes match - but NOT high capacity
	xor	a		; Result = Z
	jr	bootmat3	; and return
bootmat1:
	; Attributes match - and IS high capacity
	pop	bc		; get C para back (unit)
	push	bc
	; Sense Media
	ld	b,BF_DIOMEDIA	; HBIOS FUNC: SENSE MEDIA
	ld	e,1		; PERFORM MEDIA DISCOVERY
	rst	08		; DO IT
	; returns NZ if error (no media), and Z if no error (media detected)
	; can just return this flag
bootmat3:
	pop	bc
	pop	de
	pop	hl		; restore and return
	ret
;
; ----------------------------------------------------------------
;
; Install the new drive map
;
; XDPH N is used for drive N.  The HBIOS unit and slice are stored in
; the XDPH and the DPH table is updated.  The BIOS rebuild routine
; (DSKBLD) is then called to reallocate the ALV/CSV buffers.  Any that
; do not fit are dropped by DSKBLD, but this should not happen since
; we already checked for adequate buffer space during processing
; above.
;
install:
	ld	a,(cpmver)	; low byte of CP/M version
	cp	$30		; CP/M 3.0?
	jr	nc,instcpm3	; handle CP/M 3.0 or greater
	ld	a,(bpmod)	; get BPBIOS mode flag
	or	a		; set flags
	jr	z,install1	; if CBIOS, no flush needed (DSKBLD does it)
;
	; write out any pending BPBIOS disk write (BIOS FLUSH)
	ld	hl,(bioloc)	; start of BIOS jump table
	ld	de,24 * 3	; offset of FLUSH entry
	add	hl,de		; HL := FLUSH entry
	call	jphl		; do it
;
install1:
	call	xdphset		; update XDPHs and DPH table
	jr	install2	; continue
;
instcpm3:
	; switch to sysbnk
	ld	a,($FFE0)	; get current bank
	push	af		; save it
	ld	bc,BC_SYSGET_BNKINFO ; HBIOS Get Bank Info
	rst	08		; call HBIOS, E=User Bank
	ld	a,e		; HBIOS User Bank
	call	$FFF3		; HBIOS BNKSEL
;
	call	xdphset		; update XDPHs and drvtbl
;
	; switch back to tpabnk
	pop	af		; recover prev bank
	call	$FFF3		; HBIOS BNKSEL
;
install2:
	call	xdphbld		; rebuild disk buffers (BIOS DSKBLD)
	call	drvrst		; perform BDOS drive reset
	xor	a		; signal success
	ret
;
; Determines the buffer requirement (CSV/ALV) of the disk unit specified
; in A.  Buffer sizes are fixed for each media type (except rom/ram)
; and must match the sizes used by CBIOS/BPBIOS.  For RAM/ROM, the
; buffer size is derived from the DSM field of the DPB (set by the OS).
; Buffer size limitations do not apply to CP/M 3, but here we just
; ignore that.
; Returns HL = alv size, BC = csv size, Z if ok, NZ if unit is not usable
;
drvbuf:
	ld	c,a		; save unit
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	ld	a,c		; restore unit
	jr	z,drvbuf2	; do WBW mode
;
	; UNA mode, unit number in A
	ld	b,a		; unit num to b
	ld	c,$48		; una func: get disk type
	rst	08		; call una
	ld	a,d		; move disk type to a
	cp	$40		; ram/rom drive?
	jr	nz,drvbufhd	; if not, treat as hard disk
	ld	c,$45		; una func: get disk info
	ld	de,unabuf	; 512 byte buffer
	rst	08		; call una
	ld	e,MID_MDROM	; assume rom
	bit	7,b		; test ram drive bit
	jr	z,drvbufmd	; not set, rom drive, continue
	ld	e,MID_MDRAM	; otherwise, must be ram drive
	jr	drvbufmd	; continue
;
drvbuf2:	; WBW mode, unit number in A
	ld	c,a		; unit number to c
	ld	b,BF_DIODEVICE	; hbios func: report device info
	rst	08		; c := attributes, d := type, e := phys unit
	or	a		; error?
	ret	nz		; if so, not usable
	bit	7,c		; floppy?
	jr	nz,drvbuffd	; if so, handle it
	ld	a,d		; device type to a
	cp	DIODEV_MD	; ram/rom disk?
	jr	z,drvbufm	; if so, handle it
;
drvbufhd:	; hard disk (and ram floppy)
	ld	hl,ALS_HD	; alv size
	ld	bc,CKS_HD	; csv size
	xor	a		; signal ok
	ret
;
drvbuffd:	; floppy
	ld	hl,ALS_FD	; alv size
	ld	bc,CKS_FD	; csv size
	xor	a		; signal ok
	ret
;
drvbufm:	; memory disk, physical unit 0 is ram, 1 is rom
	ld	a,e		; physical unit number
	ld	e,MID_MDRAM	; assume ram
	or	a		; ram?
	jr	z,drvbufmd	; if so, continue
	ld	e,MID_MDROM	; assume rom
	dec	a		; rom?
	ret	nz		; otherwise unknown, not usable
;
drvbufmd:	; memory disk, media id in e
	ld	hl,(bpdpb)	; dpb for media id 1
	ld	a,(bpdpbz)	; size of one dpb
	dec	e		; media id 1?
	call	nz,addhl	; if not, next dpb (media id 2)
	ld	a,5		; offset of dsm
	call	addhl		; point to it
	ld	a,(hl)		; hl := dsm
	inc	hl		; ...
	ld	h,(hl)		; ...
	ld	l,a		; ...
	srl	h		; divide
	rr	l		; ... by 8
	srl	h		; ...
	rr	l		; ...
	srl	h		; ...
	rr	l		; ...
	inc	hl		; hl := alv size = dsm / 8 + 1
	ld	bc,0		; no csv
	xor	a		; signal ok
	ret
;
; Determine the disk buffer space needed for the working drive map.
; This is the csv/alv buffers of each assigned drive, plus the XDPH
; if the XDPHs are allocated from the disk buffer space (no fixed
; XDPHs, first XDPH is zero).  This is not the case for any current BIOS.  Drives that are not usable need no space (they are
; removed when the drive map is installed).  bufneedn counts only the
; first B drives (used by /B as it assigns drives).
; Returns HL = bytes needed
;
bufneed:
	ld	b,ndrvs		; 16 drives
bufneedn:
	ld	hl,0		; nothing
	ld	(bufreq),hl	; ... needed yet
	ld	hl,mapwrk	; working drive map
bufneed1:
	push	bc		; save loop control
	push	hl		; save map pointer
	ld	a,(hl)		; unit
	cp	$FF		; unassigned?
	jr	z,bufneed3	; if so, no space needed
	call	drvbuf		; hl := alv size, bc := csv size
	jr	nz,bufneed3	; if not usable, no space needed
	add	hl,bc		; hl := buffer space for drive
	ex	de,hl		; de := buffer space for drive
	ld	hl,(bpdph0)	; first XDPH
	ld	a,h		; fixed
	or	l		; ... XDPHs?
	ld	hl,(bufreq)	; space needed so far
	jr	nz,bufneed2	; if fixed XDPHs, no XDPH space
	ld	a,(bpxdsz)	; else add
	call	addhl		; ... size of an XDPH
bufneed2:
	add	hl,de		; add buffer space for drive
	ld	(bufreq),hl	; save space needed so far
bufneed3:
	pop	hl		; recover map pointer
	ld	a,4		; size of drive map entry
	call	addhl		; bump to next
	pop	bc		; recover loop control
	djnz	bufneed1	; loop as needed
	ld	hl,(bufreq)	; return space needed
	ret
;
; Call the rebuild routine from the extension block, if there is one.
; It returns the number of drives it removed in A, which is reported.
; Under CP/M 3, the TPA bank must be selected and the stack must be in
; common memory (the routine is in common memory and does its own bank
; switching).
;
xdphbld:
	ld	hl,(bprbld)	; rebuild routine
	ld	a,h		; check for
	or	l		; ... zero
	ret	z		; if none, done
	call	jphl		; do it, A := drives removed
;
; Report the number of drives removed (A), if any
;
prtdrp:
	or	a		; any drives removed?
	ret	z		; if not, done
	push	af		; save count
	call	crlf2		; formatting
	ld	de,indent	; indent
	call	prtstr		; ... to look nice
	pop	af		; recover count
	call	prtdecb		; print it
	ld	de,msgdrp	; description
	jp	prtstr		; print it and return
;
; Write the working drive map to the XDPHs and DPH table described by
; bpxdat.  Drive N uses XDPH N.  Under CP/M 3, the
; system bank must be selected by the caller.
;
xdphset:
	ld	hl,(bpdph0)	; DPH of first XDPH
	ld	(dphadr),hl	; save as current XDPH
	ld	hl,(bpdtbl)	; DPH pointer table
	ld	de,mapwrk	; working drive map
	ld	b,ndrvs		; 16 drives
xdphset1:
	push	bc		; save loop control
	push	hl		; save DPH table entry adr
	ld	bc,(dphadr)	; BC := DPH of XDPH
	ld	a,(bpunit)	; offset of unit in XDPH
	call	bpfld		; HL := adr of unit
	ld	a,(de)		; get unit from drive map
	ld	(hl),a		; save it in XDPH
	push	af		; save unit
	inc	de		; bump to slice
	ld	a,(bpslic)	; offset of slice in XDPH
	call	bpfld		; HL := adr of slice
	ld	a,(de)		; get slice from drive map
	ld	(hl),a		; save it in XDPH
	inc	de		; bump
	inc	de		; ... to next
	inc	de		; ... drive map entry
	pop	af		; recover unit
	pop	hl		; recover DPH table entry adr
	inc	a		; unit $FF (unassigned)?
	jr	nz,xdphset2	; if not, use XDPH DPH
	ld	bc,0		; else, DPH pointer is zero
xdphset2:
	ld	(hl),c		; save DPH pointer
	inc	hl		; ... in DPH table
	ld	(hl),b		; ... entry
	inc	hl		; bump to next DPH table entry
	push	hl		; save it
	ld	hl,(dphadr)	; current XDPH DPH
	ld	a,(bpxdsz)	; size of an XDPH
	call	addhl		; bump to next XDPH
	ld	(dphadr),hl	; save it
	pop	hl		; recover DPH table entry adr
	pop	bc		; recover loop control
	djnz	xdphset1	; loop as needed
	ret
;
; Scan drive map table for integrity
; Currently just checks for multiple drive
;   letters referencing a single file system
;
valid:
	ld	hl,mapwrk	; point to working drive map table
	ld	b,16 - 1	; loop one less times than num entries
;
	; check that drive A: is assigned
	ld	a,$FF		; value that indicates unassigned
	cp	(hl)		; compare to A: value
	jp	z,errnoa	; handle failure
;
valid1:		; outer loop
;	call	crlf
	push	hl		; save pointer
	push	bc		; save loop control
	call	valid2		; do the inner loop
	pop	bc		; restore loop control
	pop	hl		; restore pointer
	jp	z,errint	; validation error
	ld	a,4		; 4 bytes per entry
	call	addhl		; bump to next entry
	djnz	valid1		; loop until done
;
	; check that the new drive map fits in the disk buffer space.
	; under CP/M 3, the buffers are preallocated (space is zero).
	ld	a,(modcnt)	; any changes?
	or	a		; set flags
	ret	z		; if not, nothing to check
	call	bufsum		; show space needed, C if it does not fit
	jp	c,errbuf	; abort if not enough space
	xor	a		; signal OK
	ret			; done
;
; Print the disk buffer space needed by the working drive map and the
; space available.  Nothing is printed under CP/M 3, where the buffers
; are preallocated (space is zero).
; Returns C if the drive map does not fit, else NC
;
bufsum:
	ld	hl,(bpdbs)	; disk buffer space
	ld	a,h		; check for
	or	l		; ... zero (clears carry)
	ret	z		; if so, nothing to show
	call	bufneed		; hl := disk buffer space needed
	call	crlf2		; formatting
	ld	de,msgbuf1	; "disk buffer bytes: "
	call	prtstr		; print it
	call	prtdecw		; needed
	ld	de,msgbuf2	; " needed, "
	call	prtstr		; print it
	ex	de,hl		; de := needed
	ld	hl,(bpdbs)	; available
	call	prtdecw		; print it
	push	de		; save needed
	ld	de,msgbuf3	; " available"
	call	prtstr		; print it
	pop	de		; recover needed
	or	a		; clear carry
	sbc	hl,de		; available - needed, C if it does not fit
	ret
;
valid2:		; setup for inner loop
	push	hl		; save HL
	ld	a,4		; 4 bytes per entry
	call	addhl		; point to entry following
	pop	de		; de points to comparison entry
;
; Scan for a match in (mapwrk)
; The following comparison code is called elsewhere, not just from above
; (please respect the contract)
; hl : pointer to start of items to scan check in map
; de is the invarient (fixed) entry in the table to compare against
; b : is the number of items to check
; return  Z - Found a duplicate comparison=0
; return NZ - No Matches found (a=$ff)
valid3:		; inner loop
	; bypass unassigned drives (only need to test 1)
	ld	a,(hl)		; get first drive unit in A
	cp	$FF		; unassigned?
	jr	z,valid4	; yes, skip
;
	; compare unit/slice values
	ld	a,(de)		; first byte to A
	cp	(hl)		; compare
	jr	nz,valid4	; if not equal, continue loop
	inc	de		; bump DE to next byte
	inc	hl		; bump HL to next byte
	ld	a,(de)		; first byte to A
	cp	(hl)		; compare
	ret	z		; both bytes equal, return signalling problem
	dec	de		; point DE back to first byte of comparison entry
	dec	hl		; point HL back
;
valid4:		; no match, loop
	inc	hl
	inc	hl		; bump HL
	inc	hl		; ... to
	inc	hl		; ... next entry
	or	$FF		; no match
	djnz	valid3		; loop as appropriate
	ret
;
; Show a specific drive assignment
;
drvshow:
	ld	a,(dstdrv)	; get the drive num
	call	chkdrv		; valid drive letter?
	ret	nz		; abort if not
	call	showone		; show it
	xor	a		; signal success
	ret			; done
;
; Delete (unassign) drive
;
drvdel:
	ld	a,(dstdrv)	; get the dest drive (to be unassigned)
	call	chkdrv		; valid drive letter?
	ret	nz		; abort if not
	; point to correct entry in drive map
	ld	hl,mapwrk	; point to working drive map
	ld	a,(dstdrv)	; get drive letter to remove
	rlca			; calc table offset
	rlca			; ... as drive num * 4
	call	addhl		; get final table offset
	; wipe out the drive letter
	ld	a,$FF		; dev/unit := $FF (unassigned)
	ld	(hl),a		; do it
	xor	a		; zero accum
	inc	hl		; slice := 0
	ld	(hl),a		; do it
	inc	hl		; DPH pointer lsb := 0
	ld	(hl),a		; do it
	inc	hl		; DPH pointer msb := 0
	ld	(hl),a		; do it
	; done
	ld	a,(dstdrv)	; get the destination
	call	showone		; show it
	ld	hl,modcnt	; point to mod count
	inc	(hl)		; increment it
	xor	a		; signal success
	ret
;
; Swap the source and destination drive letters
;
drvswap:
	ld	a,(dstdrv)	; get the destination drive
	call	chkdrv		; valid drive?
	ret	nz		; abort if not
	ld	a,(srcdrv)	; get the source drive
	call	chkdrv		; valid drive?
	ret	nz		; abort if not
	ld	hl,(drives)	; load source/dest in HL
	ld	a,h		; put source drive num in a
	cp	l		; compare to the dest drive num
	jp	z,errswp	; Invalid swap request, src == dest
;
	; Get pointer to source drive table entry
	ld	hl,mapwrk
	ld	a,(srcdrv)
	rlca
	rlca
	call	addhl
	ld	(srcptr),hl
;
	; Get pointer to destination drive table entry
	ld	hl,mapwrk
	ld	a,(dstdrv)
	rlca
	rlca
	call	addhl
	ld	(dstptr),hl
;
	; 1) dest -> temp
	ld	hl,(dstptr)
	ld	de,tmpent
	ld	bc,4
	ldir
;
	; 2) source -> dest
	ld	hl,(srcptr)
	ld	de,(dstptr)
	ld	bc,4
	ldir
;
	; 3) temp -> source
	ld	hl,tmpent
	ld	de,(srcptr)
	ld	bc,4
	ldir
;
	; print the results
	ld	a,(dstdrv)	; get the destination
	call	showone		; show it
	ld	a,(srcdrv)	; get the source drive
	call	showone		; show it
;
	ld	hl,modcnt	; point to mod count
	inc	(hl)		; increment it
	xor	a		; signal success
	ret			; exit
;
; Assign drive to specified unit/slice
;
drvmap:
	; check for UNA mode
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	jr	nz,drvmapu	; do UNA mode drvmap
;
	; check for valid unit (supported by BIOS)
	ld	a,(unit)	; unit to A
	call	chkdev		; check validity
	ret	nz		; bail out on error
;
	; resolve the CBIOS DPH table entry
	ld	a,(dstdrv)	; dest drv num to A
	call	chkdrv		; valid drive?
	ret	nz		; abort if invalid
	ld	hl,mapwrk	; point to start of drive map
	rlca			; multiply by
	rlca			; ... entry size of 4
	call	addhl		; adjust HL to point to entry
	ld	(dstptr),hl	; save it
;
	; shove updated unit/slice into the entry
	ld	a,(unit)	; unit to A
	ld	(hl),a		; save unit
	inc	hl		; bump to next byte
	ld	a,(slice)	; slice to A
	ld	(hl),a		; save slice
;
	; finish up
	ld	a,(dstdrv)	; get the destination drive
	call	showone		; show it's new value
	ld	hl,modcnt	; point to mod count
	inc	(hl)		; increment it
	xor	a		; signal success
	ret			; exit
;
; UNA mode drive mapping
;
drvmapu:
;
	; verify the device nmeumonic
	ld	a,(unit)	; get unit specified
	ld	b,a		; put in b
	ld	d,0		; preset type to 0
	ld	c,$48		; una func: get disk type
	rst	08		; call una, b is assumed to be untouched!!!
	ld	a,d		; resultant device type to a
	cp	$40		; RAM/ROM
	jr	z,drvmapu0	; special case for RAM/ROM
	ld	de,devide	; assume IDE
	cp	$41		; IDE?
	jr	z,drvmapu1	; do compare
	ld	de,devppide	; assume PPIDE
	cp	$42		; PPIDE?
	jr	z,drvmapu1	; do compare
	ld	de,devsd	; assume SD
	cp	$43		; SD?
	jr	z,drvmapu1	; do compare
	ld	de,devdsd	; assume DSD
	cp	$44		; DSD?
	jr	z,drvmapu1	; do compare
	jp	errdev		; error, invalid device name
;
drvmapu0:
	; handle RAM/ROM
	ld	a,(unit)	; get unit specified
	ld	b,a		; unit num to B
	ld	c,$45		; UNA func: get disk info
	ld	de,unabuf	; 512 byte buffer
	rst	08		; call UNA
	bit	7,b		; test RAM drive bit
	ld	de,devrom	; assume ROM
	jr	z,drvmapu1	; do compare
	ld	de,devram	; assume RAM
	jr	drvmapu1	; do compare
	jp	errdev		; error, invalid device name
;
drvmapu1:
	ld	hl,tmpstr	; point HL to specified device name
	call	strcmp		; compare
	jp	nz,errdev	; no match, invalid device name
;
	; check for valid unit (supported by BIOS)
	ld	a,(unit)	; get specified unit
	call	chkdevu		; check validity
	jp	nz,errdev	; invalid device specified
;
	; resolve the CBIOS DPH table entry
	ld	a,(dstdrv)	; dest drv num to A
	call	chkdrv		; valid drive?
	ret	nz		; abort if invalid
	ld	hl,mapwrk	; point to start of drive map
	rlca			; multiply by
	rlca			; ... entry size of 4
	call	addhl		; adjust HL to point to entry
	ld	(dstptr),hl	; save it
;
	; shove updated unit/slice into the entry
	ld	a,(unit)	; get specified unit
	ld	(hl),a		; save it
	inc	hl		; next byte is slice
	ld	a,(slice)	; get specified slice
	ld	(hl),a		; save it
;
	; finish up
	ld	a,(dstdrv)	; get the destination drive
	call	showone		; show it's new value
	ld	hl,modcnt	; point to mod count
	inc	(hl)		; increment it
	xor	a		; signal success
	ret
;
; Display all active drive letter assignments
;
showall:
	ld	de,msgasn	; point to assignment col headings
	call	prtstr		; print it
;
	ld	b,16		; 16 drives possible
	ld	c,0		; map index (drive letter)
showall1:	; loop
	push	bc		; save loop control
	call	showass
	pop	bc		; restore loop control
	inc	c
	djnz	showall1
	call	bufsum		; show disk buffer space
	or	$FF
	ret
;
; Display drive letter assignment IF it is assigned
; Drive num in A
;
showass:
;
	; setup HL to point to desired entry in table
	ld	hl,mapwrk	; HL = address of drive map
	ld	a,c
	rlca
	rlca
	call	addhl		; HL = address of drive map table entry
	ld	a,(hl)		; get unit value
	cp	$FF		; compare to unassigned value
	ld	a,c		; recover original drive num
	ret	z		; bail out if unassigned drive
	; fall thru to display drive
;
; Display drive letter assignment for the drive num in A
;
showone:
	ld	(drvnum),a	; save the invoming drive num
;
	call	crlf		; formatting
;
	ld	de,indent	; indent
	call	prtstr		; ... to look nice
;
	; setup HL to point to desired entry in table
	ld	a,(drvnum)	; recover the incoming drive num
	ld	hl,mapwrk	; HL = address of drive map
	rlca
	rlca
	call	addhl		; HL = address of drive map table entry
;
	; render the drive letter based on table index
	ld	a,(drvnum)	; recover the incoming drive num
	add	a,'A'		; convert to alpha
	call	prtchr		; print it
	ld	a,':'		; conventional color after drive letter
	call	prtchr		; print it
	ld	a,'='		; use '=' to represent assignment
	call 	prtchr		; print it
;
	; render the map entry in mnemonic:slice format
	ld	a,(hl)		; load unit
	cp	$FF		; empty?
	ret	z		; yes, bypass
	push	hl		; preserve HL
	call	prtdev		; print device mnemonic
	ld	a,':'		; colon for device/unit format
	call	prtchr		; print it
	pop	hl		; recover HL
	inc	hl		; point to slice num
	ld	a,(hl)		; load slice num
	call	prtdecb		; print it
;
	; render the map entry in unit.slice format
	ld	b,20		; move to col 20
	call	pad		; do it
;
	; render the drive letter based on table index
	ld	a,(drvnum)	; recover the incoming drive num
	add	a,'A'		; convert to alpha
	call	prtchr		; print it
	ld	a,':'		; conventional color after drive letter
	call	prtchr		; print it
	ld	a,'='		; use '=' to represent assignment
	call 	prtchr		; print it
;
	; render the map entry in unit.slice format
	dec	hl		; point to unit number
	ld	a,(hl)		; get unit number
	call	prtdecb		; print it
	call	prtdot		; separator
	inc	hl		; point to slice number
	ld	a,(hl)		; get slice number
	call	prtdecb		; print it
;
	ret
;
; Force BDOS to reset (logout) all drives
;
drvrst:
	ld	c,$0D		; BDOS Reset Disk function
	call	bdos		; do it
;
	ld	c,$25		; BDOS Reset Multiple Drives
	ld	de,$FFFF	; all drives
	call	bdos		; do it
;
	xor	a		; signal success
	ret
;
; Print device mnemonic based on device number in A
;
prtdev:
;
; print the device mnemonic and unit number for disk unit in a
; destroy no registers other than a
;
; this is kept as close as possible to PDEV in the CBIOS.
;
	push	bc		; preserve bc
	push	de		; preserve de
	push	hl		; preserve hl
;
	ld	e,a		; stash incoming unit in e
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	ld	a,e		; put unit back
	jr	z,prtdevw	; do WBW mode
;
prtdevu:	; UNA mode
	ld	b,a		; b := unit num
	push	bc		; save for later
	ld	c,$48		; una func: get disk type
	rst	08		; call una
	ld	a,d		; disk type to a
	pop	bc		; recover unit num in b
;
	; pick string based on disk type
	cp	$40		; ram/rom?
	jr	z,prtdevu1	; if so, handle it
	ld	de,devide	; ide string
	cp	$41		; ide?
	jr	z,prtdevu2	; if so, print it
	ld	de,devppide	; ppide string
	cp	$42		; ppide?
	jr	z,prtdevu2	; if so, print it
	ld	de,devsd	; sd string
	cp	$43		; sd?
	jr	z,prtdevu2	; if so, print it
	ld	de,devdsd	; dsd string
	cp	$44		; dsd?
	jr	z,prtdevu2	; if so, print it
	ld	de,devunk	; otherwise, unknown
	jr	prtdevu2	; print it
;
prtdevu1:	; handle ram/rom
	push	bc		; save unit num
	ld	c,$45		; una func: get disk info
	ld	de,unabuf	; 512 byte buffer
	rst	08		; call una
	bit	7,b		; test ram drive bit
	pop	bc		; recover unit num
	ld	de,devrom	; assume rom
	jr	z,prtdevu2	; if so, print it
	ld	de,devram	; else ram
;
prtdevu2:
	call	prtstr		; print the device mnemonic
	ld	a,b		; load unit num
	jr	prtdevx		; print it and return
;
prtdevw:	; WBW mode
	push	af		; save unit
	call	gettag		; de := device tag
	call	prtstr		; print the device mnemonic
	pop	af		; recover unit
	ld	c,a		; unit to c
	ld	b,BF_DIODEVICE	; hbios func: report device info
	rst	08		; call hbios, e := device number
	ld	a,e		; load device number
;
prtdevx:
	call	prtdecb		; print unit number
	pop	hl		; recover hl
	pop	de		; recover de
	pop	bc		; recover bc
	ret
;
; Get the driver tag (device name, e.g., "IDE") of the HBIOS disk unit
; in A as a null terminated string.  "???" if it can not be determined.
; Returns DE = tag string
;
gettag:
	ld	e,a		; unit to e
	ld	bc,BC_SYSGET_DIOTAG ; hbios func: get disk unit tag
	ld	hl,tagbuf	; buffer for tag
	rst	08		; call hbios, b := tag length
	ld	de,devunk	; assume unknown
	or	a		; success?
	ret	nz		; if not, return unknown
	ld	hl,tagbuf	; start of tag
	ld	a,b		; tag length
	call	addhl		; point to terminating '$'
	ld	(hl),0		; replace with null
	ld	de,tagbuf	; return tag
	ret
;
; Check that specified drive num is valid
;
chkdrv:
	cp	16		; max of 16 drive letters
	jp	nc,errdrv	; handle bad drive
	cp	a		; set Z to signal good
	ret			; and return
;
; Check that the unit value in A is valid
; according to active BIOS support.
;
chkdev:		; HBIOS variant
	push	af		; save incoming unit
	ld	bc,BC_SYSGET_DIOCNT ; hbios func: sysget subfunc: diocnt
	rst	08		; call hbios, E := device count
	pop	af		; restore incoming unit
	cp	e		; compare to unit count
	jp	nc,errdev	; if too high, error
;
	; get device/unit info
	ld	b,BF_DIODEVICE	; hbios func: diodevice
	ld	c,a		; unit to C
	rst	08		; call hbios, C := device attributes
;
	; check slice support
	bit	5,c		; high capacity device?
	jr	z,chkdev1	; if not high cap, check slice val
	xor	a		; otherwise, signal OK
	ret
;
chkdev1:	; not a hard disk, make sure slice == 0
	ld	a,(slice)	; get specified slice
	or	a		; set flags
	jp	nz,errslc	; invalid slice error
	xor	a		; signal OK
	ret
;
chkdevu:	; UNA variant
	ld	b,a		; put in b
	ld	d,0		; preset type to 0
	ld	c,$48		; una func: get disk type
	rst	08		; call una
	ld	a,d		; resultant device type to a
	or	a		; set flags
	jp	z,errdev	; invalid if 0
;
	; check for slice support, if required
	cp	$40		; ram/rom?
	jr	z,chkdevu1	; yes, check for slice
;	cp	$??		; floppy?
;	jr	z,chkdevu1	; yes, check for slice
	xor	a		; otherwise signal success
	ret			; and return
;
chkdevu1:
	ld	a,(slice)	; get specified slice
	or	a		; set flags
	jp	nz,errslc	; invalid slice error
	xor	a		; otherwise, signal OK
	ret			; and return
;
; Print character in A without destroying any registers
;
prtchr:
	push	af		; save registers
	push	bc		; save registers
	push	de
	push	hl
;
	; print the character via BDOS
	push	af
	ld	e,a		; character to print in E
	ld	c,$02		; BDOS function to output a character
	call	bdos		; do it
	pop	af
;
	; update current screen column
	ld	hl,col		; hl points to col value
	cp	cr		; carriage return?
	jr	z,prtchr1	; handle cr
	cp	lf		; linefeed?
	jr	z,prtchr2	; ignore linefeed
	inc	(hl)		; else inc col
	jr	prtchr2		; and continue
prtchr1:
	xor	a
	ld	(hl),a
prtchr2:
	pop	hl		; restore registers
	pop	de
	pop	bc
	pop	af
	ret
;
prtdot:
;
	; shortcut to print a dot preserving all regs
	push	af		; save af
	ld	a,'.'		; load dot char
	call	prtchr		; print it
	pop	af		; restore af
	ret			; done
;
; Print a zero terminated string at (DE) without destroying any registers
;
prtstr:
	push	de
;
prtstr1:
	ld	a,(de)		; get next char
	or	a
	jr	z,prtstr2
	call	prtchr
	inc	de
	jr	prtstr1
;
prtstr2:
	pop	de		; restore registers
	ret
;
; Pad output with blanks to column specified in B
;
pad:
	push	af
	push	bc
pad1:
	ld	a,(col)
	cp	b
	jr	nc,pad2
	ld	a,' '
	call	prtchr
	jr	pad1
pad2:
	pop	bc
	pop	af
	ret
;
; Print the value in A in hex without destroying any registers
;
prthex:
	push	af		; save AF
	push	de		; save DE
	call	hexascii	; convert value in A to hex chars in DE
	ld	a,d		; get the high order hex char
	call	prtchr		; print it
	ld	a,e		; get the low order hex char
	call	prtchr		; print it
	pop	de		; restore DE
	pop	af		; restore AF
	ret			; done
;
; print the hex word value in bc
;
prthexword:
	push	af
	ld	a,b
	call	prthex
	ld	a,c
	call	prthex
	pop	af
	ret
;
; Convert binary value in A to ascii hex characters in DE
;
hexascii:
	ld	d,a		; save A in D
	call	hexconv		; convert low nibble of A to hex
	ld	e,a		; save it in E
	ld	a,d		; get original value back
	rlca			; rotate high order nibble to low bits
	rlca
	rlca
	rlca
	call	hexconv		; convert nibble
	ld	d,a		; save it in D
	ret			; done
;
; Convert low nibble of A to ascii hex
;
hexconv:
	and	$0F	     	; low nibble only
	add	a,$90
	daa
	adc	a,$40
	daa
	ret
;
; Print value of A or HL in decimal with leading zero suppression
; Use prtdecb for A or prtdecw for HL
;
prtdecb:
	push	hl
	ld	h,0
	ld	l,a
	call	prtdecw		; print it
	pop	hl
	ret
;
prtdecw:
	push	af
	push	bc
	push	de
	push	hl
	call	prtdec0
	pop	hl
	pop	de
	pop	bc
	pop	af
	ret
;
prtdec0:
	ld	e,'0'
	ld	bc,-10000
	call	prtdec1
	ld	bc,-1000
	call	prtdec1
	ld	bc,-100
	call	prtdec1
	ld	c,-10
	call	prtdec1
	ld	e,0
	ld	c,-1
prtdec1:
	ld	a,'0' - 1
prtdec2:
	inc	a
	add	hl,bc
	jr	c,prtdec2
	sbc	hl,bc
	cp	e
	ret	z
	ld	e,0
	call	prtchr
	ret
;
; Convert binary number in HL to a decimal string
; stored at IY
;
bindec:
	ld	e,'0'
	ld	bc,-10000
	call	bindec1
	ld	bc,-1000
	call	bindec1
	ld	bc,-100
	call	bindec1
	ld	c,-10
	call	bindec1
	ld	e,0
	ld	c,-1
bindec1:
	ld	a,'0' - 1
bindec2:
	inc	a
	add	hl,bc
	jr	c,bindec2
	sbc	hl,bc
	cp	e
	ret	z
	ld	e,0
	ld	(iy),a
	inc	iy
	ret
;
; Print a byte buffer in hex pointed to by DE
; Register A has size of buffer
;
prthexbuf:
	or	a
	ret	z		; empty buffer
;
	ld	b,a
prthexbuf1:
	ld	a,' '
	call	prtchr
	ld	a,(de)
	call	prthex
	inc	de
	djnz	prthexbuf1
	ret
;
; Start a new line
;
crlf2:
	call	crlf		; two of them
crlf:
	push	af		; preserve AF
	ld	a,13		; <CR>
	call	prtchr		; print it
	ld	a,10		; <LF>
	call	prtchr		; print it
	pop	af		; restore AF
	ret
;
; Get the next non-blank character from (HL).
;
nonblank:
	ld	a,(hl)		; load next character
	or	a		; string ends with a null
	ret	z		; if null, return pointing to null
	cp	' '		; check for blank
	ret	nz		; return if not blank
	inc	hl		; if blank, increment character pointer
	jr	nonblank	; and loop
;
; Check character at (DE) for delimiter.
;
delim:	or	a
	ret	z
	cp	' '		; blank
	ret	z
	jr	c,delim1	; handle control characters
	cp	'='		; equal
	ret	z
	cp	'_'		; underscore
	ret	z
	cp	'.'		; period
	ret	z
	cp	':'		; colon
	ret	z
	cp	$3B		; semicolon
	ret	z
	cp	'<'		; less than
	ret	z
	cp	'>'		; greater than
	ret
delim1:
	; treat control chars as delimiters
	xor	a		; set Z
	ret			; return
;
; Get alpha chars and save in tmpstr
; Enter with DE pointing to buffer
; return with terminating char in A and flags set
; return with num chars in B
;
getalpha:
	ld	b,0		; length counter
;
getalpha1:
	ld	a,(hl)		; get active char
	cp	'A'		; check for start of alpha range
	jr	c,getalpha2	; not alpha, get out
	cp	'Z' + 1		; check for end of alpha range
	jr	nc,getalpha2	; not alpha, get out
	; handle alpha char
	inc	hl		; increment buffer ptr
	ld	(de),a		; save it
	inc	de		; inc string pointer
	inc	b		; inc string length
	ld	a,b		; put length in A
	cp	8		; max length?
	jr	z,getalpha2	; if max, get out
	jr	getalpha1	; and loop
;
getalpha2:	; non-alpha, clean up and return
	xor	a		; clear accum
	ld	(de),a		; terminate string
	ld	a,(hl)		; recover terminating char
	or	a		; set flags
	ret			; and done
;
; Get a string of alphanumeric characters
; Enter with DE pointing to buffer
; return with terminating char in A and flags set
; return with num chars in B
;
getan:
	ld	b,0		; length counter
;
getan1:
	ld	a,(hl)		; get active char
	cp	':'		; terminating ':'
	jr	z,getan3	; if so, all done
	cp	'0'		; start of numbers?
	jr	c,getan3	; if < '0', bail out
	cp	'9' + 1		; end of numbers?
	jr	c, getan2	; if <= '9', gobble char and loop
	cp	'A'		; start of alpha?
	jr	c,getan3	; if < 'A', bail out
	cp	'Z' + 1		; end of alpha?
	jr	c,getan2	; if <= 'Z', gobble char and loop
	jr	getan3	; else bail out
getan2:
	; handle name char
	inc	hl		; increment buffer ptr
	ld	(de),a		; save it
	inc	de		; inc string pointer
	inc	b		; inc string length
	ld	a,b		; put length in A
	cp	8		; max length?
	jr	z,getan3	; if max, get out
	jr	getan1	; and loop
;
getan3:	; clean up and return
	xor	a		; clear accum
	ld	(de),a		; terminate string
	ld	a,(hl)		; recover terminating char
	or	a		; set flags
	ret			; and done
;
; Check if current character pointed to by (hl) is numeric
; Return Z if so, else NZ
;
isnum:
	ld	a,(hl)		; get the active char
	cp	'0'		; compare to ascii '0'
	jr	c,isnum2	; abort if below
	cp	'9' + 1		; compare to ascii '9'
	jr	nc,isnum2	; abort if above
	xor	a		; signal success
	ret
isnum2:
	or	$FF		; signal error
	ret
;
; Get numeric chars and convert to number returned in A
; Carry flag set on overflow
;
getnum:
	ld	c,0		; C is working register
getnum1:
	ld	a,(hl)		; get the active char
	cp	'0'		; compare to ascii '0'
	jr	c,getnum2	; abort if below
	cp	'9' + 1		; compare to ascii '9'
	jr	nc,getnum2	; abort if above
;
	; valid digit, add new digit to C
	ld	a,c		; get working value to A
	rlca			; multiply by 10
	ret	c		; overflow, return with carry set
	rlca			; ...
	ret	c		; overflow, return with carry set
	add	a,c		; ...
	ret	c		; overflow, return with carry set
	rlca			; ...
	ret	c		; overflow, return with carry set
	ld	c,a		; back to C
	ld	a,(hl)		; get new digit
	sub	'0'		; make binary
	add	a,c		; add in working value
	ret	c		; overflow, return with carry set
	ld	c,a		; back to C
;
	inc	hl		; bump to next char
	jr	getnum1		; loop
;
getnum2:	; return result
	ld	a,c		; return result in A
	or	a		; with flags set, CF is cleared
	ret
;
; Copy a null terminated string from (HL) to (DE)
;
strcpy:
	ld	a,(hl)
	ld	(de),a
	cp	0
	ret	z
	inc	hl
	inc	de
	jr	strcpy
;
; Compare null terminated strings at HL & DE
; If equal return with Z set, else NZ
;
strcmp:
	ld	a,(de)		; get current source char
	cp	(hl)		; compare to current dest char
	ret	nz		; compare failed, return with NZ
	or	a		; set flags
	ret	z		; end of string, match, return with Z set
	inc	de		; point to next char in source
	inc	hl		; point to next char in dest
	jr	strcmp		; loop till done
;
; Invoke CBIOS function
; The CBIOS function offset must be stored in the byte
; following the call instruction.  ex:
;	call	cbios
;	.db	$0C		; offset of CONOUT CBIOS function
;
cbios:
	ex	(sp),hl
	ld	a,(hl)		; get the function offset
	inc	hl		; point past value following call instruction
	ex	(sp),hl		; put address back at top of stack and recover HL
	ld	hl,(bioloc)	; address of CBIOS function table to HL
	call	addhl		; determine specific function address
	jp	(hl)		; invoke CBIOS
;
; Add the value in A to HL (HL := HL + A)
;
addhl:
	add	a,l		; A := A + L
	ld	l,a		; Put result back in L
	ret	nc		; if no carry, we are done
	inc	h		; if carry, increment H
	ret			; and return
;
; Jump indirect to address in HL
;
jphl:
	jp	(hl)
;
; Errors
;
erruse:	; command usage error (syntax)
	ld	de,msguse
	jr	err
;
errprm:	; command parameter error (syntax)
	ld	de,msgprm
	jr	err
;
errinv:	; invalid CBIOS, zp signature not found
	ld	de,msginv
	jr	err
;
errver:	; CBIOS version is not as expected
	ld	de,msgver
	jr	err
;
errdrv:	; Invalid drive letter specified
	push	af
	call	crlf
	ld	de,msgdrv1
	call	prtstr
	pop	af
	add	a,'A'
	call	prtchr
	ld	de,msgdrv2
	jr	err1
;
errswp:	; invalid drive swap request
	ld	de,msgswp
	jr	err
;
errdev:	; invalid device name
	ld	de,msgdev
	jr	err
;
errslc:	; invalid slice
	ld	de,msgslc
	jr	err
;
errtyp:	; invalid device assignment request (not a hard disk device type)
	ld	de,msgtyp
	jr	err
;
errnum:	; invalid number parsed, overflow
	ld	de,msgnum
	jr	err
;
errint:	; DPH table integrity error (multiple drives ref one filesystem)
	ld	de,msgint
	jr	err
;
errnoa:	; No A: drive assignment
	ld	de,msgnoa
	jr	err
;
errbuf:	; Not enough disk buffer space for new drive map
	ld	de,msgbfx
	jr	err
;
errdos:	; handle BDOS errors
	push	af		; save return code
	call	crlf		; newline
	ld	de,msgdos	; load
	call	prtstr		; and print error string
	pop	af		; recover return code
	call	prthex		; print error code
	jr	err2
;
err:	; print error string and return error signal
	call	crlf2		; print double newline
;
err1:	; without the leading crlf
	call	prtstr		; print error string
;
err2:	; without the string
;	call	crlf		; print newline
	or	$FF		; signal error
	ret			; done
;
;===============================================================================
; Storage Section
;===============================================================================
;
;
bioloc	.dw	0		; CBIOS starting address
cpmver	.dw	0		; CP/M version
dphadr	.dw	0		; working XDPH DPH
;
drives:
dstdrv	.db	0		; destination drive
srcdrv	.db	0		; source drive
device	.db	0		; source device
devunit	.db	0		; device relative unit number
; note (unit and slice) need to be kept ordered since they are used
; in code forming a temp table entry (comparison purposes). See bootadd:
unit	.db	0		; source unit
slice	.db	0		; source slice
drvnum	.db	0		; temp storage for current drive number
;
atrmask	.db	0		; device attributes mask before compare
atrcomp	.db	0		; device attributes compare to
slicec	.db	1		; number of slices to assign for each volume
;
col	.db	0		; current screen column
;
unamod	.db	0		; $FF indicates UNA UBIOS active
bpmod	.db	0		; $FF indicates BPBIOS active
modcnt	.db	0		; count of drive map modifications
bootovf	.db	0		; $FF if /B ran out of disk buffer space
;
; Local copy of the extension block (after the version byte), from
; BPBIOS (BPX) or CBIOS/CP/M 3 (CBX).  Same layout for all of them.
;
bpxdat:
bpdtbl	.dw	0		; DPH pointer table (DPHTBL)
bpdph0	.dw	0		; DPH address of first XDPH
bpxdsz	.db	0		; size of an XDPH
bpndrv	.db	0		; number of XDPHs
bpunit	.db	0		; offset of HBIOS unit from DPH (signed)
bpslic	.db	0		; offset of HBIOS slice from DPH (signed)
bprbld	.dw	0		; rebuild routine address (0 = none)
bpdbs	.dw	0		; disk buffer space (0 = preallocated, CP/M 3)
bpdpb	.dw	0		; DPB for media id 1 (MID_MDROM), in media id order
bpdpbz	.db	0		; size of one DPB entry
bpdmap	.dw	0		; character device map (0 = none)
bpxsiz	.equ	$ - bpxdat	; size of extension block data
;
srcptr	.dw	0		; source pointer for copy
dstptr	.dw	0		; destination pointer for copy
tmpent	.fill	4,0		; space to save a table entry
tmpstr	.fill	17,0		; temporary string of up to 16 chars, zero term
namestr	.fill	17,0		; storage for a device name string of up to 16 chars, zero term
;
;
bufreq	.dw	0		; disk buffer space needed (bufneed)
;
mapwrk	.fill	(4 * 16),$FF	; working copy of drive map
mapadr	.dw	mapwrk		; working pointer into mapwrk used by /B=
;
devunk	.db	"???",0		; unknown device name
tagbuf	.fill	16,0		; driver tag from HBIOS (DIOTAG)
;
devram		.db	"RAM",0
devrom		.db	"ROM",0
devide		.db	"IDE",0
devppide	.db	"PPIDE",0
devsd		.db	"SD",0
devdsd		.db	"DSD",0
;
stksav	.dw	0		; stack pointer saved at start
	.fill	stksiz,0	; stack
stack	.equ	$		; stack top
;
; Messages
;
indent	.db	"   ",0
msgban1	.db	"ASSIGN v3.0 for RomWBW CP/M ",0
msg22	.db	"2.2",0
msg3	.db	"3",0
msgbp	.db	"2.2 (BPBIOS)",0
msbban2	.db	", 11-Dec-2026",0
msghb	.db	" (HBIOS Mode)",0
msgub	.db	" (UBIOS Mode)",0
msgban3	.db	"Copyright 2026, Wayne Warthen, GNU GPL v3",0
msguse	.db	"Usage: ASSIGN D:[=[{D:|<device>[<unitnum>]:[<slicenum>]|<unit>.<slice>]}][,...]",13,10
	.db	"  ex. ASSIGN           (display all active assignments)",13,10
	.db	"      ASSIGN /?        (display version and usage)",13,10
	.db	"      ASSIGN /L        (display all known devices)",13,10
	.db	"      ASSIGN /B=<OPTS> (perform assignment based on options)",13,10
	.db	"      ASSIGN C:        (display assignment for C:)",13,10
	.db	"      ASSIGN C:=D:     (swaps C: and D:)",13,10
	.db	"      ASSIGN C:=FD0:   (assign C: to floppy unit 0)",13,10
	.db	"      ASSIGN C:=IDE0:1 (assign C: to IDE unit 0, slice 1)",13,10
	.db	"      ASSIGN C:=3.1    (assign C: to HBIOS disk unit 3, slice 1)",13,10
	.db	"      ASSIGN C:=       (unassign C:)",0
msgprm	.db	"Parameter error (ASSIGN /? for usage)",0
msginv	.db	"Unexpected BIOS (signature missing)",0
msgver	.db	"Unexpected BIOS version",0
msgdrv1	.db	"Invalid drive letter (",0
msgdrv2	.db	":)",0
msgdisk	.db	"Disk ",0
msgswp	.db	"Invalid drive swap request",0
msgdev	.db	"Invalid device name or unit number (ASSIGN /L for device list)",0
msgslc	.db	"Specified device does not support slices",0
msgnum	.db	"Unit or slice number invalid",0
msgtyp	.db	"Only hard drive devices can be reassigned",0
msgint	.db	"Multiple drive letters reference one filesystem, aborting!",0
msgnoa	.db	"Drive A: is unassigned, aborting!",0
msgdos	.db	"DOS error, return code=0x",0
msgbuf1	.db	"   Disk Buffer Bytes: ",0
msgbuf2	.db	" Needed, ",0
msgbuf3	.db	" Available",0
msgbfx	.db	"Insufficient disk buffer space, aborting!",0
msgdrp	.db	" drive(s) unassigned, not enough disk buffer space",0
msgasn	.db	"\r\n   Device:Slice     Unit.Slice"
	.db	"\r\n   ---------------  ----------",0
msglst	.db	"\r\n   Unit        Device"
	.db	"\r\n   ----------  ------------",0
;
modsize	.equ	$ - start
;
; 512 byte buffer for UNA get disk info, just past the end of the
; relocated image (not part of the image)
;
unabuf	.equ	$
;
	.end
