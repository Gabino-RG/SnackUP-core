#Requires -Version 5.1
<#
.SYNOPSIS
Compiles all three local REST portals before replacing any served build.
Preserves previous builds; never starts services or modifies the database.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $env:USERPROFILE 'Documents/JC/SnackUP-Integracion-Local/config.json'),
    [string]$FlutterPath,
    [string]$PythonPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
. (Join-Path $PSScriptRoot 'local_runtime.ps1')
$ConfigPath = [IO.Path]::GetFullPath($ConfigPath)
$runtime = Split-Path -Parent $ConfigPath
$checker = Join-Path $PSScriptRoot 'verify_local_builds.py'
$lock = $null

function Resolve-Flutter {
    if ($FlutterPath) {
        $candidate = [IO.Path]::GetFullPath($FlutterPath)
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { throw 'FlutterPath no existe.' }
        return $candidate
    }
    $command = Get-Command flutter.bat -ErrorAction SilentlyContinue
    if (-not $command) { $command = Get-Command flutter -ErrorAction SilentlyContinue }
    if ($command) { return $command.Source }
    foreach ($project in @($repo, (Join-Path $repo 'app'))) {
        $packageConfig = Join-Path $project '.dart_tool/package_config.json'
        if (-not (Test-Path -LiteralPath $packageConfig -PathType Leaf)) { continue }
        $packages = Get-Content -LiteralPath $packageConfig -Raw | ConvertFrom-Json
        $flutterPackage = @($packages.packages | Where-Object name -eq 'flutter')
        if ($flutterPackage.Count -ne 1) { continue }
        $uri = [Uri]::new([Uri]::new($packageConfig), [string]$flutterPackage[0].rootUri)
        if (-not $uri.IsFile) { continue }
        $sdk = Split-Path -Parent (Split-Path -Parent $uri.LocalPath.TrimEnd('\', '/'))
        $candidate = Join-Path $sdk 'bin/flutter.bat'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    throw 'No se encontro Flutter. Indica -FlutterPath o prepara las dependencias de ambos proyectos.'
}
function Resolve-Python {
    return Resolve-SnackUpPython -ConfigPath $ConfigPath -PythonPath $PythonPath -Repo $repo
}
function Assert-WorkspacePath([string]$Value) {
    $absolute = [IO.Path]::GetFullPath($Value)
    if (-not $absolute.StartsWith($repo + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Una ruta de compilacion sale de esta copia del repositorio; no se movio ningun archivo.'
    }
    $current = $absolute
    while ($current -and $current -ne $repo) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'La ruta de compilacion contiene un enlace o junction; no se modifico.'
            }
        }
        $current = Split-Path -Parent $current
    }
    return $absolute
}
function Assert-Offline {
    $listeners = @(Get-NetTCPConnection -LocalPort 18080 -State Listen -ErrorAction SilentlyContinue)
    if ($listeners.Count -gt 0) {
        throw 'Deten primero la instalacion local con stop_integrated_local.ps1; no se reemplazan builds servidos.'
    }
}
function Assert-Dependencies([string]$Project) {
    $packageConfig = Join-Path $Project '.dart_tool/package_config.json'
    if (-not (Test-Path -LiteralPath $packageConfig -PathType Leaf)) {
        throw 'Faltan dependencias Flutter. Ejecuta flutter pub get --enforce-lockfile en la raiz y en app.'
    }
    $packages = Get-Content -LiteralPath $packageConfig -Raw | ConvertFrom-Json
    foreach ($package in $packages.packages) {
        $uri = [Uri]::new([Uri]::new($packageConfig), [string]$package.rootUri)
        if (-not $uri.IsFile -or -not (Test-Path -LiteralPath (Join-Path $uri.LocalPath 'pubspec.yaml') -PathType Leaf)) {
            throw 'La cache de paquetes esta incompleta. Ejecuta flutter pub get --enforce-lockfile en la raiz y en app antes de compilar.'
        }
    }
}
function Run-Check([string[]]$Arguments) {
    & $python -B $checker @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'La verificacion de compilaciones fallo; revisa el mensaje anterior.' }
}

try {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw 'Falta config.json de la instalacion existente; no se crea ni sustituye la base de datos.'
    }
    try { $configuration = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json }
    catch { throw 'La configuracion privada no es JSON valido; no se muestra su contenido.' }
    $flutter = Resolve-Flutter
    $python = Resolve-Python
    $portals = @(
        @{ Name = 'users'; Config = 'students_web'; Project = $repo; Target = 'lib/main.dart'; Audience = ''; Output = 'build/web' },
        @{ Name = 'kitchen'; Config = 'kitchen_web'; Project = (Join-Path $repo 'app'); Target = 'lib/main_portal_api.dart'; Audience = 'cocina'; Output = 'app/build/kitchen/web' },
        @{ Name = 'administration'; Config = 'administration_web'; Project = (Join-Path $repo 'app'); Target = 'lib/main_portal_api.dart'; Audience = 'administracion'; Output = 'app/build/administration/web' }
    )
    foreach ($portal in $portals) {
        $portal.Destination = Assert-WorkspacePath (Join-Path $repo $portal.Output)
        if ($configuration.PSObject.Properties.Name -contains $portal.Config) {
            if ([IO.Path]::GetFullPath([string]$configuration.($portal.Config)) -ne $portal.Destination) {
                throw ('La configuracion apunta a otro build de ' + $portal.Name + '. Ajusta explicitamente esa ruta antes de compilar esta copia.')
            }
        }
        Assert-Dependencies $portal.Project
    }
    try { $lock = [IO.File]::Open((Join-Path $runtime 'control.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
    catch { throw 'Otro inicio, parada o compilacion local esta en curso.' }
    Assert-Offline
    $batch = Assert-WorkspacePath (Join-Path $repo ('build/local-integrated/' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)))
    $staging = Assert-WorkspacePath (Join-Path $batch 'staging')
    $previous = Assert-WorkspacePath (Join-Path $batch 'previous')
    New-Item -ItemType Directory -Path $staging, $previous -Force | Out-Null
    $sourceSnapshot = Join-Path $batch 'source-snapshot.json'
    Run-Check @('snapshot', '--repo', $repo, '--output', $sourceSnapshot)
    $versionLines = & $flutter --version --machine
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar la version de Flutter.' }
    try { $flutterVersion = ($versionLines -join "`n" | ConvertFrom-Json).flutterVersion }
    catch { throw 'Flutter no devolvio su version en formato esperado.' }
    foreach ($portal in $portals) {
        $portal.Staged = Assert-WorkspacePath (Join-Path $staging $portal.Name)
        $portal.Previous = Assert-WorkspacePath (Join-Path $previous $portal.Name)
        $flags = @('build', 'web', '--release', '--no-pub', '--target', $portal.Target,
                   '--output', $portal.Staged, '--no-web-resources-cdn', '--pwa-strategy=none')
        if ($portal.Audience) {
            $flags += @('--base-href', '/', '--dart-define=REVIEW_MODE=false',
                        "--dart-define=PORTAL_AUDIENCE=$($portal.Audience)", '--dart-define=API_BASE_URL=/api/legacy/v1/')
        }
        Write-Host ('Compilando ' + $portal.Name + ' sin sustituir la version anterior...')
        Push-Location -LiteralPath $portal.Project
        try {
            & $flutter @flags
            if ($LASTEXITCODE -ne 0) { throw ('Fallo el build de ' + $portal.Name + '. Se conservan las tres versiones anteriores.') }
        } finally { Pop-Location }
        Run-Check @('record', '--repo', $repo, '--directory', $portal.Staged, '--portal', $portal.Name,
                    '--snapshot', $sourceSnapshot, '--flutter-version', [string]$flutterVersion)
    }
    Run-Check @('check', '--repo', $repo, '--build-root', $staging)
    Assert-Offline
    $published = @()
    $archived = @()
    try {
        foreach ($portal in $portals) {
            $null = Assert-WorkspacePath $portal.Destination
            $null = Assert-WorkspacePath $portal.Previous
            $null = Assert-WorkspacePath $portal.Staged
            New-Item -ItemType Directory -Path (Split-Path -Parent $portal.Destination) -Force | Out-Null
            if (Test-Path -LiteralPath $portal.Destination) {
                Move-Item -LiteralPath $portal.Destination -Destination $portal.Previous
                $archived += $portal
            }
            Move-Item -LiteralPath $portal.Staged -Destination $portal.Destination
            $published += $portal
        }
        Run-Check @('check', '--repo', $repo, '--config', $ConfigPath)
    } catch {
        $originalFailure = $_
        # Move only exact verified paths, never recursively delete either build.
        $rollbackErrors = @()
        foreach ($portal in $published) {
            try {
                $null = Assert-WorkspacePath $portal.Destination
                $null = Assert-WorkspacePath $portal.Staged
                Move-Item -LiteralPath $portal.Destination -Destination $portal.Staged
            } catch { $rollbackErrors += $portal.Name }
        }
        foreach ($portal in $archived) {
            try {
                $null = Assert-WorkspacePath $portal.Previous
                $null = Assert-WorkspacePath $portal.Destination
                if (Test-Path -LiteralPath $portal.Destination) { throw 'El destino sigue ocupado.' }
                Move-Item -LiteralPath $portal.Previous -Destination $portal.Destination
            } catch { $rollbackErrors += $portal.Name }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw ('La publicacion fallo y requiere restauracion manual de los builds conservados en ' + $previous + '. No se borraron datos ni compilaciones anteriores.')
        }
        throw $originalFailure
    }
    Write-Host 'Los tres portales quedaron compilados y verificados. No se modificaron datos ni se iniciaron servicios.'
    Write-Host ('Builds anteriores conservados en: ' + $previous)
} finally {
    if ($lock) { $lock.Dispose() }
}
