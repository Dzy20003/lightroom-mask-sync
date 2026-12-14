@echo off
setlocal
set "REF=%~1"
if "%REF%"=="" set /p REF=Reference frame file name: 
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_group.ps1" -Ref "%REF%"
pause
