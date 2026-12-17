;__________________________________________________________________________________________________
;
; KEYBOARD DRIVER FOR "KEMOJO" PS/2 KEYBOARD/MOUSE/JOYSTICK BOARD.
;
; SEE https://github.com/codesmythe/KEMOJO FOR MORE INFO.
;
; THE OPEN SOURCE BOARD USES AN ATMEGA328P TO READ A PS/2 KEYBOARD, A PS/2 MOUSE AND
; SEGA GENESIS STYLE CONTROLLERS. THE AVR CONVERTS THE PS/2 PROTOCOL TO THE ATARI ST
; "INTELLIGENT KEYBOARD" (IKBD) PROTOCOL, DETAILED AT
; https://archive.org/details/Intelligent_Keyboard_ikbd_Protocol_Feb_26_1985.
; THE BOARD USES A TL16C550 UART TO SERVE AS THE COMMUNICATIONS BRIDGE
; BETWEEN THE AVR AND THE RC2014-STYLE SYSTEM.
;
; THIS BOARD RECEIVES IKBD SCAN CODES FROM THE AVR VIA THE UART, THEN
; CONVERTS THE SCAN CODES INTO ASCII CHARACTERS AS REQUIRED BY THE ROMWBW API.
;
; ROB GOWIN (@CODESMYTHE) - NOVEMBER 28, 2026
;__________________________________________________________________________________________________
; DATA CONSTANTS
;__________________________________________________________________________________________________
;
ACE_RBR         .EQU    KEMOJOBASE+0  ; DLAB=0: RCVR BUFFER REG (READ)
ACE_THR         .EQU    KEMOJOBASE+0  ; DLAB=0: XMIT HOLDING REG (WRITE)
ACE_IER         .EQU    KEMOJOBASE+1  ; DLAB=0: INT ENABLE REG (READ)
ACE_IIR         .EQU    KEMOJOBASE+2  ; INT IDENT REGISTER (READ)
ACE_FCR         .EQU    KEMOJOBASE+2  ; FIFO CONTROL REG (WRITE)
ACE_LCR         .EQU    KEMOJOBASE+3  ; LINE CONTROL REG (READ/WRITE)
ACE_MCR         .EQU    KEMOJOBASE+4  ; MODEM CONTROL REG (READ/WRITE)
ACE_LSR         .EQU    KEMOJOBASE+5  ; LINE STATUS REG (READ)
ACE_MSR         .EQU    KEMOJOBASE+6  ; MODEM STATUS REG (READ)
ACE_SCR         .EQU    KEMOJOBASE+7  ; SCRATCH REGISTER (READ/WRITE)
;
; IKBD SCAN CODES AS RECEIVED FROM THE AVR VIA THE UART.
; https://tho-otto.m68k.eu/keyboards IS A USEFUL REFERENCE FOR THESE SCAN CODES.
;
SCAN_LEFT_SHIFT         .EQU  $2A
SCAN_RIGHT_SHIFT        .EQU  $36
SCAN_CONTROL            .EQU  $1D
SCAN_ALTERNATE          .EQU  $38
SCAN_CAPS_LOCK          .EQU  $3A
SCAN_WINDOWS_KEY        .EQU  $73
SCAN_SCROLL_LOCK        .EQU  $77
SCAN_NUM_LOCK           .EQU  $78
;
KBD_KEYRDY              .EQU  $80     ; BIT 7, INDICATES A DECODED KEYCODE IS READY
;
                        DEVECHO "KEMOJO: "
                        DEVECHO "IO="
                        DEVECHO KEMOJOBASE
                        DEVECHO "\n"
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE HEADER
;--------------------------------------------------------------------------------------------------
;
ORG_KMJ .EQU    $
;
        .DW     SIZ_KMJ                 ; MODULE SIZE
        .DW     KMJ_INITPHASE           ; ADR OF INIT PHASE HANDLER
	.DB	01H			; MODULE INFO BYTE
;
KMJ_INITPHASE:
        ; INIT PHASE HANDLER, A=PHASE
        ;CP      HB_PHASE_PREINIT       ; PREINIT PHASE?
        ;JP      Z,KEMOJO_PREINIT
        CP      HB_PHASE_INIT           ; INIT PHASE?
        JP      Z,KEMOJO_INIT           ; DO INIT
        RET                             ; DONE
;
;
;__________________________________________________________________________________________________
; DATA
;__________________________________________________________________________________________________
KMJ_KEYSTATE    .DB      0
KMJ_KEYCODE     .DB      0
KMJ_SCANCODE    .DB      0
KMJ_STATUS      .DB      0
;
;
;__________________________________________________________________________________________________
; KEYBOARD INITIALIZATION
;__________________________________________________________________________________________________
;
KEMOJO_INIT:
        LD      IY,KEMOJO_DDB           ; POINTER TO DDB
        CALL    NEWLINE                 ; FORMATTING
        PRTS("KEMOJO: IO=0x$")          ; DISPLAY
        LD      A,KEMOJOBASE           ; PORT SETTING
        CALL    PRTHEXBYTE
;
        ; INITIALIZE THE ACE UART (ASYNCHRONOUS COMMUNICATIONS ELEMENT, AKA TL16C500)
        XOR	A		; A := 0
        OUT     (ACE_IER),A	; Clear Interrupt Enable Register
        LD      A,$80
        OUT     (ACE_LCR),A	; Set DLAB flag
        LD      A,$30
        OUT     (ACE_RBR),A	; Set to 48 => 9600 baud with 7.3728 MHz clock.
	XOR	A
        OUT     (ACE_IER),A	; Clear Interrupt Enable Register
        OUT     (ACE_LCR),A	; Clear Divisor Latch Bit (DLAB)
        LD      A,$03
        OUT     (ACE_LCR),A	; Set 8-bit data, 1 stop bit
        LD      A,$01
        OUT     (ACE_IIR),A	; Enable the receive and transmit FIFOs.
        LD      A,$C1
        OUT     (ACE_IIR),A	; Set FIFO sizes to 14
        LD      A,$07
        OUT     (ACE_IIR),A	; Reset the FIFOs.
        LD      A,$03
        OUT     (ACE_MCR),A	; Assert RTS and DTR, disable auto flow control
        IN      A,(ACE_LSR)	; Read Line Status Register to clear any pending interrupts.
        IN      A,(ACE_MSR)	; Read Modem Status Register to clear any pending interrupts.
        IN      A,(ACE_RBR)	; Read the Receive Buffer Register to clear any pending interrupts.
        LD      A,$00
        OUT     (ACE_IER),A	; Disable receive and transmit interrupts.
        ; CLEAR OUT VARIABLES
        XOR     A
        LD      (KMJ_KEYSTATE),A
        LD      (KMJ_KEYCODE),A
        LD      (KMJ_SCANCODE),A
        LD      (KMJ_STATUS),A
        ; SEND A RESET COMMAND TO THE KEYBOARD
        ; THE KEYBOARD WILL RESPOND WITH A VERSION BYTE, BUT WE JUST IGNORE THAT. ITS OKAY.
        LD      A,$80
        CALL    KMJ_OUT
        LD      A,$01
        CALL    KMJ_OUT
        ; SEND A COMMAND TO DISABLE THE MOUSE
        LD      A,$12
        CALL    KMJ_OUT
        PUSH    IY              ; DE := DDB PTR
        POP     DE              ; ... FROM CALLER'S IY
        CALL    KBD_ADDENT      ; ADD ENTRY, A := UNIT ASSIGNED
        LD      (IY+DDB_UNIT),A ; RECORD HBIOS UNIT NUMBER ASSIGNED
;
        XOR     A
        RET
;
; DEVICE DATA BLOCK
;
KEMOJO_DDB:
        .DW     KEMOJO_FNTBL            ; DRIVER FUNCTION TABLE ADDRESS
        .DB     'K'                     ; DRIVER TYPE
        .DB     $FF                     ; HBIOS UNIT NUMBER (FILLED DYNAMICALLY, $FF=NONE)
        .DB     0                       ; DRIVER UNIT NUMBER (ONLY ONE UNIT POSSIBLE)
        .DB     ERR_NONE                ; DEVICE_STATUS (HBIOS STATUS)
        .DW     KEMOJO_STR_TAG          ; DRIVER TAG STRING PTR
;
KEMOJO_STR_TAG  .DB   "KEMOJO",0
;
; DRIVER FUNCTION TABLE
;
KEMOJO_FNTBL:
        .DW     KMJ_STAT
        .DW     KMJ_FLUSH
        .DW     KMJ_READ
        .DW     KMJ_DEVICE
#IF (($ - KEMOJO_FNTBL) != (KBD_FNCNT * 2))
        .ECHO   "*** INVALID KEMOJO FUNCTION TABLE ***\n"
        !!!!!
#ENDIF
;

;__________________________________________________________________________________________________
; KEYBOARD STATUS
;__________________________________________________________________________________________________
;
KMJ_STAT:
        ; KMJ_DECODE WILL RETURN WITH Z SET IF NO KEY READY
        CALL    KMJ_DECODE
        JP      Z,CIO_IDLE              ; RET VIA IDLE PROCESSING IF NO KEY
        LD      A,1                     ; ONE KEY PENDING (NZ PRESERVED)
        RET
;
;__________________________________________________________________________________________________
; KEYBOARD READ
;
;   RETURNS ASCII VALUE IN E.  SEE END OF FILE FOR VALUES RETURNED FOR SPECIAL KEYS
;   LIKE PGUP, ARROWS, FUNCTION KEYS, ETC.
;__________________________________________________________________________________________________
;
KMJ_READ:
        CALL    KMJ_STAT            ; CHECK THE KEYBOARD
        JR      Z,KMJ_READ          ; NOT READY, KEEP TRYING
;
        LD      A,(KMJ_SCANCODE)
        LD      C,A
        LD      A,(KMJ_KEYSTATE)
        LD      D,A
        LD      A,(KMJ_KEYCODE)
        LD      E,A
        LD      L,E
        LD      H,0
        XOR     A                   ; SIGNAL SUCCESS
        LD      (KMJ_STATUS),A      ; CLEAR STATUS TO INDICATE BYTE RECEIVED
        RET
;
;__________________________________________________________________________________________________
; KEYBOARD DEVICE
;__________________________________________________________________________________________________
;
KMJ_DEVICE:
        LD      D,KBDDEV_KEMOJO         ; DEVICE TYPE
        LD      E,(IY+DDB_DEVNUM)       ; PHYSICAL UNIT
        XOR     A                       ; SIGNAL SUCCESS
        RET
;
;__________________________________________________________________________________________________
; KEYBOARD FLUSH
;__________________________________________________________________________________________________
;
KMJ_FLUSH:
        ; CLEAR ANY CHARACTER IN THE RBR.
        IN      A,(ACE_RBR)
        LD      A,$C1
        OUT     (ACE_IIR),A         ; SET FIFO SIZES TO 14
        LD      A,$07
        OUT     (ACE_IIR),A         ; RESET THE FIFOs.
        XOR     A
        LD      (KMJ_STATUS),A      ; CLEAR STATUS
        RET
;
;__________________________________________________________________________________________________
; PRIVATE FUNCTIONS
;__________________________________________________________________________________________________
;
KMJ_OUT:
        PUSH    AF
KMJ_OUT_LP:
        IN      A,(ACE_LSR)             ; GET STATUS FROM LSR
        AND     $20                     ; ISOLATE BIT 5 ()
        JP      Z,KMJ_OUT_LP            ; NOT READY, KEEP TRYING
        POP     AF
        OUT     (ACE_THR),A
        XOR     A                       ; SIGNAL SUCCESS
        RET
;
;__________________________________________________________________________________________________
; DECODING ENGINE
;__________________________________________________________________________________________________
;
;__________________________________________________________________________________________________
; KEYSTATE IN D
; SCAN CODE IN C
; RETURNS ASCII VALUE IN E
SCANCODE_TO_ASCII:
        PUSH    AF
        PUSH    DE
        LD      A,D
        AND     KBD_SHIFT
        JR      Z,NOT_SHIFTED
        LD      DE,KEYTBL_US_SHFT
        JR      LOOKUP_CODE
NOT_SHIFTED:
        LD      A,D
        AND     KBD_CAPSLCK
        JR      Z,USE_NORMAL
        LD      DE,KEYTBL_US_CAPS
        JR      LOOKUP_CODE
USE_NORMAL:
        LD      DE,KEYTBL_US_NORM
LOOKUP_CODE:
        LD      L,C
        LD      H,0         ; HL := SCAN CODE
        ADD     HL,DE       ; HL := ADDR OF (TABLE + SCAN CODE)
        POP     DE
        LD      E,(HL)      ; E := TABLE{SCAN CODE] (D HAS KEYSTATE)
        ; ADJUST KEYCODE FOR CONTROL MODIFIER (BORROWED FROM PPK.ASM)
	LD	A,D
	AND	KBD_CTRL
	JR	Z,NOT_CONTROL
	LD	A,E                     ; ASCII CODE INTO A FROM E
        CP      'a'                     ; COMPARE TO LOWERCASE A
        JR      C,KMJ_CTRL1             ; BELOW IT, BYPASS
        CP      'z' + 1                 ; COMPARE TO LOWERCASE Z
        JR      NC,KMJ_CTRL1            ; ABOVE IT, BYPASS
        RES     5,A                     ; KEYCODE IN LOWERCASE A-Z RANGE CLEAR BIT 5 TO MAKE IT UPPERCASE
KMJ_CTRL1:
        CP      '@'                     ; COMPARE TO @
        JR      C,NOT_CONTROL           ; BELOW IT, BYPASS
        CP      '_' + 1                 ; COMPARE TO _
        JR      NC,NOT_CONTROL          ; ABOVE IT, BYPASS
        RES     6,A                     ; CONVERT TO CONTROL VALUE BY CLEARING BIT 6
        LD      E,A                     ; UPDATE KEYCODE TO CONTROL VALUE
NOT_CONTROL:
	POP	AF
        RET

KMJ_DECODE:
;
;  RUN THE DECODING ENGINE UNTIL EITHER: 1) NO MORE SCANCODES ARE AVAILABLE
;  FROM THE KEYBOARD, OR 2) A DECODED KEY VALUE IS AVAILABLE

KMJ_DEC0:                   ; CHECK KEYCODE BUFFER
        LD      A,(KMJ_STATUS)          ; GET CURRENT STATUS
        AND     KBD_KEYRDY              ; ISOLATE KEY READY FLAG
        RET     NZ                      ; ABORT IF KEY IS ALREADY PENDING

KMJ_DEC1:                   ; PROCESS NEXT SCANCODE
        IN      A,(ACE_LSR)             ; CHECK UART FOR AVAILABLE CHARACTER
        AND     $01                     ; CHECK THE DATA READY BIT (BIT 0)
        RET     Z                       ; NO KEY READY, RETURN WITH A=0, Z SET
        IN      A,(ACE_RBR)             ; READ THE SCAN CODE FROM THE UART
        LD      (KMJ_SCANCODE),A        ; SAVE SCAN CODE
        LD      HL,KMJ_KEYSTATE
        LD      D,(HL)                  ; D HAS THE CURRENT KEYSTATE
        LD      C,A                     ; C HAS FULL 8-BIT SCAN CODE
        AND     $7F                     ; A HAS 7-BIT SCAN CODE WITH MAKE/BREAK STRIPPED.

        ; CHECK FOR LEFT SHIFT
        CP      SCAN_LEFT_SHIFT
        JR      NZ,KMJ_DEC2
        LD      A,KBD_SHIFT
        JR      KMJ_SET_KEYSTATE
KMJ_DEC2:
        CP      SCAN_RIGHT_SHIFT
        JR      NZ,KMJ_DEC3
        LD      A,KBD_SHIFT
        JR      KMJ_SET_KEYSTATE
KMJ_DEC3:
        CP      SCAN_CONTROL
        JR      NZ,KMJ_DEC4
        LD      A,KBD_CTRL
        JR      KMJ_SET_KEYSTATE
KMJ_DEC4:
        CP      SCAN_ALTERNATE
        JR      NZ,KMJ_DEC5
        LD      A,KBD_ALT
        JR      KMJ_SET_KEYSTATE
KMJ_DEC5:
        CP      SCAN_WINDOWS_KEY
        JR      NZ,KMJ_DEC8         ; IF NOT WINDOWS KEY, GO CHECK CAP LOCK
        LD      A,KBD_WIN
        ; FALL THROUGH
KMJ_SET_KEYSTATE:
        BIT     7,C                 ; CHECK VALUE OF THE THE MAKE/BREAK BIT
        JP      NZ,KMJ_DEC7         ; BRANCH IF BIT 7 IS 1, INDICATING BREAK
        OR      D                   ; SET BIT IN KEYSTATE SINCE THIS IS A MAKE
        LD      (KMJ_KEYSTATE),A    ; SAVE UPDATED KEYSTATE
        JR      KMJ_DEC1            ; THIS SCAN CODE IS NOT A PRINTABLE CHARACTER, SO TRY AGAIN
KMJ_DEC7:
        CPL                         ; INVERT TO CREATE KEYSTATE MASK
        AND     D                   ; RESET BIT IN KEYSTATE SINCE THIS IS A BREAK
        LD      (KMJ_KEYSTATE),A    ; SAVE UPDATED KEYSTATE
        JR      KMJ_DEC1            ; THIS SCAN CODE IS NOT A PRINTABLE CHARACTER, SO TRY AGAIN
KMJ_DEC8:
        CP      SCAN_CAPS_LOCK
        JR      NZ,KMJ_DEC9
        LD      A,KBD_CAPSLCK
        JR      KMJ_TOGGLE_KEYSTATE_BIT
KMJ_DEC9:
        CP      SCAN_SCROLL_LOCK
        JR      NZ,KMJ_DEC10
        LD      A,KBD_SCRLCK
        JR      KMJ_TOGGLE_KEYSTATE_BIT
KMJ_DEC10:
        CP      SCAN_NUM_LOCK
        JR      NZ,KMJ_DEC12
        LD      A,KBD_NUMLCK
        JR      KMJ_TOGGLE_KEYSTATE_BIT
KMJ_TOGGLE_KEYSTATE_BIT:
        BIT     7,C                 ; CHECK VALUE OF THE THE MAKE/BREAK BIT
        JR      NZ,KMJ_DEC1         ; IF BIT 7 IS SET, INDICATING BREAK, IGNORE AND TRY AGAIN
        XOR     D                   ; TOGGLE BIT in KEYSTATE
        LD      (KMJ_KEYSTATE),A        ; SAVE UPDATED KEYSTATE
        JR      KMJ_DEC1            ; THIS SCAN CODE IS NOT A PRINTABLE CHARACTER, SO TRY AGAIN
KMJ_DEC12:          ; THE SCAN CODE IS NOT SPECIAL, SO CONSULT THE LOOK UP TABLES
        BIT     7,C                 ; CHECK VALUE OF THE THE MAKE/BREAK BIT
        JR      NZ,KMJ_DEC1         ; IF BIT 7 IS SET, INDICATING BREAK, IGNORE AND TRY AGAIN
        ; IF SCAN CODE IS IN RANGE OF $63 TO $72, OR IS $4A or $4E, MARK IT AS COMING FROM THE NUMERIC KEYPAD
        ; FIRST RESET THE KEYPAD BIT
        PUSH    AF
        LD      A,$7F
        AND     D
        LD      (KMJ_KEYSTATE),A
        LD      D,A
        POP     AF
        CP      $4A
        JR      Z,KMJ_SET_KEYPAD
        CP      $4E
        JR      Z,KMJ_SET_KEYPAD
        CP      $63
        JR      C,KMJ_DEC14        ; A < $63, SO NOT KEYPAD
        CP      $73
        JR      NC,KMJ_DEC14       ; A >= $73, SO NOT KEYPAD
KMJ_SET_KEYPAD:
        PUSH    AF
        LD      A,KBD_NUMPAD
        OR      D
        LD      (KMJ_KEYSTATE),A
        LD      D,A
        POP     AF
KMJ_DEC14:
        ; SCAN CODE IS IN C
        ; KEYSTATE IS IN D
        ; TRANSLATE THE SCAN CODE TO ASCII, WITH THE RESULT IN E
        CALL    SCANCODE_TO_ASCII
        ; OK WE ARE DONE - RECORD RESULTS
        LD      A,(KMJ_STATUS)
        OR      KBD_KEYRDY
        LD      (KMJ_STATUS),A
        LD      A,E
        LD      (KMJ_KEYCODE),A
        LD      A,C
        LD      (KMJ_SCANCODE),A
        LD      A,D
        LD      (KMJ_KEYSTATE),A
        LD      L,C
        LD      H,0
        XOR     A                       ; A=0
        INC     A                       ; SIGNAL SUCCESS WITH A=1
        RET
;
;
;__________________________________________________________________________________________________
;
; MAPPING TABLES US/ENGLISH
;__________________________________________________________________________________________________
;
KEYTBL_US_NORM:
            .DB     $00, $1b, '1', '2', '3', '4', '5', '6'
            .DB     '7', '8', '9', '0', '-', '=', $08, $09
            .DB     'q', 'w', 'e', 'r', 't', 'y', 'u', 'i'
            .DB     'o', 'p', '[', ']', $0d, $00, 'a', 's'
            .DB     'd', 'f', 'g', 'h', 'j', 'k', 'l', ';'
            .DB     $27, '`', $00, '\', 'z', 'x', 'c', 'v'
            .DB     'b', 'n', 'm', ',', '.', '/', $00, $00
            .DB     $00, ' ', $00, $e0, $e1, $e2, $e3, $e4
            .DB     $e5, $e6, $e7, $e8, $e9, $00, $00, $f2
            .DB     $f6, $f4, '-', $f8, $00, $f9, '+', $f3
            .DB     $f7, $f5, $f0, $f1, $00, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $00
            .DB     $00, $eb, $ea, '(', ')', '/', '*', '7'
            .DB     '8', '9', '4', '5', '6', '1', '2', '3'
            .DB     '0', '.', $0d, $00, $ef, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $ee
;
KEYTBL_US_SHFT:
            .DB     $00, $1b, '!', '@', '#', '$', '%', '^'
            .DB     '&', '*', '(', ')', '_', '+', $08, $09
            .DB     'Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I'
            .DB     'O', 'P', '{', '}', $0d, $00, 'A', 'S'
            .DB     'D', 'F', 'G', 'H', 'J', 'K', 'L', ':'
            .DB     $22, '~', $00, '|', 'Z', 'X', 'C', 'V'
            .DB     'B', 'N', 'M', '<', '>', '?', $00, $00
            .DB     $00, ' ', $00, $e0, $e1, $e2, $e3, $e4
            .DB     $e5, $e6, $e7, $e8, $e9, $00, $00, $f2
            .DB     $f6, $f4, '-', $f8, $00, $f9, '+', $f3
            .DB     $f7, $f5, $f0, $f1, $00, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $00
            .DB     $00, $eb, $ea, '(', ')', '/', '*', '7'
            .DB     '8', '9', '4', '5', '6', '1', '2', '3'
            .DB     '0', '.', $0d, $00, $ef, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $ee
;
KEYTBL_US_CAPS:
            .DB     $00, $1b, '1', '2', '3', '4', '5', '6'
            .DB     '7', '8', '9', '0', '-', '=', $08, $09
            .DB     'Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I'
            .DB     'O', 'P', '[', ']', $0d, $00, 'A', 'S'
            .DB     'D', 'F', 'G', 'H', 'J', 'K', 'L', ';'
            .DB     $27, '`', $00, '\', 'Z', 'X', 'C', 'V'
            .DB     'B', 'N', 'M', ',', '.', '/', $00, $00
            .DB     $00, ' ', $00, $e0, $e1, $e2, $e3, $e4
            .DB     $e5, $e6, $e7, $e8, $e9, $00, $00, $f2
            .DB     $f6, $f4, '-', $f8, $00, $f9, '+', $f3
            .DB     $f7, $f5, $f0, $f1, $00, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $00
            .DB     $00, $eb, $ea, '(', ')', '/', '*', '7'
            .DB     '8', '9', '4', '5', '6', '1', '2', '3'
            .DB     '0', '.', $0d, $00, $ef, $00, $00, $00
            .DB     $00, $00, $00, $00, $00, $00, $00, $ee
;
;--------------------------------------------------------------------------------------------------
;   HBIOS MODULE TRAILER
;--------------------------------------------------------------------------------------------------
;
END_KMJ .EQU    $
SIZ_KMJ .EQU    END_KMJ - ORG_KMJ
;
        MEMECHO "KEMOJO occupies "
        MEMECHO SIZ_KMJ
        MEMECHO " bytes.\n"
