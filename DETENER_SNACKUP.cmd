@echo off
powershell.exe -NoProfile -File "%~dp0tools\stop_integrated_local.ps1" -StopPostgres
if errorlevel 1 echo No se confirmo la parada; revisa el mensaje anterior.
pause
