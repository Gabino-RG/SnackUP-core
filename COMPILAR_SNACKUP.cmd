@echo off
powershell.exe -NoProfile -File "%~dp0tools\build_integrated_local.ps1"
if errorlevel 1 echo No se pudo compilar; se conservan las ultimas compilaciones publicadas.
pause
