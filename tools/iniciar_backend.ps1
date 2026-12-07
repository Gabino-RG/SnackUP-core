#Requires -Version 5.1
# Compatibility entry: all local portals now use the integrated installation.
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $env:USERPROFILE 'Documents/JC/SnackUP-Integracion-Local/config.json'),
    [string]$PythonPath
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'start_integrated_local.ps1') -ConfigPath $ConfigPath -PythonPath $PythonPath
