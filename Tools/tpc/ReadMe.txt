tpc: batch Turbo Pascal 3.01A (CP/M-80) for the RomWBW build

Files

  tpc.exe         the front end, built from ..\unix\tpc\tpc.c (the same
                  source the Linux and MacOS builds use)
  Build-OW.cmd    builds tpc.exe on Windows with Open Watcom
  build-cross.sh  the same build on Linux with the Open Watcom cross compiler

Use

  tpc [-v] [-t SECONDS] [-e HEX] [-o out.com] prog.pas

TURBO.COM (Source\Images\d_tpascal\u0) is a menu program with no command
line.  tpc runs it under zxcc in the directory of the source file and types
the menu keys (include error messages, work file, compile to a Com-file,
compile), waiting for each prompt.  The result is a CP/M .com file.  Exit
status 0 is a good compile, 1 a compile error (message on stderr), 2 any
other failure.  The compiler files are used in place, not copied.
Source\Apps\Pascal\Build.cmd shows how to call it.

-e sets the End address of the compile (hex, up to 4 digits, for example
-e C000).  Without it the compiler default is used.

WARNING: the End address that the compiler offers by default comes from the
top of memory, and that is different under zxcc and on a real RomWBW CP/M
system.  The options menu shows these values (hex):

                      zxcc      RomWBW CP/M 2.2 (real hardware)
  Start  default      20E3      20E3
         minimum      20E3      20E3
  End    default      FB42      ED42
         maximum      FE06      F006

A program compiled without -e gets the zxcc default FB42, which is above the
real maximum F006.  On a real system it either stops with "Not enough
memory", or, if it uses memory that high, it overwrites the CBIOS disk
buffers.  Always give -e for a program that will run on real hardware, with
an address no higher than C000.  Without -e the .com file is only good for
running under zxcc.

The source name must be 1 to 8 letters, digits or underscores before the
dot, because it is also the CP/M file name.

zxcc and --pipe

tpc reads zxcc's screen through a pipe.  On Windows it starts zxcc with the
--pipe option (see ..\zxcc\ReadMe.txt), which writes the console output at
once and reports a key waiting only when there is one.  This needs a zxcc.exe
that has the option.  Linux and MacOS zxcc already work that way and tpc does
not pass the option there.

Paths

tpc finds its files relative to itself (..\zxcc\zxcc.exe, ..\cpm,
..\..\Source\Images\d_tpascal\u0).  The environment variables ZXCC,
CPMDIR80 and TPDIR override them.

Rebuilding

Install Open Watcom 2.0, set WATCOM to its directory and run Build-OW.cmd
here.  tpc.exe was last built with the Linux cross compiler through
build-cross.sh (Open Watcom snapshot 2026-12-05) and tested under wine, not
yet on a real Windows machine.
