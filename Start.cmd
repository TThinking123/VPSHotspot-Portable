@echo off
if not exist "%ProgramData%\VpsHotspotPortable\profile.json" (
 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\Setup.ps1"
 exit /b
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\Toggle.ps1"
