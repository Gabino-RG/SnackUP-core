@echo off
powershell.exe -NoProfile -File "%~dp0tools\start_integrated_local.ps1"
if errorlevel 1 (
  echo No se pudo iniciar SnackUP. Conserva el mensaje para revisarlo.
  pause
  exit /b 1
)
echo.
echo Alumnos: http://localhost:18080/
echo Cocina: http://cocina.localhost:18080/
echo Administracion: http://administracion.localhost:18080/
echo Buzon de pruebas local: http://localhost:8025/
pause
