#Requires -Version 5.1
# Compatibility entry: the three applications share one API on port 18080.
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $env:USERPROFILE 'Documents/JC/SnackUP-Integracion-Local/config.json'),
    [string]$PythonPath,
    [switch]$SinCompilar,
    [switch]$DemoLocal,
    [string]$ApiUrl,
    [int]$Puerto
)
$ErrorActionPreference = 'Stop'
if ($DemoLocal -or $ApiUrl -or $Puerto) {
    throw 'El perfil anterior de Alumnos separado se retiro de este acceso. Usa INICIAR_SNACKUP.cmd para la instalacion integrada; no se cambian bases ni reglas de registro.'
}
# SinCompilar is retained for old shortcuts. Building is always explicit now.
& (Join-Path $PSScriptRoot 'start_integrated_local.ps1') -ConfigPath $ConfigPath -PythonPath $PythonPath
Write-Host 'Alumnos: http://localhost:18080/ | Correo de prueba local: http://localhost:8025/'
