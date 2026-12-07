#Requires -Version 5.1
<#
.SYNOPSIS
Controls only the recorded, loopback-only Mailpit process for this local copy.
.DESCRIPTION
Mail is captured in the private runtime directory. No relay, forwarder, webhook,
automatic pruning or remote version check is configured. Existing mail is kept.
#>
[CmdletBinding()]
param(
    [ValidateSet('Start', 'Stop', 'Status')][string]$Action = 'Status',
    [string]$ConfigPath = (Join-Path $env:USERPROFILE 'Documents/JC/SnackUP-Integracion-Local/config.json'),
    [ValidateRange(5, 60)][int]$StartupTimeoutSeconds = 30
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$ConfigPath = [IO.Path]::GetFullPath($ConfigPath)
$runtime = Split-Path -Parent $ConfigPath
$mailbox = Join-Path $runtime 'mailbox'
$database = [IO.Path]::GetFullPath((Join-Path $mailbox 'mailpit.db'))
$ownership = Join-Path $runtime 'mailbox-owned.json'
$lock = $null
$executable = $null
$settings = $null
# --max 0 disables automatic deletion, documented by Mailpit:
# https://mailpit.axllent.org/docs/configuration/email-storage/
$mailArguments = '--database "{0}" --smtp "127.0.0.1:1025" --listen "127.0.0.1:8025" --allowed-hosts "localhost:8025,127.0.0.1:8025" --max 0 --disable-version-check --smtp-disable-rdns --block-remote-css-and-fonts --hide-delete-all-button --smtp-relay-all=false' -f $database

function Read-PrivateJson([string]$Path, [string]$Label) {
    try { return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json }
    catch { throw ($Label + ' no es un JSON valido; no se muestra su contenido privado.') }
}
function Test-Field($Object, [string]$Name) {
    return $Object -and $Object.PSObject.Properties.Name -contains $Name
}
function Get-MailListeners {
    return ,@(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalPort -in @(1025, 8025) })
}
function Test-MailCommand($Process) {
    if (-not $Process -or -not $Process.CommandLine -or -not $Process.ExecutablePath) { return $false }
    $prefix = '"' + $Process.ExecutablePath + '" '
    $barePrefix = $Process.ExecutablePath + ' '
    # Windows PowerShell 5.1 can append ASCII whitespace after ArgumentList.
    # Keep the executable and all arguments exact; do not normalize anything
    # before the end or accept extra arguments, line breaks or Unicode padding.
    $command = $Process.CommandLine.TrimEnd([char[]]" `t")
    return $command -eq ($prefix + $mailArguments) -or
        $command -eq ($barePrefix + $mailArguments)
}
function Get-OwnedMailbox($Record) {
    foreach ($field in @('repo', 'config', 'database', 'executable', 'process_id', 'created_utc', 'smtp_port', 'web_port')) {
        if (-not (Test-Field $Record $field)) { throw 'Registro de propiedad incompleto; no se modifica ningun proceso.' }
    }
    if ($Record.repo -ne $repo -or $Record.config -ne $ConfigPath -or $Record.database -ne $database -or
        $Record.smtp_port -ne 1025 -or $Record.web_port -ne 8025 -or
        -not [IO.Path]::IsPathRooted($Record.executable) -or
        (Split-Path -Leaf $Record.executable) -ne 'mailpit.exe') {
        throw 'El registro del buzon no pertenece a esta copia y configuracion.'
    }
    try {
        $recordedId = [int]$Record.process_id
        $created = ([datetime]$Record.created_utc).ToUniversalTime().Ticks
        if ($recordedId -le 0) { throw 'Invalid process identifier.' }
    } catch { throw 'Identidad de proceso invalida en el registro del buzon.' }
    $found = Get-CimInstance Win32_Process -Filter "ProcessId=$recordedId"
    if (-not $found) { return $null }
    if (-not (Test-MailCommand $found) -or $found.ExecutablePath -ne $Record.executable -or
        $found.CreationDate.ToUniversalTime().Ticks -ne $created) {
        throw 'El PID del buzon fue reutilizado o no coincide con su ruta/comando. No se detuvo.'
    }
    return $found
}
function Save-MailOwnership($Process) {
    $record = [ordered]@{
        process_id = [int]$Process.ProcessId
        created_utc = $Process.CreationDate.ToUniversalTime().ToString('o')
        executable = $Process.ExecutablePath
        repo = $repo; config = $ConfigPath; database = $database
        smtp_port = 1025; web_port = 8025
    }
    [IO.File]::WriteAllText($ownership, ($record | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
}
function Test-MailReady($Process) {
    $listeners = Get-MailListeners
    if (@($listeners | Where-Object { $_.OwningProcess -ne $Process.ProcessId -or $_.LocalAddress -ne '127.0.0.1' }).Count -gt 0) {
        throw 'Un puerto del buzon pertenece a otro proceso o interfaz; se conserva sin cambios.'
    }
    if (@($listeners | Select-Object -ExpandProperty LocalPort -Unique).Count -ne 2) { return $false }
    try {
        $response = Invoke-WebRequest 'http://127.0.0.1:8025/readyz' -UseBasicParsing -TimeoutSec 2
        return $response.StatusCode -eq 200
    } catch { return $false }
}
function Test-LocalCaptureConfiguration {
    if (-not (Test-Field $settings 'services_file') -or -not $settings.services_file) { return $false }
    $servicesPath = $settings.services_file
    if (-not ($servicesPath -is [string]) -or -not [IO.Path]::IsPathRooted($servicesPath)) {
        throw 'services_file debe indicar un archivo privado absoluto fuera del repositorio.'
    }
    $servicesPath = [IO.Path]::GetFullPath($servicesPath)
    if ($servicesPath.StartsWith($repo + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'services_file debe permanecer fuera del repositorio.'
    }
    $services = Read-PrivateJson $servicesPath 'services_file'
    if (-not (Test-Field $services 'smtp')) { return $false }
    $smtp = $services.smtp
    if (-not (Test-Field $smtp 'enabled')) { return $false }
    if (-not ($smtp.enabled -is [bool])) { throw 'smtp.enabled debe ser un booleano JSON.' }
    if (-not $smtp.enabled) { return $false }
    if (-not (Test-Field $smtp 'mode') -or $smtp.mode -cne 'local_capture') { return $false }
    if (-not (Test-Field $smtp 'host') -or $smtp.host -ne '127.0.0.1' -or
        -not (Test-Field $smtp 'port') -or -not ($smtp.port -is [int] -or $smtp.port -is [long]) -or $smtp.port -ne 1025 -or
        -not (Test-Field $smtp 'starttls') -or -not ($smtp.starttls -is [bool]) -or $smtp.starttls -ne $false -or
        ((Test-Field $smtp 'user') -and $smtp.user) -or
        ((Test-Field $smtp 'password_file') -and $smtp.password_file)) {
        throw 'El buzon administrado requiere local_capture en 127.0.0.1:1025, sin TLS ni credenciales.'
    }
    return $true
}
try {
    if ((Split-Path -Leaf $ConfigPath) -ne 'config.json' -or
        $runtime.StartsWith($repo + '\', [StringComparison]::OrdinalIgnoreCase) -or $runtime -eq $repo -or
        $ConfigPath.IndexOfAny([char[]]"`r`n`"") -ge 0) {
        throw 'ConfigPath debe ser config.json, absoluto y fuera del repositorio.'
    }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw 'Falta config.json de la instalacion integrada; no se crea otra configuracion.'
    }
    $settings = Read-PrivateJson $ConfigPath 'config.json'
    try { $lock = [IO.File]::Open((Join-Path $runtime 'mailbox-control.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
    catch { throw 'Otro control del buzon local esta en curso.' }
    $record = $null
    $existing = $null
    if (Test-Path -LiteralPath $ownership -PathType Leaf) {
        $record = Read-PrivateJson $ownership 'El registro de propiedad'
        $existing = Get-OwnedMailbox $record
    }
    if ($Action -eq 'Stop') {
        if ($existing) {
            # Recheck immediately before stopping; never select a PID by port.
            $existing = Get-OwnedMailbox $record
            if ($existing) {
                Stop-Process -Id $existing.ProcessId -ErrorAction Stop
                Wait-Process -Id $existing.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
                if (Get-CimInstance Win32_Process -Filter "ProcessId=$($existing.ProcessId)") {
                    throw 'El buzon no termino; se conserva su registro para revisar el estado.'
                }
            }
        }
        if ($record) { Remove-Item -LiteralPath $ownership }
        Write-Host 'Buzon local detenido o ya cerrado. Se conservan todos sus archivos y mensajes.'
        return
    }
    $configured = Test-LocalCaptureConfiguration
    if ($Action -eq 'Status') {
        $ready = $false
        if ($existing) { $ready = Test-MailReady $existing }
        $state = if ($ready) { 'ready' } elseif ($existing) { 'starting-or-unavailable' } elseif ((Get-MailListeners).Count -gt 0) { 'ports-in-use-unowned' } else { 'stopped' }
        [ordered]@{ status = $state; configured = $configured; ownedProcess = [bool]$existing
            web = 'http://localhost:8025/'; smtpPort = 1025; persistent = $true
            externalDelivery = $false; deliveryVerified = $false } | ConvertTo-Json
        return
    }
    if (-not $configured) {
        Write-Host 'No se requiere buzon local: SMTP local_capture no esta habilitado.'
        return
    }
    if (-not (Test-Field $settings 'mailpit_path') -or -not ($settings.mailpit_path -is [string]) -or
        -not [IO.Path]::IsPathRooted($settings.mailpit_path)) {
        throw 'Configura mailpit_path con la ruta absoluta del ejecutable portable autorizado.'
    }
    $executable = [IO.Path]::GetFullPath($settings.mailpit_path)
    if ((Split-Path -Leaf $executable) -ne 'mailpit.exe' -or -not (Test-Path -LiteralPath $executable -PathType Leaf) -or
        $executable.StartsWith($repo + '\', [StringComparison]::OrdinalIgnoreCase) -or
        $executable.IndexOfAny([char[]]"`r`n`"") -ge 0) {
        throw 'mailpit_path debe apuntar a mailpit.exe fuera del repositorio; no se descarga automaticamente.'
    }
    if ($existing) {
        if ($existing.ExecutablePath -ne $executable) { throw 'El buzon propio usa otro ejecutable; no se reemplaza mientras este activo.' }
        if (Test-MailReady $existing) { Write-Host 'Buzon local ya listo: http://localhost:8025/'; return }
        throw 'El buzon propio sigue activo sin estar listo; revisa sus logs antes de volver a iniciar.'
    }
    if ((Get-MailListeners).Count -gt 0) { throw 'Los puertos 1025 o 8025 estan ocupados sin registro propio. No se detuvo ni adopto otro buzon.' }
    if ($record) { Remove-Item -LiteralPath $ownership }
    New-Item -ItemType Directory -Path $mailbox -Force | Out-Null
    $logs = Join-Path $runtime 'logs'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $inherited = @{}
    foreach ($entry in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'MP_*' })) {
        $inherited[$entry.Name] = $entry.Value
    }
    try {
        foreach ($name in $inherited.Keys) { [Environment]::SetEnvironmentVariable($name, $null, 'Process') }
        $launched = Start-Process -FilePath $executable -ArgumentList $mailArguments -WorkingDirectory $mailbox `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $logs "mailbox-$stamp.out.log") `
            -RedirectStandardError (Join-Path $logs "mailbox-$stamp.err.log")
    } finally {
        foreach ($name in $inherited.Keys) { [Environment]::SetEnvironmentVariable($name, $inherited[$name], 'Process') }
    }
    $initial = Get-CimInstance Win32_Process -Filter "ProcessId=$($launched.Id)"
    if (-not (Test-MailCommand $initial) -or $initial.ExecutablePath -ne $executable) {
        throw 'Mailpit termino o no coincide con su comando antes del registro; revisa los logs privados.'
    }
    Save-MailOwnership $initial
    $deadline = [DateTime]::UtcNow.AddSeconds($StartupTimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $current = Get-OwnedMailbox (Read-PrivateJson $ownership 'El registro de propiedad')
        if (-not $current) { throw 'Mailpit termino durante el inicio; se conservan sus logs y mensajes.' }
        if (Test-MailReady $current) {
            Write-Host 'Buzon local listo: http://localhost:8025/. Los correos se capturan en esta laptop.'
            return
        }
        Start-Sleep -Milliseconds 300
    }
    throw 'El buzon no alcanzo estado listo; se conserva el registro propio para revisar logs y detenerlo.'
} finally {
    if ($lock) { $lock.Dispose() }
}
