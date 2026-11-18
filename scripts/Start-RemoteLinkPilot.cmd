@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-RemoteLinkPilot.ps1"
if errorlevel 1 (
  echo.
  echo RemoteLink setup did not finish. Review the message above and try again.
  pause
)
endlocal
