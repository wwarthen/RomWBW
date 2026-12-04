;===============================================================================
; ASSIGN - Display and/or modify drive letter assignments
;
;===============================================================================
;
;	Author:  Wayne Warthen (wwarthen@gmail.com)
;_______________________________________________________________________________
;
; Usage:
;   ASSIGN D:[=[{D:|<device>[<unitnum>]:[<slicenum>]}]][,...]
;     ex: ASSIGN		(display all active drive assignments)
;         ASSIGN /?		(display version and usage)
;         ASSIGN /L		(display all possible devices)
;         ASSIGN /B=OPTS	(perform assignment based on options)
;         ASSIGN C:		(display assignment for C:)
;         ASSIGN C:=D:		(swaps C: and D:)
;         ASSIGN C:=FD0:	(assign C: to floppy unit 0)
;         ASSIGN C:=IDE0:1	(assign C: to IDE unit0, slice 1)
;         ASSIGN C:=		(unassign C:)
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
;_______________________________________________________________________________
;
; ToDo:
;  1) ASSIGN C: causes drive map to be reinstalled unnecessarily
;_______________________________________________________________________________
;
;===============================================================================
; Definitions
;===============================================================================
;
stksiz	.equ	$40		; Working stack size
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
	;push	hl		; *debug*
	;pop	bc		; *debug*
	;call	prthexword	; *debug*
	;ld	a,l		; low byte
	;cp	$30		; CP/M 3.0?
;
	; get location of config data and verify integrity
	ld	hl,stamp	; HL := adr or RomWBW zero page stamp
	ld	a,(hl)		; get first byte of RomWBW marker
	cp	'B'		; BPBIOS marker?
	jp	z,initbp	; if so, handle BPBIOS
	cp	'W'		; match?
	jp	nz,errinv	; abort with invalid config block
	inc	hl		; next byte (marker byte 2)
	ld	a,(hl)		; load it
	cp	~'W'		; match?
	jp	nz,errinv	; abort with invalid config block
	inc	hl		; next byte (major/minor version)
	call	chkver		; check version, bump past it
	ret	nz		; abort with invalid os version
;
	; dereference HL to point to CBIOS extension data
	ld	a,(hl)		; dereference HL
	inc	hl		;   ... to point to
	ld	h,(hl)		;   ... ROMWBW config data block
	ld	l,a		;   ... in CBIOS
;
	; skip device map address
	inc	hl		; bump two bytes
	inc	hl		; ... past device map address entry
;
	; get location of drive map
	ld	e,(hl)		; dereference HL
	inc	hl		; ... into DE to get
	ld	d,(hl)		; ... drive map pointer
	inc	hl		; skip past drive map pointer
	ld	(maploc),de	; and save it
;
	; get location of dpbmap
	ld	e,(hl)		; dereference HL
	inc	hl		; ... into DE to get
	ld	d,(hl)		; ... DPB map pointer
	ld	(dpbloc),de	; and save it
;
	; test for CP/M 3 and branch if so
	ld	a,(cpmver)	; low byte of cpm version
	cp	$30		; CP/M 3.0?
	jp	nc,initcpm3	; handle CP/M 3.0 or greater
;
; CP/M 2.2 (CBIOS) initialization
;
	; make a local working copy of the drive map
	ld	hl,(maploc)	; copy from CBIOS drive map
	ld	de,mapwrk	; copy to working drive map
	dec	hl		; point to entry count
	ld	a,(hl)		; get entry count
	inc	hl		; restore hl pointer to drive map start
	add	a,a		; multiple a by
	add	a,a		; ... size of entries (4 bytes each)
	ld	c,a		; set BC := 0A
	ld 	b,0		; ... so BC is length to copy
	ldir			; do the copy
;
	; determine end of CBIOS (assume HBIOS for now)
	ld	hl,($FFFC)	; get proxy start address
	ld	(bioend),hl	; save as CBIOS end address
;
	; check for UNA (UBIOS)
	ld	a,($FFFD)	; fixed location of UNA API vector
	cp	$C3		; jp instruction?
	jr	nz,initx	; if not, not UNA
	ld	hl,($FFFE)	; get jp address
	ld	a,(hl)		; get byte at target address
	cp	$FD		; first byte of UNA push ix instruction
	jr	nz,initx	; if not, not UNA
	inc	hl		; point to next byte
	ld	a,(hl)		; get next byte
	cp	$E5		; second byte of UNA push ix instruction
	jr	nz,initx	; if not, not UNA
	ld	hl,unamod	; point to UNA mode flag
	ld	(hl),$FF	; set UNA mode flag
	ld	c,$F1		; UNA func: Get HMA
	rst	08		; call UNA, HL := UNA proxy start address
	ld	(bioend),hl	; save as CBIOS end address
;
initx:
	; compute size of CBIOS
	ld	hl,(bioend)	; HL := end address
	ld	de,(bioloc)	; DE := starting address
	xor	a		; clear carry
	sbc	hl,de		; subtract to get size in HL
	ld	(biosiz),hl	; and save it
;
	; establish heap limit
	ld	hl,(bioend)	; HL := end of CBIOS address
	ld	de,-$40		; allow 40 bytes for CBIOS stack
	add	hl,de		; adjust
	ld	(heaplim),hl	; save it
;
	; establish remaining heap, used for estimation during /b
	ld	de,(maploc)	; start of free heap space
	or	a		; clear carry
	sbc	hl,de		; upper heap - start of heap = size
	ld	de,SIZ_DBUF	; 128 bytes for directory buffer
	sbc	hl,de		; less directory buffer overhead
	ld	(heaprem),hl	; save heap size that can be allocated
#if 0
	ld	a,' '
	call	crlf
	ld	bc,(bioloc)
	call	prthexword
	call	prtchr
	ld	bc,(bioend)
	call	prthexword
	call	prtchr
	ld	bc,(maploc)
	call	prthexword
	call	prtchr
	ld	bc,(heaplim)
	call	prthexword
	call	prtchr
	ld	bc,(heaprem)
	call	prthexword
#endif
;
 	; return success
	xor	a		; signal success
	ret			; return
;
; CP/M 3 initialization
;
initcpm3:
	ld	a,22		; XBIOS DRVTBL function
	call	xbios		; Invoke XBIOS
	ld	(drvtbl),hl	; save DRVTBL address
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
	ld	a,e		; HBIOS User Bank
	call	bnksel		; HBIOS BNKSEL
;
	; copy CP/M 3 drvtbl to drvmap working copy
	ld	hl,(drvtbl)	; get drive table in HL
	ld	de,mapwrk	; DE := working drive map
	ld	b,16
initc2:
	push	hl		; save drvtbl entry adr
	ld	a,(hl)		; deref HL to get DPH adr
	inc	hl		; ...
	ld	h,(hl)		; ...
	ld	l,a		; ...
	ld	a,l		; check for
	or	h		; ... zero
	jr	nz,initc3	; if not zero, copy entry
	inc	de		; ... else bump past unit field
	jr	initc4		; ... and continue without copying
initc3:
	dec	hl		; back up to
	dec	hl		; ... unit
	ld	a,(hl)		; get unit from drvtbl
	ld	(de),a		; save unit to drvmap
	inc	hl		; bump to slice
	inc	de		; bump to slice
	ld	a,(hl)		; get slice from drvtbl
	ld	(de),a		; save slice to drvmap
initc4:
	inc	de		; bump past slice
	inc	de		; skip
	inc	de		; ... dph
	pop	hl		; back to drvtbl entry
	inc	hl		; bump to
	inc	hl		; ... next drvtbl entry
	djnz	initc2
;
	; switch back to tpabnk
	pop	af		; recover prev bank
	call	bnksel		; HBIOS BNKSEL
;
 	; return success
	xor	a		; signal success
	ret			; return
;
; BPBIOS initialization
;
; BPBIOS (running ZSDOS, so it reports CP/M 2.2) places a stamp in
; page zero like CBIOS, but with a marker of 'B',~'B'.  The stamp
; points to the BPBIOS extension block which describes the drive
; slots.  Each logical drive (DPHTBL entry) points to the DPH of a
; drive slot, and the HBIOS unit and slice are stored at fixed
; offsets from the DPH.  Everything is in common memory.
;
initbp:
	inc	hl		; next byte (marker byte 2)
	ld	a,(hl)		; load it
	cp	~'B'		; match?
	jp	nz,errinv	; abort with invalid config block
	inc	hl		; next byte (major/minor version)
	call	chkver		; check version, bump past it
	ret	nz		; abort with invalid os version
;
	; dereference HL to point to BPBIOS extension block
	ld	a,(hl)		; dereference HL
	inc	hl		;   ... to point to
	ld	h,(hl)		;   ... BPBIOS extension
	ld	l,a		;   ... block
	ld	a,(hl)		; get block version
	cp	1		; expected version?
	jp	nz,errver	; abort with invalid os version
	inc	hl		; bump past version
	ld	de,bpxdat	; local copy of extension block
	ld	bc,bpxsiz	; size of extension block data
	ldir			; copy it
	ld	a,(bpndrv)	; number of drive slots
	cp	16		; must be 16
	jp	nz,errver	; abort with invalid os version
;
	ld	a,$FF		; set BPBIOS
	ld	(bpmod),a	; ... mode flag
;
	; build working drive map from DPHTBL and drive slots
	ld	hl,(bpdtbl)	; BPBIOS DPH pointer table
	ld	de,mapwrk	; working drive map
	ld	b,16		; 16 drives
initbp1:
	push	bc		; save loop control
	ld	c,(hl)		; BC := DPH
	inc	hl		; ...
	ld	b,(hl)		; ...
	inc	hl		; bump to next DPHTBL entry
	push	hl		; save it
	ld	a,b		; check for
	or	c		; ... zero
	jr	z,initbp2	; if zero, drive not assigned
	ld	a,(bpunit)	; offset of unit in slot
	call	bpfld		; HL := adr of unit
	ld	a,(hl)		; get unit
	ld	(de),a		; save to drive map
	inc	de		; bump to slice
	ld	a,(bpslic)	; offset of slice in slot
	call	bpfld		; HL := adr of slice
	ld	a,(hl)		; get slice
	ld	(de),a		; save to drive map
	dec	de		; back to start of entry
initbp2:
	ld	a,4		; size of drive map entry
	ex	de,hl		; bump DE
	call	addhl		; ... to next
	ex	de,hl		; ... drive map entry
	pop	hl		; recover DPHTBL pointer
	pop	bc		; recover loop control
	djnz	initbp1		; loop as needed
;
 	; return success
	xor	a		; signal success
	ret			; return
;
; Compute address of a BPBIOS drive slot field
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
	ld	a,(hl)		; get current character
	cp	'.'		; check for separator
	jr	nz,process4	; handle unit only spec
	inc	hl		; skip past '.'
	call	getnum		; get number from buffer (slice)
	jp	c,errnum	; abort on overflow
	ld	(slice),a	; save as slice number
	ld	de,drvmap	; setup routine to do assignment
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
	; get device name and device unit
	push	bc		; preserve loop control
	ld	b,BF_DIODEVICE	; get device info, D=device id, E=device unit
	rst	08		; do it
	ld	a,e		; device unit to A
	push	af		; save for later
;
	; build device name in tempstr
	ld	hl,devtbl	; start of device name table
	ld	a,d		; device index
	add	a,a		; word offset
	call	addhl		; lookup, hl is adr of string ptr
	ld	a,(hl)		; dereference
	inc	hl
	ld	h,(hl)		; msb
	ld	l,a		; lsb
;
	; Copy device name to tmpstr
	ld	de,tmpstr	; destination is tempstr
	call	strcpy		; copy to tmpstr
;
	pop	af		; recover device unit
	push	de		; string pointer
	pop	iy		; to IY
	ld	h,0		; msb always 0
	ld	l,a		; device unit to L
	call	bindec		; convert to decimal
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
	push	af		; save it
	call	prtdevu		; print the device name
	pop	af		; restore unit num
	call	prtdecb		; print unit num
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
bootdr2:
	jr	c,bootdr4	; if overflowed, exhaused drives then error
	; bump to next letter in tmp str, by shifing string left in buffer
	ld	hl,tmpstr+1	; copy from +1 in buffer
	ld	a,(hl)		; copy next char for Z check
	ld	de,tmpstr	; copy down to +0 in buffer
	ld	bc,16		; buffer is 16 bytes
	ldir
	or	a		; set flags based on next char
	jr	nz,bootdr1	; loop if character found
bootdr3:
	xor	a		; success
	ret			; finished
bootdr4:
	or	$ff		; failure
	ret			; finished
;
; -------------------------------------------------
; /B=XXX AGORITHMS START HERE
;
; PRESERVE, SKIP 1, JUST LOOP
bootdrp:
	; determine the drive being preserved, calc estimate
	ld	hl,(mapadr)	; address of next map entry in table. Indirect
	ld	a,(hl)		; the unit number of drive being skipped
	call	bootdest	; for unit in A, calc the heap estimate -> DE
	; subtract bytes from estimate, not not checking for overflow
	ld	hl,(heaprem)	; remaing heap estimate
	or	a		; clear carry
	sbc	hl,de		; subtract slice from heap estimate
	ld	(heaprem),hl	; update estimate based on adding slice
	; and skip to next drive
	call	bootinc		; Skip to next drive letter
	ret			; Finished
;
; EXCLUDE / UNASSIGNED / GAP
bootdrx:
	ld	a,$FF		; $FF (unit) signal a drive not assigned
	ld	(unit),a	; set unit
	xor	a		; slice 0
	ld	(slice),a	; save as slice to assign.
	ld	hl,SIZ_DMAP	; heap used is 4 bytes for drvmap entry only
	ld	(slicmem),hl	; save estmate so heap space can be counted
	call	bootadd 	; assign the slice
	ret			; Finished, returning error
;
; EXCLUDE / UNASSIGNED - ALL REMAINING
bootdrz:
	ld	a,$FF		; $FF (unit) signal a drive not assigned
	ld	(unit),a	; set unit
	xor	a		; slice 0
	ld	(slice),a	; save as slice to assign.
	ld	hl,0		; all remainging drives consume 0 bytes
	ld	(slicmem),hl	; save estmate so heap space can be counted
bootdrz1:
	call	bootadd 	; assign the slice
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
	call	bootdest	; calc estimat of unit A store in (sliceem)
	call	bootadd 	; add the boot drive slice
	ret			; Finished, returning error
;
; RAM DRIVE
bootdra:
	ld	a,$FF		; specific mask to include all BITS
	ld	(atrmask),a	; mask for device attributes
	ld	a,%00010101	; specific mask for RAM DRIVE.
	ld	(atrcomp),a	; compare to after mask
	ld	hl,EST_MD	; estimate of heap used. for RAM ROM
	ld	(slicmem),hl	; save estmate so heap space can be counted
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
	ld	hl,EST_MD	; estimate of heap used. for RAM ROM
	ld	(slicmem),hl	; save estmate so heap space can be counted
	call	bootadds	; do single slice assignment
	ret			; Finished, returning error
;
; FLOPPY DRIVE(S)
bootdrf:
	ld	a,%11000000	; device parameters (Removable Floppy)
	ld	(atrmask),a	; mask for device attributes
	ld	(atrcomp),a	; compare to after mask
	ld	hl,EST_FD	; estimate of heap used. for Floppy
	ld	(slicmem),hl	; save estmate so heap space can be counted
	call	bootadds	; do single slice assignment
	ret			; Finished, returning error
;
; SLICES (From Boot Drive Only)
bootdrs:
	; find the boot drive, save unit /slice number
	ld	a,(mapwrk)	; boot drive unit number
	ld	(unit),a	; save as unit number to assign
	ld	hl,EST_HD	; estimate of heap used, for HDD
	ld	(slicmem),hl	; save estmate so heap space can be counted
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
	ld	hl,EST_HD	; estimate of heap used, for HDD
	ld	(slicmem),hl	; save estmate so heap space can be counted
	; count the number of drives matching criteria
	call	bootcnt		; return Drive count in A
	; compute Slices per volume from drv count in A
	call	bootdrh1	; return SPV in A
	ld	(slicec),a	; slice per volume count
	; do the drive assignment
	call	bootaddn	; do the drive assignment
	ret			; Finished returning error
;
; Input A contains device count return SPV (slices per volume) in A
bootdrh1:
	ld	e,a		; divide by by e, the number of devices
	ld	a,(dstdrv)	; next destination drive to map, 0-15
	ld	d,a		; put it in d
	ld	a,16 		; total number of drives
	sub	d		; less assigned = remaining
	; above assumes we have space remaining on heap for all drives
	; ideally should take A=Min( A, (heaprem)/EST_HD ) before division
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
	ld	hl,EST_HD	; estimate of heap used, for HDD
	ld	(slicmem),hl	; save estmate so heap space can be counted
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
; Memory allocation estimates for each device type
;
SIZ_DBUF	.EQU 	128		; actual size of directory buffer
SIZ_DPH		.EQU	20		; actual size of a DPH structure
SIZ_DMAP	.EQU	4		; actual bytes per drvmap entry
;
EST_FIXED	.EQU	SIZ_DPH+SIZ_DMAP ; overhead for all assignments
;
EST_MD		.EQU	EST_FIXED + 24	; estimated size for ram/rom
EST_FD		.EQU	EST_FIXED + 192 ; estimated size for floppy
EST_HD		.EQU	EST_FIXED + 256 ; estimated size hdd (CKS/ALS)
;
; -------------------------------------------------
; /B=XXX - General Purpose Functions
;
; Determine Slice Estimate for Unit in A reg
; storing estimate in (slicmem), and DE
;
bootdest:
	; is it assigned
	ld	c,a		; store unit (passed in A) for hbios call
	ld	de,SIZ_DMAP	; assume unassigned, 4 bytes for drvmap
	cp	$FF		; unassigned?
	jr	z,bootdest2	; finished at this point.
	; check for UNA mode, before calling HBIOS
	ld	a,(unamod)	; get UNA mode flag, and set Flags
	or	a		; if UNA Mode then dont do hbios lookup
	jr	nz,bootdest1	; use worst case scenario (future una call)
	; determine device type by hbios lookup
	ld	b,BF_DIODEVICE  ; get device info
	rst	08		; Note C was set above
	; now work out the bytes to allocate
	ld	a,d		; device type to A
	ld	de,EST_MD	; assume md size
	cp	DIODEV_MD	; ram/rom MD device
	jr	z,bootdest2	; finished at this point
	ld	de,EST_FD	; assume floppy
	cp	DIODEV_FD	; floppy device
	jr	z,bootdest2	; finished at this point
bootdest1:
	ld	de,EST_HD	; otherwise assume HD
bootdest2:
	ld	(slicmem),de
	ret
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
	jr	z,bootadd1	; nothing to check  we are assigning the A: drive
	; perform duplicate check before assignment
	ld	b,a		; B number of entries to check
	ld	hl,mapwrk	; HL point to working drive map table to compare to
	ld	de,unit		; DE comparison, unit/slice are ordered (psudo mapwrk entry)
	call	valid3		; perform a duplicate check (REUSED)
	jr	z,bootinc1	; Z - found a duplicate, exit out
;
bootadd1:
	; check we have enough heap to allocate
	ld	hl,(heaprem)	; remaing heap estimate
	ld	de,(slicmem)	; memory alloc per drive
	or	a		; clear carry
	sbc	hl,de		; subtract slice from heap estimate
	ret	c		; overflow (not enough heap) so abort
	ld	(heaprem),hl	; update estimate based on sub of mem
	; actually assign it.
	ld	hl,(mapadr)	; address of next map entry in table
	ld	a,(unit)	; the unit number
	ld	(hl), a		; write unit number to Table
	inc	hl
	ld	a,(slice)	; the slice
	ld	(hl), a		; write slice to the table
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
; Install the new drive map into CBIOS
;
install:
	ld	a,(bpmod)	; get BPBIOS mode flag
	or	a		; set flags
	jp	nz,instbp	; handle BPBIOS
	ld	a,(cpmver)	; low byte of CP/M version
	cp	$30		; CP/M 3.0?
	jp	nc,instcpm3	; handle CP/M 3.0 or greater
;
	; capture CBIOS snapshot and stack frame for error recovery
	ld	hl,(bioloc)	; start of CBIOS
	ld	de,$1000	; save it here
	ld	bc,(biosiz)	; size of CBIOS
	ldir			; save it
	ld	(xstksav),sp	; save stack frame
	; clear CBIOS buffer area
	ld	hl,(maploc)	; start fill at drive map
	ld	a,(bioend + 1)	; msb of CBIOS end address to A
install1:
	ld	e,0		; fill with null
	ld	(hl),e		; fill next byte
	inc	hl		; point to next byte
	cp	h		; is H == msb of CBIOS end address?
	jr	nz,install1	; if not, loop
;
	; determine the drive map entry count
	ld	hl,mapwrk
	ld	c,0
	ld	b,16
install2:
	ld	a,$FF
	cp	(hl)
	jr	z,install3
	ld	e,c		; remember high water mark
install3:
	inc	hl
	inc	hl
	inc	hl
	inc	hl
	inc	c
	djnz	install2
	inc	e		; convert from max value to count
;
	; record entry count in CBIOS
	ld	hl,(maploc)	; start of map
	dec	hl		; backup to entry count
	ld	(hl),e		; record count
;
	; copy map
	ld	a,e		; A := entry count
	add	a,a		; multiply by size
	add	a,a		; ... of entry (4 bytes)
	ld	c,a		; put in C for count
	ld	b,0		; msb of count is always zero
	ld	hl,mapwrk	; source of copy is work map
	ld	de,(maploc)	; target is CBIOS map loc
	ldir			; do it
;
	; set start of memory allocation heap
	ld	(heaptop),de	; DE has next byte available
;
	; allocate directory buffer
	ld	hl,SIZ_DBUF	; size of directory buffer
	call	alloc		; allocate the space
	jp	c,instovf	; handle overflow error
	ld	(dirbuf),hl	; ... and save in dirbuf
;
dph_init:
;
; iterate through drive map to build dph entries dynamically
;
	; setup for dph build loop
	ld	hl,(maploc)	; point to drive map
	dec	hl		; backup to entry count
	ld	b,(hl)		; loop drvcnt times
	ld	c,0		; drive index
	inc	hl		; bump to start of drive map
;
dph_init1:
	; no DPH if drive not assigned
	ld	a,(hl)
	cp	$FF
	jr	nz,dph_init2
	ld	de,0		; not assigned, use DPH pointer of zero
	jr	dph_init3
;
dph_init2:
	ld	a,(hl)		; unit to A
	push	bc		; save loop control
	push	hl		; save drive map pointer
	ld	hl,SIZ_DPH	; size of a DPH structure
	call	alloc		; allocate space for dph
	jp	c,instovf	; handle overflow error
	push	hl		; save DPH location
	push	hl		; move DPH location
	pop	de		; ... to DE
	call	makdph		; make the DPH, unit in A from above
	pop	de		; restore DPH pointer to DE
	pop	hl		; restore drive map pointer to HL
	pop	bc		; restore loop control
;
dph_init3:
	inc	hl		; bump to slice loc
	inc	hl		; bump to DPH pointer lsb
	ld	(hl),e		; save lsb
	inc	hl		; bump to DPH pointer msb
	ld	(hl),d		; save msb
	inc	hl		; bump to start of next drive map entry
	inc	c		; next drive index
	djnz	dph_init1	; loop as needed
;
	; display free memory
	call	crlf2
	ld	de,indent
	call	prtstr
	ld	hl,(heaplim)	; subtract high water
	ld	de,(heaptop)	; ... from top of cbios
	or	a		; ... with cf clear
	sbc	hl,de		; ... so hl gets bytes free
	call	prtdecw		; print it
	ld	de,msgmem	; add description
	call	prtstr		; and print it
;
#if 0
	call	crlf
	ld	bc,(heaprem)
	call	prthexword
#endif
;
	call	drvrst		; perform BDOS drive reset
;
	xor	a		; signal success
	ret			; done
;
makdph:
;
; make a dph at address in de for dev/unit in a
;
	push	de		; save incoming dph address
;
	ld	c,a		; save incoming dev/unit
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	ld	a,c		; restore incoming dev/unit
	jr	nz,makdphuna	; do UNA mode
	jr	makdphwbw	; do WBW mode
;
makdphuna:	; determine appropriate dpb (WBW mode)
	ld	b,a		; unit num to b
	ld	c,$48		; una func: get disk type
	rst	08		; call una
	ld	a,d		; move disk type to a
;
	; derive dpb address based on disk type
	cp	$40		; ram/rom drive?
	jr	z,makdphuna1	; handle ram/rom drive if so
;	cp	$??		; floppy drive?
;	jr	z,xxxxx		; handle floppy
	ld	e,4		; assume hard disk
	jr	makdph0		; continue
;
makdphuna1:	; handle ram/rom
	ld	c,$45		; una func: get disk info
	ld	de,$9000	; 512 byte buffer *** fix!!! ***
	rst	08		; call una
	bit	7,b		; test ram drive bit
	ld	e,1		; assume rom
	jr	z,makdph0	; not set, rom drive, continue
	ld	e,2		; otherwise, must be ram drive
	jr	makdph0		; continue
;
makdphwbw:	; determine appropriate dpb (WBW mode, unit number in A)
;
	ld	c,a		; unit number to C
	ld	b,BF_DIODEVICE	; HBIOS: Report Device Info
	rst	08		; call HBIOS, return w/ device type in D, physical unit in E
	ld	a,d		; device type to A
	cp	DIODEV_MD	; ram/rom?
	jr	nz,makdph00	; if not, skip ahead to other types
	ld	a,e		; physical unit number to A
	ld	e,MID_MDROM	; assume rom
	cp	$01		; rom?
	jr	z,makdph0	; yes, jump ahead
	ld	e,MID_MDRAM	; otherwise ram
	jr	makdph0		; jump ahead
makdph00:
	ld	e,MID_FD144	; assume floppy
	;cp	DIODEV_FD	; floppy?
	bit	7,c		; floppy?
	jr	nz,makdph0	; yes, jump ahead
	ld	e,MID_RF	; assume ram floppy
	cp	DIODEV_RF	; ram floppy?
	jr	z,makdph0	; yes, jump ahead
	ld	e,MID_HD	; everything else is assumed to be hard disk
	jr	makdph0		; yes, jump ahead
;
makdph0:
	ld	hl,(dpbloc)	; point to start of dpb table in CBIOS
	ld	a,e		; get index of target DPB to A
	add	a,a		; each entry is two bytes
	call	addhl		; add offset for desired DPB address
	ld	e,(hl)		; dereference HL
	inc	hl		; into DE, so DE
	ld	d,(hl)		; has address of target DPB
;
makdph1:
;
	; build the dph
	pop	hl		; hl := start of dph
	ld	a,8		; size of dph reserved area
	call	addhl		; leave it alone (zero filled)
;
	ld	bc,(dirbuf)	; address of dirbuf
	ld	(hl),c		; plug dirbuf
	inc	hl		; ... into dph
	ld	(hl),b		; ... and bump
	inc	hl		; ... to next dph entry
;
	ld	(hl),e		; plug dpb address
	inc	hl		; ... into dph
	ld	(hl),d		; ... and bump
	inc	hl		; ... to next entry
	dec	de		; point
	dec	de		; ... to start
	dec	de		; ... of
	dec	de		; ... dpb
	dec	de		; ... prefix data (cks & als buf sizes)
	call	makdph2		; handle cks buf, then fall thru for als buf
	ret	nz		; bail out on error
;
makdph2:
	; DE = address of CKS or ALS buf to allocate
	; HL = address of field in DPH to get allocated address
	push	hl		; save DPH field ptr
	pop	bc		; into BC
;
	; HL := alloc size, DE bumped
	ex	de,hl
	ld	e,(hl)		; get size to allocate
	inc	hl		; ...
	ld	d,(hl)		; ... into HL
	inc	hl		; and bump DE
	ex	de,hl
;
	; check for size of zero, special case
	ld	a,h		; check to see
	or	l		; ... if hl is zero
	jr	z,makdph3	; if so, jump ahead using hl as address
;
	; allocate memory
	call	alloc		; do the allocation
	jp	c,instovf	; bail out on overflow

makdph3:
	; swap hl and bc
	push	bc		; bc -> (sp)
	ex	(sp),hl		; (sp) -> hl, hl -> (sp)
	pop	bc		; (sp) -> bc
;
	; save allocated address
	ld	(hl),c		; save cks/als buf
	inc	hl		; ... address in
	ld	(hl),b		; ... dph and bump
	inc	hl		; ... to next dph entry
	xor	a		; signal success
	ret
;
;
;
instcpm3:
	; swicth to sysbnk
	ld	a,($FFE0)	; get current bank
	push	af		; save it
	ld	bc,BC_SYSGET_BNKINFO ; HBIOS Get Bank Info
	rst	08		; call HBIOS, E=User Bank
	ld	a,e		; HBIOS User Bank
	call	$FFF3		; HBIOS BNKSEL
;
	; copy drvmap working copy to CP/M 3 drvtbl
	ld	hl,(drvtbl)	; get drvtbl address
	ld	a,(hl)		; deref HL to get DPH0 adr
	inc	hl		; ...
	ld	h,(hl)		; ...
	ld	l,a		; ...
	ld	(dphadr),hl	; save starting dphadr

	ld	hl,(drvtbl)	; get drive table in HL
	ld	de,mapwrk	; DE := working drive map
	ld	b,16
instc1:
	ld	a,(de)		; get unit field of mapwrk
	inc	a		; test for $FF
	jr	nz,instc2	; if used, do copy
	xor	a		; zero accum
	ld	(hl),a		; zero lsb of drvtbl entry adr
	inc	hl		; move to msb
	ld	(hl),a		; zero msb of drvtbl entry adr
	inc	hl		; bump to start of next drvtbl entry
	inc	de		; bump to next mapwrk entry
	inc	de		; ...
	inc	de		; ...
	inc	de		; ...
	jr	instc3		; resume loop without copy
;
instc2:
	push	hl		; save drvtbl entry adr
	push	de		; save mapwrk entry adr
	ld	de,(dphadr)	; get cur dph adr
	ld	(hl),e		; save dph adr to drvtbl
	inc	hl		; ...
	ld	(hl),d		; ...
	ex	de,hl		; dph adr to HL
	pop	de		; restore mapwrk entry adr
	dec	hl		; backup to unit
	dec	hl		; ...
	ld	a,(de)		; get unit from mapwrk
	ld	(hl),a		; put unit into DPH field
	inc	de		; bump to slice field of mapwrk
	inc	hl		; bump to slice field of DPH field
	ld	a,(de)		; get slice from mapwrk
	ld	(hl),a		; put slice into DPH field
;	ld	a,11		; media byte is 11 bytes ahead
;	call	addhl		; bump HL to media byte adr
;	or	$FF		; use $FF to signify media change
;	ld	(hl),a		; set media flag byte
	inc	de		; bump to next mapwrk entry
	inc	de		; ...
	inc	de		; ...
	pop	hl		; back to drvtbl entry
	inc	hl		; bump to
	inc	hl		; ... next drvtbl entry
instc3:
	push	hl		; save drvtbl entry adr
	push	de		; save mapwrk entry adr
	ld	hl,(dphadr)	; get cur dph address
	ld	de,$27		; size of xdph
	add	hl,de		; bump to next dph
	ld	(dphadr),hl	; save it
	pop	de		; recover mapwrk entry adr
	pop	hl		; recover drvtbl entry adr
	djnz	instc1
;
	; switch back to tpabnk
	pop	af		; recover prev bank
	call	$FFF3		; HBIOS BNKSEL
;
	; set SCB drive door open flag
	ld	a,$54		; SCB drive door opened flag
	ld	(scboff),a	; set offset parm
	or	$FF		; SCB operation, $FF = set
	ld	(scbop),a	; set operation parm
	ld	(scbval),a	; set value parm to $FF
	ld	c,$31		; get/set system control block
	ld	de,scbpb	; scb parameter block adr
	call	bdos
;
	call	drvrst		; perform BDOS drive reset
;
	xor	a		; signal success
	ret
;
; Install the new drive map into BPBIOS
;
; Drive slot N is used for drive N.  The HBIOS unit and slice are
; stored in the slot and DPHTBL is updated.  BPBIOS DSKBLD then
; reallocates the ALV/CSV buffers.  Drives that do not fit in the
; buffer space (or are invalid) are removed by DSKBLD.
;
instbp:
	; write out any pending BPBIOS disk write (BIOS FLUSH)
	ld	hl,(bioloc)	; start of BIOS jump table
	ld	de,24 * 3	; offset of FLUSH entry
	add	hl,de		; HL := FLUSH entry
	call	jphl		; do it
;
	; update drive slots and DPHTBL
	ld	hl,(bpslt0)	; DPH of first drive slot
	ld	(dphadr),hl	; save as current slot
	ld	hl,(bpdtbl)	; BPBIOS DPH pointer table
	ld	de,mapwrk	; working drive map
	ld	b,16		; 16 drives
instbp1:
	push	bc		; save loop control
	push	hl		; save DPHTBL entry adr
	ld	bc,(dphadr)	; BC := DPH of slot
	ld	a,(bpunit)	; offset of unit in slot
	call	bpfld		; HL := adr of unit
	ld	a,(de)		; get unit from drive map
	ld	(hl),a		; save it in slot
	push	af		; save unit
	inc	de		; bump to slice
	ld	a,(bpslic)	; offset of slice in slot
	call	bpfld		; HL := adr of slice
	ld	a,(de)		; get slice from drive map
	ld	(hl),a		; save it in slot
	inc	de		; bump
	inc	de		; ... to next
	inc	de		; ... drive map entry
	pop	af		; recover unit
	pop	hl		; recover DPHTBL entry adr
	inc	a		; unit $FF (unassigned)?
	jr	nz,instbp2	; if not, use slot DPH
	ld	bc,0		; else, DPH pointer is zero
instbp2:
	ld	(hl),c		; save DPH pointer
	inc	hl		; ... in DPHTBL
	ld	(hl),b		; ... entry
	inc	hl		; bump to next DPHTBL entry
	push	hl		; save it
	ld	hl,(dphadr)	; current slot DPH
	ld	a,(bpxdsz)	; size of a drive slot
	call	addhl		; bump to next slot
	ld	(dphadr),hl	; save it
	pop	hl		; recover DPHTBL entry adr
	pop	bc		; recover loop control
	djnz	instbp1		; loop as needed
;
	; rebuild BPBIOS disk buffers, A := drives removed
	ld	hl,(bpdskb)	; BPBIOS DSKBLD address
	call	jphl		; do it
	or	a		; any drives removed?
	jr	z,instbp3	; if not, skip ahead
	push	af		; save count
	call	crlf2		; formatting
	ld	de,indent	; indent
	call	prtstr		; ... to look nice
	pop	af		; recover count
	call	prtdecb		; print it
	ld	de,msgdrp	; description
	call	prtstr		; print it
;
instbp3:
	call	drvrst		; perform BDOS drive reset
;
	xor	a		; signal success
	ret
;
; Handle overflow error in installation
;
instovf:
	; restore stack frame and CBIOS image
	ld	sp,(xstksav)	; restore stack frame
	ld	hl,$1000	; start of CBIOS image buffer
	ld	de,(bioloc)	; start of CBIOS
	ld	bc,(biosiz)	; size of CBIOS
	ldir			; restore it
	jp	errovf
;
; Allocate HL bytes from heap
; Return pointer to allocated memory in HL
; On overflow error, C set
;
alloc:
	push	de		; save de so we can use it for work reg
	ld	de,(heaptop)	; get current heap top
	push	de		; and save for return value
	add	hl,de		; add requested space, hl := new heap top
	jr	c,allocx	; test for cpu memory space overflow
	ld	de,(heaplim)	; load de with heap limit
	ex	de,hl		; de=new heaptop, hl=heaplim
	sbc	hl,de		; heaplim - heaptop
	jr	c,allocx	; c set on overflow error
	; allocation succeeded, commit new heaptop
	ld	(heaptop),de	; save new heaptop
allocx:
	pop	hl		; return value to hl
	pop	de		; recover de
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
	xor	a		; signal OK
	ret			; done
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
	ld	de,udevide	; assume IDE
	cp	$41		; IDE?
	jr	z,drvmapu1	; do compare
	ld	de,udevppide	; assume PPIDE
	cp	$42		; PPIDE?
	jr	z,drvmapu1	; do compare
	ld	de,udevsd	; assume SD
	cp	$43		; SD?
	jr	z,drvmapu1	; do compare
	ld	de,udevdsd	; assume DSD
	cp	$44		; DSD?
	jr	z,drvmapu1	; do compare
	jp	errdev		; error, invalid device name
;
drvmapu0:
	; handle RAM/ROM
	ld	a,(unit)	; get unit specified
	ld	b,a		; unit num to B
	ld	c,$45		; UNA func: get disk info
	ld	de,$9000	; 512 byte buffer *** FIX!!! ***
	rst	08		; call UNA
	bit	7,b		; test RAM drive bit
	ld	de,udevrom	; assume ROM
	jr	z,drvmapu1	; do compare
	ld	de,udevram	; assume RAM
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
	ld	e,a		; stash incoming device num in E
	ld	a,(unamod)	; get UNA mode flag
	or	a		; set flags
	ld	a,e		; put device num back
	jr	nz,prtdevu	; print device in UNA mode
	ld	b,BF_DIODEVICE	; hbios func: diodevice
	ld	c,a		; unit to C
	rst	08		; call hbios, D := device, E := unit
	push	de		; save results
	ld	a,d		; device to A
	and	$1F		; mask out undesired bits
	push	hl		; save HL
	add	a,a		; multiple A by two for word table
	ld	hl,devtbl	; point to start of device name table
	call	addhl		; add A to hl to point to table entry
	ld	a,(hl)		; dereference hl to loc of device name string
	inc	hl		;   ...
	ld	d,(hl)		;   ...
	ld	e,a		;   ...
	call	prtstr		; print the device nmemonic
	pop	hl		; restore HL
	pop	de		; get device/unit data back
	ld	a,e		; device id to a
	call	prtdecb		; print it
	ret			; done
;
prtdevu:
	push	bc
	push	de
	push	hl
;
	; UNA mode version of print device
	ld	b,a		; B := unit num
	push	bc		; save for later
	ld	c,$48		; UNA func: get disk type
	rst	08		; call UNA
	ld	a,d		; disk type to A
	pop	bc		; get unit num back in C
;
	; pick string based on disk type
	cp	$40		; RAM/ROM?
	jr	z,prtdevu1	; if so, handle it
	cp	$41		; IDE?
	ld	de,udevide	; load string
	jr	z,prtdevu2	; if IDE, print and return
	cp	$42		; PPIDE?
	ld	de,udevppide	; load string
	jr	z,prtdevu2	; if PPIDE, print and return
	cp	$43		; SD?
	ld	de,udevsd	; load string
	jr	z,prtdevu2	; if SD, print and return
	cp	$44		; DSD?
	ld	de,udevdsd	; load string
	jr	z,prtdevu2	; if DSD, print and return
	ld	de,udevunk	; load string for unknown
	jr	prtdevu2	; and print it
;
prtdevu1:
	; handle RAM/ROM
	push	bc		; save unit num
	ld	c,$45		; UNA func: get disk info
	ld	de,$9000	; 512 byte buffer *** FIX!!! ***
	rst	08		; call UNA
	bit	7,b		; test RAM drive bit
	pop	bc		; restore unit num
	ld	de,udevrom	; load string
	jr	z,prtdevu2	; print and return
	ld	de,udevram	; load string
	jr	prtdevu2	; print and return
;
prtdevu2:
	call	prtstr		; print the device nmemonic
	ld	a,b		; get the unit num back
	call	prtdecb		; append it
	pop	hl
	pop	de
	pop	bc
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
; Routine to call CPM3 BIOS routines via BDOS
; function 50.
;
xbios:
	ld	(biofnc),a	; set BIOS function
	ld	c,50		; direct BIOS call function
	ld	(dereg),de	; set DE parm
	ld	de,biospb	; BIOS parameter block
	jp	bdos		; invoke BDOS
;
biospb:
biofnc	.db	0		; BIOS function
areg	.db	0		; A register
bcreg	.dw	0		; BC register
dereg	.dw	0		; DE register
hlreg	.dw	0		; HL register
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
errovf:	; CBIOS disk buffer overflow
	ld	de,msgovf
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
bioend	.dw	0		; CBIOS ending address
biosiz	.dw	0		; CBIOS size (in bytes)
maploc	.dw	0		; location of CBIOS drive map table
dpbloc	.dw	0		; location of CBIOS DPB map table
cpmver	.dw	0		; CP/M version
drvtbl	.dw	0		; CP/M 3 drive table address
dphadr	.dw	0		; CP/M 3 working value for DPH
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
slicmem	.dw	280		; memory to allocate to next slice assigment
;
col	.db	0		; current screen column
;
unamod	.db	0		; $FF indicates UNA UBIOS active
bpmod	.db	0		; $FF indicates BPBIOS active
modcnt	.db	0		; count of drive map modifications
;
; Local copy of BPBIOS extension block (after the version byte)
;
bpxdat:
bpdtbl	.dw	0		; DPH pointer table (DPHTBL)
bpslt0	.dw	0		; DPH address of first drive slot
bpxdsz	.db	0		; size of a drive slot
bpndrv	.db	0		; number of drive slots
bpunit	.db	0		; offset of HBIOS unit from DPH (signed)
bpslic	.db	0		; offset of HBIOS slice from DPH (signed)
bpdskb	.dw	0		; DSKBLD routine address
bpxsiz	.equ	$ - bpxdat	; size of extension block data
;
srcptr	.dw	0		; source pointer for copy
dstptr	.dw	0		; destination pointer for copy
tmpent	.fill	4,0		; space to save a table entry
tmpstr	.fill	17,0		; temporary string of up to 16 chars, zero term
namestr	.fill	17,0		; storage for a device name string of up to 16 chars, zero term
;
heaptop	.dw	0		; current address of top of heap memory
heaplim	.dw	0		; heap limit address
heaprem	.dw	$7FFF		; estimate of heap remaining, (before allocate)
;
dirbuf	.dw	0		; directory buffer location
;
scbpb:	; BDOS SCB get/set parm block
scboff	.db	$54		; media open door flag
scbop	.db	$FF		; set a byte
scbval	.dw	$FF		; value to set
;
mapwrk	.fill	(4 * 16),$FF	; working copy of drive map
mapadr	.dw	mapwrk		; working pointer into mapwrk used by /B=
;
devtbl:				; device table
	.dw	dev00, dev01, dev02, dev03
	.dw	dev04, dev05, dev06, dev07
	.dw	dev08, dev09, dev10, dev11
	.dw	dev12, dev13, dev14, dev15
	.dw	dev16, dev17, dev18, dev19
;
devunk	.db	"?",0
dev00	.db	"MD",0
dev01	.db	"FD",0
dev02	.db	"RAMF",0
dev03	.db	"IDE",0
dev04	.db	"ATAPI",0
dev05	.db	"PPIDE",0
dev06	.db	"SD",0
dev07	.db	"PRPSD",0
dev08	.db	"PPPSD",0
dev09	.db	"HDSK",0
dev10	.db	"PPA",0
dev11	.db	"IMM",0
dev12	.db	"SYQ",0
dev13	.db	"CHUSB",0
dev14	.db	"CHSD",0
dev15	.db	"USB",0
dev16	.db	"ESPSD",0
dev17	.db	"SCSI",0
dev18	.db	"I2CEE",0
dev19	.equ	devunk
;
devcnt	.equ	20		; 19 device types defined
;
udevram		.db	"RAM",0
udevrom		.db	"ROM",0
udevide		.db	"IDE",0
udevppide	.db	"PPIDE",0
udevsd		.db	"SD",0
udevdsd		.db	"DSD",0
udevunk		.db	"UNK",0
;
stksav	.dw	0		; stack pointer saved at start
xstksav	.dw	0		; temp stack save for error recovery
	.fill	stksiz,0	; stack
stack	.equ	$		; stack top
;
; Messages
;
indent	.db	"   ",0
msgban1	.db	"ASSIGN v2.8 for RomWBW CP/M ",0
msg22	.db	"2.2",0
msg3	.db	"3",0
msgbp	.db	"2.2 (BPBIOS)",0
msbban2	.db	", 04-Dec-2026",0
msghb	.db	" (HBIOS Mode)",0
msgub	.db	" (UBIOS Mode)",0
msgban3	.db	"Copyright 2026, Wayne Warthen, GNU GPL v3",0
msguse	.db	"Usage: ASSIGN D:[=[{D:|<device>[<unitnum>]:[<slicenum>]|<unit>.<slice>]}][,...]",13,10
	.db	"  ex. ASSIGN           (display all active assignments)",13,10
	.db	"      ASSIGN /?        (display version and usage)",13,10
	.db	"      ASSIGN /L        (display all known devices)",13,10
	.db	"      ASSIGN /B=OPTS   (perform assignment based on options)",13,10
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
msgovf	.db	"Disk buffer exceeded in CBIOS, aborted",0
msgtyp	.db	"Only hard drive devices can be reassigned",0
msgint	.db	"Multiple drive letters reference one filesystem, aborting!",0
msgnoa	.db	"Drive A: is unassigned, aborting!",0
msgdos	.db	"DOS error, return code=0x",0
msgmem	.db	" Disk Buffer Bytes Free",0
msgdrp	.db	" drive(s) unassigned, not enough disk buffer space",0
msgasn	.db	"\r\n   Device:Slice     Unit.Slice"
	.db	"\r\n   ---------------  ----------",0
msglst	.db	"\r\n   Unit        Device"
	.db	"\r\n   ----------  ------------",0
;
modsize	.equ	$ - start
;
	.end
