# BPBIOS for RomWBW / HBIOS

This directory contains a RomWBW HBIOS adaptation of BPBIOS.  The
general BPBIOS documentation is found in the RomWBW distribution at
RomWBW/Doc/CPM/BPBIOS.

BPBIOS implements a framework that hosts multiple variants of ZSDOS
and ZCPR.  Both of these are sophisticated components in their own
right.  Effectively using BPBIOS will require understanding these
components (documented separately in RomWBW/Doc/CPM) as well as BPBIOS
itself.

The build process in this directory constructs multiple BPBIOS OS images
that can be loaded dynamically on a running RomWBW CP/M-like system.
Normally, you would boot CP/M and then load the desired variant.  On a
running system, you would enter something like `LDSYS BP34`.  This
document describes the build process, the image variations (identified by
naming convention), and where the components of each variant live in
memory.

## Launching BPBIOS

BPBIOS is started indirectly from CP/M.  In other words, you first
start CP/M (or an equivalent like ZSDOS).  Once CP/M is running,
you launch BPBIOS using the LDSYS utility specifying the BPBIOS
variant you want to start.  For example:

`LDSYS BP41BNK`

will start the BP41BNK variant of BPBIOS.  You can replace BP41BNK
with any of the images described below.

Starting from the RomWBW Boot Loader, you would boot the slice
containing BPBIOS.  This will load ZSDOS to an `A>` prompt.  At this
prompt, enter `LDSYS` and the name of the BPBIOS image you want to
start.

You may add a `PROFILE.SUB` SUBMIT batch file to the BPBIOS slice to
automate the startup of BPBIOS.

Upon startup, drive A will be the same slice that you chose from
the Boot Loader originally.  Additional drives will be assigned per
normal RomWBW drive mapping.

## Adaptation Notes

- RomWBW character devices are not yet fully mapped to BPBIOS
  COM devices.  All console input/output will target the current
  HBIOS console.

- Drive letters are assigned when BPBIOS starts and follow the rules 
  documented in the RomWBW User Guide.  The drive assignments are
  displayed when BPBIOS starts, but unlike CP/M 2.2, it just provides the
  HBIOS disk unit number, not the device name.  On a typical system
  booted from the first slice of a hard disk, A: is the boot slice, B:
  is the RAM disk, C: is the ROM disk, and the remaining hard disk slices
  follow.

- Drive assignments can be changed with the RomWBW ASSIGN utility
  (v2.8 or later).  Older versions of ASSIGN refuse to run under
  BPBIOS.  Changes last until BPBIOS is reloaded.

- The ALV/CSV buffer space is limited (see Memory Layout below).  If
  the drives found at startup do not all fit, the drives that do not
  fit are left out (they do not appear in the startup drive list).
  ASSIGN reports any drives that do not fit and leaves them unassigned.

- BPBIOS places a stamp in page zero at 40H at every warm boot, like
  the RomWBW CP/M 2.2 CBIOS but with a different marker:

  | Address | Contents                                                |
  |---------|---------------------------------------------------------|
  | 40H-41H | Marker: 'B', ~'B' (42H, 0BDH)                           |
  | 42H-43H | HBIOS version: major/minor, update/patch                |
  | 44H-45H | Address of the BPBIOS extension block                   |

  The extension block (in common memory) describes the extended DPHs
  (XDPHs) used by ASSIGN:

  | Offset | Size | Contents                                               |
  |--------|------|--------------------------------------------------------|
  | 0      | 1    | Extension block version (1)                            |
  | 1      | 2    | DPH pointer table (DPHTBL, A: - P:)                    |
  | 3      | 2    | DPH address of the first XDPH                          |
  | 5      | 1    | Size of one XDPH                                       |
  | 6      | 1    | Number of XDPHs (16)                                   |
  | 7      | 1    | Offset of the HBIOS disk unit from the DPH (signed)    |
  | 8      | 1    | Offset of the HBIOS slice from the DPH (signed)        |
  | 9      | 2    | DSKBLD: rebuild the disk buffers, A := drives removed  |

- The physical floppy and hard drive menus in BPCNFG no longer have
  any effect.  BPFORMAT and other utilities that use the B/P floppy
  parameters directly are not supported.  The RomWBW equivalents must
  be used.

- The configuration of Character IO Options in BPCNFG has no effect.
  The RomWBW MODE command can be used instead.

- The startup ZEX scripts and named directories assume the default
  drive assignments (see Startup below).  If your system assigns
  drives differently (e.g. no RAM/ROM disk), these will need to be
  adjusted.

## Build Process

Each image is composed of three basic components: Command Processor
(CCP), Disk Operating System (DOS), and Basic I/O System (BIOS).  The CCP
and DOS components are pre-built, relocatable binaries.  The BIOS
(BPBIOS) is assembled into a relocatable binary by the build, then the
build links together all three components to form the final loadable
image (.IMG) file.  The linking is performed by the custom BPBIOS linker
(BPBUILD.COM).

BPBUILD does more than just linking.  It also adjusts the built-in ZCPR
environment segment to customize the final image for the desired location
and size of the Z-System segments.

BPBUILD is designed to be run interactively.  However, it can be started
with an existing OS image to edit that image.  To make the build fully
automatic, this directory contains template image (.DAT) files that have
the environment configurations defined below.  The build passes the
desired template file to BPBUILD on the command line and uses input
redirection to drive BPBUILD.

The CCP can be ZCPR 3.3 (ZCPR33?.REL), ZCPR 3.4 (Z34.REL), or ZCPR 4.1
(Z41.ZRL).  ZCPR 3.3 uses static references to the ZCPR segments, so a
custom version of it must be assembled.  The ZCPR33 subdirectory provides
a build process for this.  It produces a custom version of ZCPR33.REL with
the correct static references to the ZCPR segments.

The DOS can be ZSDOS 1.1 (ZSDOS.ZRL) or ZSDOS 2 (ZS227G.ZRL).  These are
both pre-built relocatable binaries.  Only certain combinations of ZSDOS
and ZCPR are possible, and ZSDOS 2.X requires a banked BIOS:

- ZCPR 3.X pairs with ZSDOS 1.X
- ZCPR 4.X pairs with ZSDOS 2.X

## Build Configurations

BPBIOS must be assembled for the target configuration.  BPBIOS includes a
DEF-WW-xxxxx.LIB file during assembly which sets various equates to
control the features and behavior of BPBIOS.  The relevant settings are:

- **BANKED**: If YES, BPBIOS implements memory banking features.
- **ZSDOS2**: If YES, BPBIOS is built to use ZSDOS 2.X specific features.

The table below shows the target build configurations along with the .DAT
and .LIB files used for each.

| Template    | Definitions       | Configuration                             |
|-------------|-------------------|-------------------------------------------|
| BP33.DAT    | DEF-WW-Z33.LIB    | Non-banked BPBIOS w/ ZCPR 3.3 & ZSDOS 1.1 |
| BP33BNK.DAT | DEF-WW-Z33BNK.LIB | Banked BPBIOS w/ ZCPR 3.3 & ZSDOS 1.1     |
| BP34.DAT    | DEF-WW-Z34.LIB    | Non-banked BPBIOS w/ ZCPR 3.4 & ZSDOS 1.1 |
| BP34BNK.DAT | DEF-WW-Z34BNK.LIB | Banked BPBIOS w/ ZCPR 3.4 & ZSDOS 1.1     |
| BP41BNK.DAT | DEF-WW-Z41BNK.LIB | Banked BPBIOS w/ ZCPR 4.1 & ZSDOS 2.X     |

The table below shows the BPBIOS equates and the specific CCP/DOS/BIOS
components used to generate each configuration.

|        | BP33       | BP33BNK     | BP34      | BP34BNK     | BP41BNK     |
|--------|------------|-------------|-----------|-------------|-------------|
| BANKED | NO         | YES         | NO        | YES         | YES         |
| ZSDOS2 | NO         | NO          | NO        | NO          | YES         |
| CCP    | ZCPR33.REL | ZCPR33.REL  | Z34.REL   | Z34.REL     | Z41.ZRL     |
| DOS    | ZSDOS.ZRL  | ZSDOS.ZRL   | ZSDOS.ZRL | ZSDOS.ZRL   | ZS227G.ZRL  |
| BIOS   | BP33.REL   | BP33BNK.REL | BP34.REL  | BP34BNK.REL | BP41BNK.REL |

## Z-System Memory Segments

ZCPR uses a defined set of memory segments in upper memory.  The location
and size of these segments have many ramifications, and the general ZCPR
and BPBIOS documents should be consulted to understand them.  The original
distributed segment configuration occupies the top of memory, which
conflicts with the RomWBW HBIOS proxy.

Although RomWBW HBIOS is implemented in its own dedicated memory bank, it
requires a small proxy at the top of memory which routes calls to HBIOS.
The proxy occupies FE00H-FFFFH.  The build therefore uses a custom segment
configuration that rearranges the ZCPR segments to free up that area.
This is a bit complicated because there are constraints on the locations
of certain segments.

The table below compares the original configuration with the RomWBW
configuration used by this build.  The original configuration is not
built and is not compatible with RomWBW; it is shown only for reference.

| Segment       | Original               | RomWBW                 |
|---------------|------------------------|------------------------|
| Environment   | FE00 (2 Records)       | FC00 (2 Records)       |
| Flow Ctl Pkg  | FA00 (4 Records)       | F700 (4 Records)       |
| I/O Pkg       | EC00 (12 Records)      | 0000 (0 Records)       |
| Res Cmd Pkg   | F200 (16 Records)      | EF00 (16 Records)      |
| Cmd Line      | FF00 (203 Bytes)       | FD00 (251 Bytes)       |
| Named Dirs    | FC00 (14 Entries)      | F900 (25 Entries)      |
| Ext Path      | FDF4 (5 Entries)       | FBF4 (5 Entries)       |
| Shell Stack   | FD00 (4 x 32 Bytes)    | FB00 (4 x 32 Bytes)    |
| Msg Buffer    | FD80                   | FB80                   |
| Ext FCB       | FDD0                   | FBD0                   |
| Ext Stack     | FFD0                   | FAD0                   |
| User Space    | E900 (300H Bytes)      | EC00 (300H Bytes)      |
| Wheel Byte    | FDFF                   | FBFF                   |

There is no I/O Package in the RomWBW configuration.  Its address is set
to 0000H (not just its size to 0) because some utilities (e.g. ZSHOW)
check only the address to determine whether an IOP is present.  The .DAT
template files contain this setting.  Likewise, BP41BNK is built without
a Resident Command Package (RCPS = 0 in Z3BASEF.LIB), so its RCP address
is also 0000H.

## Startup

BPBIOS is designed to invoke a command at startup (autostart command).
There are 3 ZEX command files customized for this build: Z33.ZEX, ZST.ZEX
and ZSTF.ZEX.  BPBIOS launches the ZEX command file corresponding to the
version of ZCPR linked with it.

The startup ZEX files and the named directory files (BPBIO.NDR and
BPBIOZ33.NDR) assume the default drive assignments of a system booted
from a hard disk: A: is the boot disk, B: is the RAM disk, and C: is the
ROM disk.  The named directories ROOT, HELP, DOCS, LIBS, CONFIG and BIN
are on A:.  The startup files set the command search path to B0:, C0:,
A15:, A0: and, on first startup, prepare the RAM disk (B:) for date
stamping and copy a few frequently used commands to it.  See
Adaptation Notes above for how drive letters are assigned.

## Image Files

The table below summarizes the loadable image files created by the build.

| ZCPR | ZSDOS | BPBIOS     | Startup  | Image       |
|------|-------|------------|----------|-------------|
| v3.3 | v1.1  | Non-banked | Z33.ZEX  | BP33.IMG    |
| v3.3 | v1.1  | Banked     | Z33.ZEX  | BP33BNK.IMG |
| v3.4 | v1.1  | Non-banked | ZST.ZEX  | BP34.IMG    |
| v3.4 | v1.1  | Banked     | ZST.ZEX  | BP34BNK.IMG |
| v4.1 | v2.X  | Banked     | ZSTF.ZEX | BP41BNK.IMG |

## Memory Layout

This section describes where the components of each BPBIOS variant live
in the RomWBW RAM banks.  Addresses were taken from LDSYS output and from
memory dumps of a running system in SIMH (512KB RAM, 384KB ROM disk, 256KB
RAM disk, two hard disks, ten drives assigned: A: and D:-F: on Disk 2, B:
RAM disk, C: ROM disk, G:-J: on Disk 3).

Bank numbers are for a 512KB RAM system.  BPBIOS sets its bank registers
from the HBIOS user bank when the system is loaded (see HB_BNKFIX in
hbmem-ww.z80), so with a different RAM size the numbers shift but the
arrangement is the same.

### RAM Banks (All Variants)

| Bank  | HBIOS Role        | BPBIOS Use |
|-------|-------------------|------------|
| 80    | HBIOS             | HBIOS code/data, including the 512-byte BPBIOS disk sector buffer (HB_DSKBUF, allocated from the HBIOS heap, 243B in this run) |
| 81-88 | RAM disk          | B: (Disk 0), 256KB |
| 89-8B | HBIOS app banks   | Not used |
| 8C    | OS buffers (BUF)  | Set as RAMBNK/MAXBNK, but no longer used (the RAM disk is accessed through HBIOS) |
| 8D    | AUX               | SYSBNK: page zero copy, warm boot CCP cache, banked BIOS (and banked CCP/DOS for BP41BNK) |
| 8E    | USR               | TPABNK: lower 32K (0000-7FFF) |
| 8F    | COM               | Common upper 32K (8000-FFFF), always mapped |

UABNK is 00 (no banked user area).

### Common Memory: Z3 Segments

The BP33, BP33BNK, BP34 and BP34BNK variants use Z3BASE.LIB.  BP41BNK uses
Z3BASEF.LIB, which has no RCP and no Resident User Space.

| Address   | Size | Use |
|-----------|------|-----|
| FE00-FFFF | 512  | HBIOS proxy |
| FD00-FDFF | 256  | Multiple command line buffer |
| FC00-FCFF | 256  | Environment descriptor (TCAP at FC80-FCFF) |
| FBFF      | 1    | Wheel byte |
| FBF4-FBFE | 11   | External path (5 entries) |
| FBD0-FBF3 | 36   | External FCB |
| FB80-FBCF | 80   | Message buffer |
| FB00-FB7F | 128  | Shell stack (4 x 32) |
| FAD0-FAFF | 48   | External stack |
| F900-FACF | 464  | Named directory buffer (25 entries) |
| F700-F8FF | 512  | Flow Command Package (FCP) |
| EF00-F6FF | 2K   | Resident Command Package (RCP) - not in BP41BNK |
| (none)    | 0    | I/O Package (IOP) - address set to 0000 |
| EC00-EEFF | 768  | Resident User Space (LDTIMEC clock driver) - not in BP41BNK |

### BP33 / BP34 (Non-Banked)

| Address   | Use |
|-----------|-----|
| 0100-B9FF | TPA (46.5K) |
| BA00-C1FF | CCP (ZCPR 3.3 / 3.4) |
| C200-CFFF | ZSDOS 1.1 |
| D000-D996 | BIOS code (CSEG) |
| D997-DE80 | BIOS data (DSEG), DIRBUF at DDBA |
| DE81-EBFF | ALV/CSV buffers: 3455 bytes available, 2088 used (DE81-E6A8) |
| EC00-FFFF | Z3 segments and HBIOS proxy (above) |

System bank (8D): 0000-003F page zero copy, 0100-08FF warm boot CCP cache.

### BP33BNK / BP34BNK (Banked, ZSDOS 1)

| Address   | Use |
|-----------|-----|
| 0100-C0FF | TPA (48.25K) |
| C100-C8FF | CCP (ZCPR 3.3 / 3.4) |
| C900-D6FF | ZSDOS 1.1 |
| D700-DDEC | BIOS common code |
| DDED-DEDF | BIOS common data, DIRBUF at DDED (also the resident cold boot code) |
| DEE0-EBFF | ALV/CSV buffers: 3360 bytes available, 2088 used (DEE0-E707) |
| EC00-FFFF | Z3 segments and HBIOS proxy (above) |

System bank (8D):

| Address   | Use |
|-----------|-----|
| 0000-003F | Page zero copy |
| 0100-08FF | Warm boot CCP cache |
| 0900-0CC6 | Banked BIOS code (BANK2, 03C7H) |
| 0CC7-10F9 | Banked BIOS data (B2RAM, 0433H), includes cold boot code overlay |
| 10FA-7FFF | Free |

### BP41BNK (Banked, ZSDOS 2)

ALV/CSV buffers are in the system bank.

| Address   | Use |
|-----------|-----|
| 0100-D7FF | TPA (53.75K) |
| D800-DFFF | CCP common part (ZCPR 4.1) |
| E000-E97F | ZSDOS 2 common part (0980H) |
| E980-EDFF | Unused, keeps BDOS space at 0E00H for compatibility (see notes) |
| EE00-F4EC | BIOS common code |
| F4ED-F5DF | BIOS common data, DIRBUF at F4ED |
| F5E0-F6FF | Unused (alignment) |
| F700-FFFF | Z3 segments and HBIOS proxy (above, no RCP or user space) |

System bank (8D):

| Address   | Use |
|-----------|-----|
| 0000-003F | Page zero copy |
| 0100-08FF | Warm boot CCP cache |
| 0900-157F | Banked CCP (0C80H) |
| 1580-207F | Banked DOS (0B00H) |
| 2080-2446 | Banked BIOS code (BANK2, 03C7H) |
| 2447-2879 | Banked BIOS data (B2RAM, 0435H) |
| 287A-7FFF | ALV/CSV buffers: about 21.9K available, 2088 used (287A-30A1) |

### Notes

- ALV/CSV buffer use depends on the drives assigned at boot.  Each hard
  disk slice or RAM floppy needs 256 bytes, each floppy 153 bytes (ALV
  plus CSV), and the RAM and ROM disks (size in KB / 16) + 1 bytes.  The
  2088 bytes above are 8 hard disk slices (2048) plus the RAM disk (16)
  and ROM disk (24).  In the non-banked and ZSDOS 1 banked builds the
  space comes from HB_ALVSPC (romwbw.lib), plus a little extra from
  BPBUILD rounding the BIOS to a page (currently 255 bytes non-banked,
  160 bytes ZSDOS 1 banked).
- The ALV/CSV buffers start at BRAME, the 2-byte label at the end of
  the BIOS data, which is where DSKBLD starts allocating.  The BIOS data
  ranges above end just before BRAME.
- Bank 8C is reserved for BPBIOS (RAMBNK/MAXBNK) but nothing uses it now
  that the RAM disk is accessed through HBIOS.
- In BP41BNK, the common part of ZSDOS 2 is only 0980H, but the BIOS is
  placed 0E00H above the DOS start, leaving E980-EDFF unused.  This is
  intentional: some CP/M applications expect the BDOS space (BDOS start
  to BIOS start) to be 0E00H.  Leave it as is.

--WBW 9:38 AM 12/4/2026
