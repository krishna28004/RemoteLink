@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-RemoteLinkWebRtcPilot.ps1"
if errorlevel 1 (
  echo.
  echo RemoteLink WebRTC pilot did not finish. Review the message above and try again.
  pause
)
endlocal
