@echo off
setlocal

::
:: Builds tpc.exe with Open Watcom, like Tools\zxcc does.  The source is
:: ..\unix\tpc\tpc.c, the same one the Linux/MacOS build uses.
::
:: Edit the WATCOM variable below as needed for your environment
::
if not defined WATCOM set WATCOM=C:\WATCOM

set PATH=%WATCOM%\BINNT;%WATCOM%\BINW;%PATH%
set EDPATH=%WATCOM%\EDDAT
set INCLUDE=%WATCOM%\H;%WATCOM%\H\NT

wcl386 -bt=nt -l=nt -zq -za99 -fe=tpc.exe ..\unix\tpc\tpc.c
if errorlevel 1 exit /b 255
if exist tpc.obj del tpc.obj
