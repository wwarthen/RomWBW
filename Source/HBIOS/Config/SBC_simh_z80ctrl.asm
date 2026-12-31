;
;==================================================================================================
;   Z80CTRL ROMLESS 512K RAM WITH EXISTING SIMH DRIVERS
;==================================================================================================
;
#DEFINE PLATFORM_NAME	"z80ctrl", " [", CONFIG, "]"
#INCLUDE "Config/SBC_simh_std.asm"
;
CPUOSC		.SET	10000000	; MATCH DEFAULT REV 6 CPU CLOCK
RAMSIZE		.SET	512
ROMSIZE		.SET	0
MEMMGR		.SET	MM_Z80CTRL
MPCL_RAM	.SET	$78		; Z80CTRL RAM BANK PORT
MDROM		.SET	FALSE		; RAM DISK ONLY
;
; REUSE SIMH'S POLLED SERIAL DRIVER WITH ACIA STATUS/DATA PORTS.
SSERCFG		.SET	SER_115200_8N1
SSERSTATUS	.SET	$10
SSERDATA	.SET	$11
SSERIRDY	.SET	%00000001
SSERORDY	.SET	%00000010
;
