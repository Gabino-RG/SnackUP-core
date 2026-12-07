"""Exercise Windows mailbox ownership without starting or stopping a process."""
import json
from pathlib import Path
import subprocess
import sys

import pytest


POWERSHELL = Path('C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe')
HELPER = Path(__file__).resolve().parents[2] / 'tools/manage_local_mailbox.ps1'
pytestmark = pytest.mark.skipif(sys.platform != 'win32' or not POWERSHELL.is_file(), reason='Windows control script')


def ps_literal(value):
    return "'" + str(value).replace("'", "''") + "'"


@pytest.fixture
def mailbox_fixture(tmp_path):
    runtime = tmp_path / 'private-runtime'
    runtime.mkdir()
    binary = runtime / 'mailpit.exe'
    binary.write_bytes(b'not executed')
    private = runtime / 'services.json'
    private.write_text(json.dumps({'schema_version': 1, 'smtp': {
        'enabled': True, 'mode': 'local_capture', 'host': '127.0.0.1',
        'port': 1025, 'starttls': False, 'from': 'snackup@example.test',
    }}), encoding='utf-8')
    config = runtime / 'config.json'
    config.write_text(json.dumps({'mailpit_path': str(binary), 'services_file': str(private)}), encoding='utf-8')
    return runtime, binary, config


MOCKS = r'''
$global:MailboxTestStarted = $false
$global:MailboxTestFakeProcess = $null
$global:MailboxTestStopCalls = 0
$global:MailboxTestSpawnCalls = 0
$global:MailboxTestEnvironmentAtSpawn = -1
$global:MailboxTestForeignPort = $false
$global:MailboxTestSpawnFailure = $false
function Get-NetTCPConnection {
    [CmdletBinding()] param([string]$State)
    if ($global:MailboxTestForeignPort) {
        [pscustomobject]@{LocalPort=1025;LocalAddress='127.0.0.1';OwningProcess=999999}
    } elseif ($global:MailboxTestStarted) {
        foreach ($port in @(1025,8025)) {
            [pscustomobject]@{LocalPort=$port;LocalAddress='127.0.0.1';OwningProcess=555555}
        }
    }
}
function Get-CimInstance {
    [CmdletBinding()] param([string]$ClassName,[string]$Filter)
    return $global:MailboxTestFakeProcess
}
function Start-Process {
    [CmdletBinding()] param([string]$FilePath,[string]$ArgumentList,[string]$WorkingDirectory,
        [string]$WindowStyle,[switch]$PassThru,[string]$RedirectStandardOutput,[string]$RedirectStandardError)
    $global:MailboxTestSpawnCalls++
    $global:MailboxTestEnvironmentAtSpawn = @(Get-ChildItem Env: | Where-Object { $_.Name -like 'MP_*' }).Count
    if ($WindowStyle -ne 'Hidden') { throw 'Visible process was requested.' }
    if ($global:MailboxTestSpawnFailure) { throw 'test-spawn-failure' }
    $global:MailboxTestStarted = $true
    $global:MailboxTestFakeProcess = [pscustomobject]@{ProcessId=555555;ExecutablePath=$FilePath;
        CommandLine=('"' + $FilePath + '" ' + $ArgumentList);CreationDate=[DateTime]::UtcNow}
    return [pscustomobject]@{Id=555555}
}
function Stop-Process {
    [CmdletBinding()] param([int]$Id)
    $global:MailboxTestStopCalls++
    if ($Id -ne 555555) { throw 'Attempted to stop a foreign process.' }
    $global:MailboxTestFakeProcess = $null
    $global:MailboxTestStarted = $false
}
function Wait-Process { [CmdletBinding()] param([int]$Id,[int]$Timeout) }
function Invoke-WebRequest {
    [CmdletBinding()] param([string]$Uri,[switch]$UseBasicParsing,[int]$TimeoutSec)
    if ($Uri -ne 'http://127.0.0.1:8025/readyz') { throw 'Unexpected network destination.' }
    return [pscustomobject]@{StatusCode=200}
}
function Write-Host { param([Parameter(ValueFromRemainingArguments=$true)]$Message) }
'''


def run_control(tmp_path, config, code):
    runner = tmp_path / 'control-check.ps1'
    runner.write_text(
        "$ErrorActionPreference = 'Stop'\n" + MOCKS + '\n'
        + '$helper = ' + ps_literal(HELPER) + '\n'
        + '$config = ' + ps_literal(config) + '\n' + code,
        encoding='utf-8-sig')
    result = subprocess.run([str(POWERSHELL), '-NoProfile', '-NonInteractive', '-File', str(runner)],
                            capture_output=True, text=True, timeout=20)
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


def test_control_script_parses_under_windows_powershell(tmp_path, mailbox_fixture):
    _, _, config = mailbox_fixture
    result = run_control(tmp_path, config, r'''
$tokens=$null; $errors=$null
[System.Management.Automation.Language.Parser]::ParseFile($helper,[ref]$tokens,[ref]$errors) | Out-Null
@{errors=@($errors).Count} | ConvertTo-Json
''')
    assert result['errors'] == 0


def test_stopped_status_does_not_claim_delivery_or_spawn(tmp_path, mailbox_fixture):
    _, _, config = mailbox_fixture
    result = run_control(tmp_path, config, '& $helper -Action Status -ConfigPath $config')
    assert result['status'] == 'stopped'
    assert result['configured'] is True
    assert result['ownedProcess'] is False
    assert result['externalDelivery'] is False
    assert result['deliveryVerified'] is False


def test_start_never_adopts_or_stops_a_foreign_port(tmp_path, mailbox_fixture):
    _, _, config = mailbox_fixture
    result = run_control(tmp_path, config, r'''
$global:MailboxTestForeignPort=$true
try { & $helper -Action Start -ConfigPath $config; throw 'Expected refusal.' }
catch { $message=$_.Exception.Message }
@{refused=$message.Contains('ocupados sin registro propio');starts=$global:MailboxTestSpawnCalls;stops=$global:MailboxTestStopCalls} | ConvertTo-Json
''')
    assert result == {'refused': True, 'starts': 0, 'stops': 0}


def test_spawn_removes_relay_environment_and_restores_it_even_on_failure(tmp_path, mailbox_fixture):
    _, _, config = mailbox_fixture
    result = run_control(tmp_path, config, r'''
$env:MP_SMTP_RELAY_ALL='true'
$env:MP_WEBHOOK_URL='http://unused.example.test'
$global:MailboxTestSpawnFailure=$true
try { & $helper -Action Start -ConfigPath $config; throw 'Expected failure.' }
catch { $message=$_.Exception.Message }
@{failed=$message.Contains('test-spawn-failure');atSpawn=$global:MailboxTestEnvironmentAtSpawn;
    relayRestored=($env:MP_SMTP_RELAY_ALL -eq 'true');hookRestored=($env:MP_WEBHOOK_URL -eq 'http://unused.example.test')} | ConvertTo-Json
''')
    assert result == {'failed': True, 'atSpawn': 0, 'relayRestored': True, 'hookRestored': True}


def test_reused_pid_is_not_stopped(tmp_path, mailbox_fixture):
    runtime, _, config = mailbox_fixture
    result = run_control(tmp_path, config, r'''
& $helper -Action Start -ConfigPath $config
$global:MailboxTestFakeProcess.CreationDate=$global:MailboxTestFakeProcess.CreationDate.AddMinutes(1)
try { & $helper -Action Stop -ConfigPath $config; throw 'Expected refusal.' }
catch { $message=$_.Exception.Message }
@{refused=$message.Contains('PID del buzon fue reutilizado');stops=$global:MailboxTestStopCalls} | ConvertTo-Json
''')
    assert result == {'refused': True, 'stops': 0}
    assert (runtime / 'mailbox-owned.json').is_file()


def test_repeated_start_reuses_owned_process_and_stop_preserves_database(tmp_path, mailbox_fixture):
    runtime, _, config = mailbox_fixture
    mailbox = runtime / 'mailbox'
    mailbox.mkdir()
    (mailbox / 'mailpit.db').write_bytes(b'existing mailbox must survive')
    result = run_control(tmp_path, config, r'''
$env:MP_MAX_AGE='1h'
& $helper -Action Start -ConfigPath $config
& $helper -Action Start -ConfigPath $config
$command=$global:MailboxTestFakeProcess.CommandLine
& $helper -Action Stop -ConfigPath $config
@{starts=$global:MailboxTestSpawnCalls;stops=$global:MailboxTestStopCalls;noAutoPrune=$command.Contains('--max 0');
    environmentRestored=($env:MP_MAX_AGE -eq '1h')} | ConvertTo-Json
''')
    assert result == {'starts': 1, 'stops': 1, 'noAutoPrune': True, 'environmentRestored': True}
    assert (mailbox / 'mailpit.db').read_bytes() == b'existing mailbox must survive'
    assert not (runtime / 'mailbox-owned.json').exists()


def test_stop_with_no_ownership_leaves_foreign_mailbox_alone(tmp_path, mailbox_fixture):
    _, _, config = mailbox_fixture
    result = run_control(tmp_path, config, r'''
$global:MailboxTestForeignPort=$true
& $helper -Action Stop -ConfigPath $config
@{starts=$global:MailboxTestSpawnCalls;stops=$global:MailboxTestStopCalls} | ConvertTo-Json
''')
    assert result == {'starts': 0, 'stops': 0}


@pytest.mark.parametrize('changes', [
    {'host': '192.168.1.10'}, {'port': 1026}, {'starttls': 'false'},
    {'enabled': 'true'}, {'user': 'provider-user'}, {'password_file': 'unread-secret-file'},
])
def test_invalid_capture_configuration_does_not_spawn(tmp_path, mailbox_fixture, changes):
    runtime, _, config = mailbox_fixture
    services_path = runtime / 'services.json'
    settings = json.loads(services_path.read_text(encoding='utf-8'))
    settings['smtp'].update(changes)
    services_path.write_text(json.dumps(settings), encoding='utf-8')
    result = run_control(tmp_path, config, r'''
$refused=$false
try { & $helper -Action Start -ConfigPath $config }
catch { $refused=$true }
@{refused=$refused;starts=$global:MailboxTestSpawnCalls;stops=$global:MailboxTestStopCalls} | ConvertTo-Json
''')
    assert result == {'refused': True, 'starts': 0, 'stops': 0}
