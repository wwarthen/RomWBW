@echo off
setlocal

set TOOLS=..\..\..\Tools
set PATH=%TOOLS%\tpc;%PATH%

tpc hello.pas -o hello.com || exit /b

if not exist ..\..\..\Binary\Apps\Pascal mkdir ..\..\..\Binary\Apps\Pascal
copy /Y hello.com ..\..\..\Binary\Apps\Pascal\ || exit /b
