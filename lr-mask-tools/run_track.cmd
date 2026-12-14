@echo off
rem Wrapper so Lightroom's LrTasks.execute does not have to quote two paths itself.
set PY=C:\lrmask\.venv\Scripts\python.exe
set SCRIPT=C:\lrmask\track_frames.py
set CONSOLE=%TEMP%\lrmask_track_console.txt
"%PY%" "%SCRIPT%" > "%CONSOLE%" 2>&1
exit /b %ERRORLEVEL%
