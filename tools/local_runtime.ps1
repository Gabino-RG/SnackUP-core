#Requires -Version 5.1
# Shared resolution only. Never creates environments, databases or credentials.
function Resolve-SnackUpPython {
    param([string]$ConfigPath, [string]$PythonPath, [string]$Repo)
    $candidates = @()
    if ($PythonPath) {
        $candidates = @($PythonPath)
    } else {
        if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
            try { $localConfig = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json }
            catch { throw 'La configuracion local no contiene JSON valido.' }
            if ($localConfig.PSObject.Properties.Name -contains 'python_path') {
                if (-not ($localConfig.python_path -is [string]) -or -not $localConfig.python_path) {
                    throw 'python_path debe indicar el interprete del entorno local.'
                }
                $candidates = @($localConfig.python_path)
            }
        }
        if ($candidates.Count -eq 0) {
            $candidates = @(
                (Join-Path (Split-Path -Parent $ConfigPath) 'runtime/backend-venv/Scripts/python.exe'),
                (Join-Path $Repo 'backend/.venv/Scripts/python.exe')
            )
        }
    }
    foreach ($candidate in $candidates) {
        if ([IO.Path]::IsPathRooted($candidate) -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }
    throw 'Falta Python del backend. Configura python_path en el config.json privado o usa -PythonPath. Consulta INTEGRACION_LOCAL.md.'
}

function Get-SnackUpRuntimeFingerprint {
    param([string]$ConfigPath, [string]$Repo, [Parameter(Mandatory=$true)][string]$PythonPath)
    # Optional keys must remain optional under the launcher's StrictMode.
    function Get-OptionalValue($Object, [string]$Name) {
        if ($null -eq $Object) { return $null }
        $property = $Object.PSObject.Properties[$Name]
        if ($null -ne $property) { return $property.Value }
    }
    try {
        $runtimeConfig = Get-Content -LiteralPath $ConfigPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $paths = @($ConfigPath, $PythonPath, (Join-Path $Repo 'backend/requirements.lock'),
            (Join-Path $Repo 'tools/integrated_server.py'), (Join-Path $Repo 'tools/integration_services.py'))
        $servicesFile = Get-OptionalValue $runtimeConfig 'services_file'
        if ($servicesFile) {
            $paths += $servicesFile
            $services = Get-Content -LiteralPath $servicesFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            $smtp = Get-OptionalValue $services 'smtp'
            $smtpEnabled = Get-OptionalValue $smtp 'enabled'
            if ($smtpEnabled -is [bool] -and $smtpEnabled) {
                $smtpUser = Get-OptionalValue $smtp 'user'
                $passwordFile = Get-OptionalValue $smtp 'password_file'
                if ($smtpUser -and $passwordFile) { $paths += $passwordFile }
            }
            $push = Get-OptionalValue $services 'push'
            $pushEnabled = Get-OptionalValue $push 'enabled'
            if ($pushEnabled -is [bool] -and $pushEnabled) {
                foreach ($provider in @(@('fcm', 'credentials_file'), @('apns', 'key_file'), @('webpush', 'private_key_file'))) {
                    $providerConfig = Get-OptionalValue $push $provider[0]
                    $secretFile = Get-OptionalValue $providerConfig $provider[1]
                    if ($secretFile) { $paths += $secretFile }
                }
            }
        }
        # Include paths as well as bytes: different venvs can have identical launchers.
        # Disabled providers never add or open their referenced credential files.
        $paths += @(Get-ChildItem -LiteralPath (Join-Path $Repo 'backend/snackup') -File -Recurse -Filter '*.py' -ErrorAction Stop |
            Select-Object -ExpandProperty FullName)
        $parts = @($paths | Sort-Object -Unique | ForEach-Object {
            $absolute = [IO.Path]::GetFullPath($_)
            $stream = [IO.File]::OpenRead($absolute)
            try {
                $fileHasher = [Security.Cryptography.SHA256]::Create()
                try {
                    $digest = ([BitConverter]::ToString($fileHasher.ComputeHash($stream))).Replace('-', '').ToLowerInvariant()
                    $absolute + ':' + $digest
                } finally { $fileHasher.Dispose() }
            } finally { $stream.Dispose() }
        })
        $hasher = [Security.Cryptography.SHA256]::Create()
        try {
            return ([BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes(($parts -join "`n"))))).Replace('-', '').ToLowerInvariant()
        } finally { $hasher.Dispose() }
    } catch {
        throw 'No se pudo verificar la huella del entorno local. Revisa los archivos de configuracion, el interprete y las credenciales de los servicios activos; no se muestra su contenido.'
    }
}
