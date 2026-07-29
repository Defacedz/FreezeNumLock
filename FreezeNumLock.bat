@echo off
REM ---------------------------------------------------------------------------
REM  FreezeNumLock - double-click launcher
REM
REM  Runs the PowerShell script with an execution policy bypass so it works on a
REM  stock Windows install. The script shows a menu and elevates itself when the
REM  chosen action needs administrator rights.
REM ---------------------------------------------------------------------------

title FreezeNumLock

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0FreezeNumLock.ps1"

echo.
pause
