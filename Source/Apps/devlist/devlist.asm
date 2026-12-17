;===============================================================================
; DEVLIST - Display table of registered HBIOS devices
;
;===============================================================================
;
; This application is built in two forms:
;  - A ROM-based callable routine invoked by HBIOS (define HBIOS)
;  - A standalone CP/M application (define CPM)
;
; UNA is not supported
;_______________________________________________________________________________
;
; Change Log:
;   2025-06-30 [MAP] Initial Release copied from HBIOS.ASM
;   2025-08-09 [WBW] Add support for ESPSD driver
;   2025-12-10 [WBW] Add support for SCSI driver
;   2026-12-11 [WBW] Disk device names come from the HBIOS driver tags
;   2026-12-13 [WBW] All device names come from the HBIOS driver tags
;______________________________________________________________________________
;
; To Do:
;
;===============================================================================

;===============================================================================
; Definitions
;===============================================================================

stksiz	.equ	$80		; Working stack size (prtdec32 recursion)

restart	.equ	$0000		; CP/M restart vector
bdos	.equ	$0005		; BDOS invocation vector
bnksel	.equ	$FFF3		; HBIOS bank select vector

stamp	.equ	$40		; loc of RomWBW CBIOS/BPBIOS zero page stamp

cr	.equ	13		; carriage return char
lf	.equ	10		; line feed char

col_unit	.equ	0
col_device	.equ	12
col_type	.equ	24
col_config	.equ	42

;#define	DEBUG

;===============================================================================
; Code Section
;===============================================================================
;
; Configure code origin for standard CPM application or HBIOS
; loadable module.

cfgcnt	.equ	0

#ifdef CPM
	.echo "Building DevList as CP/M application\n"

  #include "../../HBIOS/layout.inc"	; HBIOS ROM Layout
  #include "../../HBIOS/hbios.inc"	; Standard HBIOS constants
  
cfgcnt	.set	cfgcnt + 1

	.org	$100
#endif

#ifdef HBIOS
	.echo "Building DevList as HBIOS extension module\n"

  #include "std.asm"			; Standard HBIOS constants

cfgcnt	.set	cfgcnt + 1

	.org	DEV_LOC
#endif

#if (cfgcnt != 1)
	!!! Define exactly one of CPM or HBIOS
#endif

;
; If built as a CPM application, use a private stack
;
#ifdef CPM
	; setup stack (save old value)
	ld	(stksav),sp	; save stack
	ld	sp,stack	; set new stack

	call	main		; do the real work

	ld	sp,(stksav)	; restore stack
	ret			; return to CP/M w/o restart
#endif

;
; Main processing
;
main:

#ifdef CPM
	call	crlf
#else
	call	crlf2
#endif
	ld	de,str_hdr
	call	prtstr

	; Character devices
	ld	c,BF_SYSGET_CIOCNT	; char device count subfunc
	ld	de,str_name_char	; char string
	ld	hl,prt_char		; char device print routine
	call	prt_cat			; handle categort

	; Disk devices
	ld	c,BF_SYSGET_DIOCNT	; disk device count subfunc
	ld	de,str_name_disk	; disk string
	ld	hl,prt_disk		; disk device print routine
	call	prt_cat			; handle categort

	; Video devices
	ld	c,BF_SYSGET_VDACNT	; video device count subfunc
	ld	de,str_name_vid		; video string
	ld	hl,prt_vid		; video device print routine
	call	prt_cat			; handle categort

	; Keyboard devicese
	ld	c,BF_SYSGET_KBDCNT	; keyboard device count subfunc
	ld	de,str_name_kbd		; keyboard string
	ld	hl,prt_kbd		; keyboard device print routine
	call	prt_cat			; handle categort

	; Sound devices
	ld	c,BF_SYSGET_SNDCNT	; sound device count subfunc
	ld	de,str_name_snd		; sound string
	ld	hl,prt_snd		; sound device print routine
	call	prt_cat			; handle categort

#ifdef CPM
	call	crlf
#endif

	ret

;			 0	   1	     2	       3	 4	   5	     6	       7
;			 01234567890123456789012345678901234567890123456789012345678901234567890123456789
str_hdr		.db	"Unit        Device      Type              Capacity/Mode\r\n"
		.db	"----------  ----------  ----------------  --------------------", 0


str_name_char	.db	"Char",0
str_name_disk	.db	"Disk",0
str_name_vid	.db	"Video",0
str_name_kbd	.db	"Keyboard",0
str_name_snd	.db	"Sound",0

str_unk		.db	"???",0

;
; Print entire category of devices.
; Entry: C=HBIOS device count function
;        HL=device specific print routine
;
; The first column of the table is printed here, then the
; device specific routine is called to print the remaining columns.
;
prt_cat:
	push	de
	push	hl
	ld	b,BF_SYSGET		; HBIOS func: system info get
	rst	08			; E := unit count
	ld	b,e			; move to B for loop count
	ld	a,e			; move to accum
	pop	hl
	pop	de
	or	a			; zero?
	ret	z			; if none, just return
	ld	c,0			; C will be unit index
prt_cat1:
	call	crlf			; start a new line
	call	prtstr			; print device type name
	call	prtsp			; separator
	ld	a,c			; device unit number to A
	call	prtdec8			; print device unit number
	push	bc			; save loop control
	push	de			; save device name string ptr
	push	hl			; save device print routine
	call	jphl			; call the routine passed in HL, unit still in A
	pop	hl			; recover device print routine
	pop	de			; recover device name string
	pop	bc			; restore loop control
	inc	c			; bump unit index
	djnz	prt_cat1		; loop thru all devices
	ret

;===============================================================================
; Character Device Listing
;===============================================================================
;
; Print remaining character device columns
; A=HBIOS unit
;
prt_char:
	push	bc			; save HBIOS unit number
	ld	bc,BC_SYSGET_CIOTAG	; CIO get tag function
	call	prt_tag			; print device tag
	pop	bc			; recover HBIOS unit number

	push	bc			; save HBIOS unit number
	ld	b,BF_CIODEVICE		; HBIOS func: CIODEVICE
	rst	08			; get device info
	ld	a,c			; attributes to A
	pop	bc			; recover HBIOS unit number

	push	bc			; save HBIOS unit number
	push	af			; save attributes value (A)
	call	prt_char_type		; print type field
	pop	af			; recover attributes (A)
	pop	bc			; recover HBIOS unit number

	call	prt_char_config		; print device configuration

	ret

;
; Print character device type field
; Entry: A=char device attribute byte
;
prt_char_type:
	ld	b,col_type		; cursor to type column
	call	pad

	rlca				; isolate
	rlca				; ... two high order
	and	%00000011		; ... bits
	ld	de,lst_char_types	; point to char types list
	call	prtitem			; print item from list
	ret

lst_char_types:	; Character device type list
	.db	"RS-232",0
	.db	"Parallel",0
	.db	"Terminal",0
	.db	"Video Term",0,0

;
; Print character device configuration
; Entry: A=char device attribute byte, C=HBIOS Char Unit
;
prt_char_config:
	ld	b,col_config		; cursor to config column
	call	pad

	; query character device config
	push	af
	push	bc
	ld	b,BF_CIOQUERY
	rst	08			; DE=char device config
	pop	bc
	pop	af
	
	; branch to port type specific routine
	and	%11000000		; isolate port type of attribute
	or	a			; 00=Serial RS-232
	jr	z,prt_char_ser		; print serial config
	cp	%01000000		; 01=Parallel
	jr	z,prt_char_par		; print parallel config
	cp	%10000000		; 10=Terminal
	jr	z,prt_char_term		; print terminal config
	cp	%11000000		; 11=Video Terminal
	jr	z,prt_char_vterm	; print video terminal config
	ret

;
; Print character serial config
; Entry: DE=Char Device Config
;
prt_char_ser:
	; check for undefined
	ld	a,d			; test for $ffff
	and	e
	inc	a			; set z if DE == $ffff
	jp	z,prtundef		; handle no config defined

	; print baud rate
	push	de			; preserve config
	ld	a,d			; first byte to A
	and	$1f			; isolate encoded baud rate
	ld	l,a			; put in l
	ld	h,0			; H is always zero
	ld	de,75			; baud rate decode constant
	call	DECODE			; DE:HL := baud rate
	call	prtdec32		; print baud rate
	pop	de			; restore de

	; print data bits
	push	de			; preserve de
	call	prtcomma		; formatting
	ld	a,e			; get config byte
	and	$03			; isolate data bits value
	add	a,'5'			; convert to character
	call	prtchr			; and print
	pop	de			; restore DE

	; print parity
	push	de			; preserve DE
	call	prtcomma		; formatting
	ld	a,e			; get config byte
	rrca				; shift relevant bits
	rrca				; ...
	rrca				; ...
	and	$07			; and isolate data bits value
	ld	hl,str_parmap		; character lookup table
	call	addhla			; apply offset
	ld	a,(hl)			; get character
	call	prtchr			; and print
	pop	de			; restore DE

	; print stop bits
	call	prtcomma		; formatting
	ld	a,e			; get config byte
	rrca				; shift relevant bits
	rrca				; ...
	and	$01			; and isolate data bits value
	add	a,'1'			; make it a character
	call	prtchr			; and print

	ret

str_parmap	.db	"NONENMNS"

;
; Print character parallel config
; Entry: DE=Char Device Config
;
prt_char_par:
	jp	prtundef		; nothing to print for this

;
; Print character terminal config
; Entry: DE=Char Device Config
;
prt_char_term:
	jp	prtundef		; nothing to print for this

;
; Print character video terminal config
; Entry: DE=Char Device Config
;
prt_char_vterm:
	call	prtstrd			; print leader
	.db	"Video=",0
	ld	a,d			; video unit num
	call	prt_char_vterm1		; print it
	
	call	prtstrd			; print leader
	.db	",Keyboard=",0
	ld	a,e			; keyboard unit num
	jp	prt_char_vterm1		; print it and return

prt_char_vterm1:
	cp	$ff			; unassigned?
	jp	z,prtundef		; if so, print "--"
	jp	prtdec8			; else print unit num

;===============================================================================
; Disk Device Listing
;===============================================================================
;
; Print remaining disk device columns
;
prt_disk:
	push	bc			; save HBIOS unit number
	ld	bc,BC_SYSGET_DIOTAG	; get disk device tag
	call	prt_tag			; ... and print it
	pop	bc			; recover HBIOS unit number

	push	bc			; save HBIOS unit num (C)
	ld	b,BF_DIODEVICE		; HBIOS func: DIODEVICE
	rst	08			; get device info
	ld	a,c			; attributes to A
	pop	bc			; restore HBIOS unit num (C)
	ld	b,a			; attributes to B

	push	bc			; save attributes/HBIOS unit num
	call	prt_disk_type		; print type field
	pop	bc			; restore attributes/HBIOS unit num

	call	prt_disk_config		; print config field

	ret

;
; Print disk device type field
; Entry: B=disk device attribute byte, C=HBIOS Unit number
;
prt_disk_type:
	ld	a,b			; attributes to A

	ld	b,col_type		; type column
	call	pad			; align cursor

	bit	7,a			; floppy?
	ld	de,str_floppy		; preset string
	jp	nz,prtstr		; is floppy, print and done

	and	$0F			; isolate low 4 bits
	ld	de,lst_disk_types	; point to disk types list
	jp	prtitem			; print item from list

str_floppy	.db	"Floppy Disk",0

lst_disk_types:	; Disk type list
	.db	"Hard Disk",0
	.db	"CompactFlash",0
	.db	"SD Card",0
	.db	"USB Drive",0
	.db	"ROM Disk",0
	.db	"RAM Disk",0
	.db	"Flash ROM",0
	.db	"RAM Floppy",0
	.db	"CD-ROM",0
	.db	"Cartridge",0
	.db	"SCSI",0
	.db	"UFI",0
	.db	"???",0
	.db	"EEPROM",0,0

;
; Print disk device configuration
; Entry: B=disk device attribute byte, C=HBIOS Disk Unit
;
prt_disk_config:
	push	bc			; save attributes/unit number
	ld	b,col_config		; config column
	call	pad			; align cursor
	pop	bc			; restore attributes/unit number

	ld	a,b			; attributes to A
	bit	7,a			; floppy?
	jr	nz,prt_disk_fd		; handle floppy

	push	bc			; save attributes/unit number
	ld	b,BF_DIOCAP		; HBIOS Func: get capacity
	rst	08			; do it, DE:HL = capacity
	pop	bc			; restore attributes/unit number
	jp	nz,prtundef		; handle media undefined

	ld	a,b			; attributes to A
	and	$0F			; isolate type bits
	cp	4			; rom disk?
	jr	z,prt_disk_md		; handle it
	cp	5			; ram disk?
	jr	z,prt_disk_md		; handle it
	cp	6			; flash disk?
	jr	z,prt_disk_md		; handle it
	cp	13			; eeprom disk?
	jr	z,prt_disk_md		; handle it

	jr	prt_disk_hd		; otherwise, hard disk

;
; Print memory disk config
; Entry: B=attributes, DE:HL=Disk device capacity
;
prt_disk_md:
	res	7,d			; clear LBA bit
	ld	b,1			; 1 bit shift to convert blocks --> KB
	call	srl32			; right shift
	call	prtdec32		; print dword in decimal
	call	prtstrd			; print suffix
	.db	"KB",0
	call	prtstrd			; print suffix
	.db	",LBA",0		; indicate LBA addressing
	ret				; done

;
; Print floppy disk config
; Entry: B=attributes
;
prt_disk_fd:
	; form factor
	ld	a,b			; attributes to A
	and	%00011000		; isolate form factor
	rrca				; shift
	rrca
	rrca
	ld	de,lst_fd_ff		; point to list
	call	prtitem			; print indexed item

	; sides
	ld	a,b			; attributes to A
	and	%00000100		; isolate sides
	rrca				; shift
	rrca
	ld	de,lst_fd_sid		; point to list
	call	prtitem			; print indexed item

	; density
	ld	a,b			; attributes to A
	and	%00000011		; isolate density
	ld	de,lst_fd_den		; point to list
	call	prtitem			; print indexed item

	call	prtstrd			; CHS addressing
	.db	",CHS",0

	ret

lst_fd_ff:	; Form factor list
	.db	"8\",",0
	.db	"5.25\",",0
	.db	"3.5\",",0
	.db	"Other,",0,0

lst_fd_sid:	; Sides list
	.db	"SS/",0
	.db	"DS/",0,0

lst_fd_den:	; Density list
	.db	"SD",0
	.db	"DD",0
	.db	"HD",0
	.db	"ED",0,0

;
; Print hard disk config
; Entry: B=attributes, DE:HL=Disk device capacity
;
prt_disk_hd:
	res	7,d			; clear LBA bit
	ld	b,11			; 11 bit shift to convert blocks --> MB
	call	srl32			; right shift
	call	prtdec32		; print dword in decimal
	call	prtstrd			; print suffix
	.db	"MB",0
	call	prtstrd			; LBA addressing
	.db	",LBA",0
	ret				; done

;===============================================================================
; Video Device Listing
;===============================================================================
;
; Print remaining video device columns
;
prt_vid:
	push	bc			; save HBIOS unit number
	ld	bc,BC_SYSGET_VDATAG	; get video device tag
	call	prt_tag			; ... and print it
	pop	bc			; recover HBIOS unit number


	push	bc			; save HBIOS unit number
	call	prt_vid_type		; print type column
	pop	bc			; recover HBIOS unit number
	
	call	prt_vid_config		; print config column
	
	ret

;
; Print video device type field
; Entry: C=HBIOS Video Unit
;
prt_vid_type:
	ld	b,col_type		; type column
	call	pad			; align cursor

	call	prtstrd			; always a CRT, say so
	.db	"CRT",0

	ret

;
; Print video device configuration
; Entry: C=HBIOS Video Unit
;
prt_vid_config:
	ld	b,col_config		; config column
	call	pad			; align cursor

	call	prtstrd			; prefix string
	.db	"Text,",0

	ld	b,BF_VDAQRY		; HBIOS Func: video query
	ld	hl,0			; no font bitmap buffer
	rst	08			; do it, D=rows, E=cols
	ld	a,e			; cols to A
	call	prtdec8			; print it
	ld	a,'x'			; formatting
	call	prtchr
	ld	a,d			; rows to A
	call	prtdec8			; print it
	ret

;===============================================================================
; Keyboard Device Listing
;===============================================================================
;
; Print remaining keyboard device columns
;
prt_kbd:
	push	bc			; save HBIOS unit number
	ld	bc,BC_SYSGET_KBDTAG	; get keyboard device tag
	call	prt_tag			; ... and print it
	pop	bc			; recover HBIOS unit number

	push	bc			; save HBIOS unit number
	call	prt_kbd_type		; print type column
	pop	bc			; recover HBIOS unit number
	
	call	prt_kbd_config		; print config column
	
	ret

;
; Print keyboard device type field
; Entry: C=HBIOS Keyboard Unit
;
prt_kbd_type:
	ld	b,col_type		; type column
	call	pad			; align cursor

	call	prtstrd			; always a Keyboard
	.db	"Keyboard",0

	ret

;
; Print keyboard device configuration
; Entry: C=HBIOS Keyboard Unit
;
prt_kbd_config:
	ld	b,col_config
	call	pad

	jp	prtundef		; nothing to print here

;===============================================================================
; Sound Device Listing
;===============================================================================
;
; Print remaining sound device columns
;
prt_snd:
	push	bc			; save HBIOS unit number
	ld	bc,BC_SYSGET_SNDTAG	; get sound device tag
	call	prt_tag			; ... and print it
	pop	bc			; recover HBIOS unit number

	push	bc			; save HBIOS unit number
	call	prt_snd_type		; print type column
	pop	bc			; recover HBIOS unit number
	
	call	prt_snd_config		; print config column
	
	ret

;
; Print sound device type field
; Entry: C=HBIOS Sound Unit
;
prt_snd_type:
	ld	b,col_type		; type column
	call	pad			; align cursor

	ld	b,BF_SNDQUERY		; sound query function
	ld	e,BF_SNDQ_DEV		; device sub-function
	rst	08			; B=device

	ld	a,b			; device to A
	ld	de,lst_snd_types	; point to list
	call	prtitem			; print item

	ret

lst_snd_types:	; Sound device types
	.db	"SN76489",0
	.db	"AY-3-8910",0
	.db	"I/O PORT",0
	.db	"YM2612",0
	.db	"SAA1099",0,0

;
; Print sound device configuration
; Entry: C=HBIOS Sound Unit
;
prt_snd_config:
	ld	b,col_config		; config column
	call	pad			; align cursor

	ld	b,BF_SNDQUERY		; sound query function
	ld	e,BF_SNDQ_CHCNT		; channel count subfunction
	rst	08			; B/C=left/right channel count

	ld	a,b			; left count to A
	call	prtdec8			; print it
	ld	a,'+'			; formatting
	call	prtchr
	ld	a,c			; right count to A
	call	prtdec8			; print it

	call	prtstrd			; print suffix
	.db	" CHANNELS",0
	
	ret

;===============================================================================
; Utility Functions
;===============================================================================

;
; Print a device tag
;   A:  unit number
;   BC: hbios sysget tag function (BC_SYSGET_XXXTAG)
;
prt_tag:
	push	bc			; save function ptr
	ld	b,col_device			; move to column 12
	call	pad			; do it
	pop	bc			; restore function ptr
	ld	e,a			; HBIOS unit to E
	ld	hl,tagbuf		; buffer for tag
	rst	08			; call HBIOS
	ld	de,tagbuf		; tag string
	or	a			; success?
	jr	z,prt_tag1		; if ok, skip ahead
	ld	de,str_unk		; else set to unknown
prt_tag1:
	call	prtstr			; print it
	ld	a,':'			; colon
	call	prtchr			; print it
	ret

;
; Print character in A.
; Screen column position is maintained in col.
; The only control characters handled are CR and LF.
; No registers modified.
;
prtchr:
	push	af		; save registers
	push	bc
	push	de
	push	hl

	push	af

#ifdef CPM
	; print the character via BDOS
	ld	e,a		; character to print in E
	ld	c,$02		; BDOS function to output a character
	call	bdos		; do it
#endif

#ifdef HBIOS
	; Print character via HBIOS console
	ld	e,a		; output char to E
	ld	c,CIO_CONSOLE	; output to current HBIOS console
	ld	b,BF_CIOOUT	; HBIOS func: output char
	rst	08		; HBIOS outputs character
#endif

	pop	af

	; update current screen column
	ld	hl,col		; hl points to col value
	cp	cr		; carriage return?
	jr	z,prtchr1	; handle cr
	cp	lf		; linefeed?
	jr	z,prtchr2	; ignore linefeed
	inc	(hl)		; else inc col
	jr	prtchr2		; and continue
prtchr1:
	xor	a		; zero to A
	ld	(hl),a		; append NUL terminator
prtchr2:
	pop	hl		; restore registers
	pop	de
	pop	bc
	pop	af
	ret

prtsp:
	; shortcut to print a space preserving all regs
	push	af		; save af
	ld	a,' '		; load dot char
	call	prtchr		; print it
	pop	af		; restore af
	ret			; done

prtcomma:
	; shortcut to print a comma preserving all regs
	push	af		; save af
	ld	a,','		; load dot char
	call	prtchr		; print it
	pop	af		; restore af
	ret			; done

prtundef:
	; shortcut to print "--" for undefined
	push	af		; save af
	ld	a,'-'		; load dash char
	call	prtchr		; print it
	call	prtchr		; ... twice
	pop	af		; restore af
	ret			; done

;
; Print a string direct: referenced by pointer at top of stack
; String must be terminated by NUL
; Usage:
;   call prtstrd
;   .db  "hello",0
;
prtstrd:
	ex	(sp),hl		; save HL, string address to HL
	push	af		; save AF

prtstrd1:
	ld	a,(hl)		; next char
	inc	hl		; bump past it (and past the null at end)
	or	a		; null?
	jr	z,prtstrd2	; done if so
	call	prtchr		; print it
	jr	prtstrd1	; loop
prtstrd2:
	pop	af		; recover AF
	ex	(sp),hl		; recover HL, new return address to TOS
	ret

;
; Print a zero terminated string at (DE) without destroying any registers
;
prtstr:
	push	de		; save DE
;
prtstr1:
	ld	a,(de)		; get next char
	or	a		; NUL?
	jr	z,prtstr2	; done if so
	call	prtchr		; print char
	inc	de		; bump ptr
	jr	prtstr1		; loop
;
prtstr2:
	pop	de		; restore registers
	ret
;
; Print a string from a list of NUL separated items
; Entry: DE=list address, A=index
; Uses: AF, BC, DE
; Two NULs indicate the end of the list.  This means that
; all items must contain at least 1 real character and
; NULs cannot be imbedded in list items.
;
prtitem:
	ld	c,0		; init item idx
	ld	b,a		; B=desire item
	
prtitem1:
	; A list item that starts with a NUL signifies the
	; end of the list was reached.
	ld	a,(de)		; get current char
	or	a		; check for NUL
	jr	z,prtitem3	; if so, handle it

	ld	a,c		; get current item idx
	cp	b		; compare with desired
	jp	z,prtstr	; if equal, print string

prtitem2:
	; find next item
	ld	a,(de)		; get cur char
	inc	de
	or	a		; NUL separator
	jr	nz,prtitem2	; loop thru item
	inc	c		; bump item idx
	jr	prtitem1	; and check it

prtitem3:
	ld	de,str_unk	; load unknown string pointer
	jp	prtstr		; ... and print it
;
; Pad output with blanks to column specified in B
;
pad:
	push	af		; save registers
	push	bc
pad1:
	ld	a,(col)		; get current col
	cp	b		; compare to target
	jr	nc,pad2		; if >= target, done
	call	prtsp		; print another space char
	jr	pad1		; and loop
pad2:
	pop	bc		; recover registers
	pop	af
	ret

;
; Shift DE:HL by B bits
;
srl32:
	; rotate right 32 bits, high order bits become zero
	srl	d
	rr	e
	rr	h
	rr	l
	djnz	srl32
	ret

;
; Print A (prtdec8) or DE:HL (prtdec32) in decimal, no leading zeroes.
; All registers preserved.
;
prtdec8:
	push	de
	push	hl
	ld	l,a		; DE:HL := A
	ld	h,0
	ld	d,h
	ld	e,h
	call	prtdec32
	pop	hl
	pop	de
	ret
;
prtdec32:
	push	af
	push	bc
	push	de
	push	hl
	call	prtdec1
	pop	hl
	pop	de
	pop	bc
	pop	af
	ret
;
; Divide DE:HL by 10 and print the remainder as the last digit, after
; first calling itself to print the quotient if it is not zero.  Uses
; up to 4 bytes of stack per digit (40 bytes for 10 digits).
;
prtdec1:
	; DE:HL := DE:HL / 10, A := remainder
	ld	b,32		; 32 bits
	xor	a		; remainder := 0
prtdec2:
	add	hl,hl		; shift DE:HL left
	rl	e		; ...
	rl	d		; ... high bit into carry
	rla			; ... and into remainder
	cp	10		; remainder >= 10?
	jr	c,prtdec3	; if not, quotient bit is 0
	sub	10		; else subtract 10
	inc	l		; ... and set quotient bit
prtdec3:
	djnz	prtdec2		; loop for all bits
	push	af		; save this digit
	ld	a,h		; quotient zero?
	or	l
	or	d
	or	e
	call	nz,prtdec1	; if not, print higher digits first
	pop	af		; recover digit
	add	a,'0'		; make it ASCII
	jp	prtchr		; print it and return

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
; Add the value in A to HL (HL := HL + A)
;
addhla:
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
;===============================================================================
; Additional Code Modules
;===============================================================================
;

#ifdef CPM
  #include "../../HBIOS/decode.asm"
#endif

#ifdef HBIOS
  #include "decode.asm"
#endif

;
;===============================================================================
; Diagnostic Routines
;===============================================================================
;

#ifdef DEBUG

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
	push	af		; save AF
	ld	a,b		; high byte
	call	prthex		; print in hex
	ld	a,c		; low byte
	call	prthex		; print in hex
	pop	af		; restore AF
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

#endif

;
;===============================================================================
; Storage Section
;===============================================================================
;
col	.db	0		; current screen column
tagbuf	.fill	16,0		; driver tag from HBIOS (DIOTAG)

#ifdef CPM
stksav	.dw	0		; stack pointer saved at start
	.fill	stksiz,0	; stack
stack	.equ	$		; stack top
#endif

#ifdef HBIOS

; It is critical that the final binary be exactly DEV_SIZ bytes.
; This generates filler as needed.  It will also force an assembly
; error if the size exceeds the space allocated.

slack	.equ	(DEV_END - $)

  #if (slack < 0)
	.echo	"*** Device List size is too big!!!\n"
	!!!	; force an assembly error
  #endif

	.fill	slack,$00
	.echo	"Device List space remaining: "
	.echo	slack
	.echo	" bytes.\n"
#endif

	.end
