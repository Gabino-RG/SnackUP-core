"""Fingerprint regression tests; only temporary files, no services or real secrets."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / 'tools/local_runtime.ps1'
POWERSHELL = Path('C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe')


def ps_literal(value):
    return "'" + str(value).replace("'", "''") + "'"


@unittest.skipUnless(sys.platform == 'win32' and POWERSHELL.is_file(), 'Windows runtime helper')
class RuntimeFingerprintTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='snackup-runtime-test-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / 'checkout'
        self.private = self.root / 'private'
        self.private.mkdir()
        for relative in ('backend/requirements.lock', 'backend/snackup/config.py',
                         'tools/integrated_server.py', 'tools/integration_services.py'):
            path = self.repo / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('test source', encoding='utf-8')
        self.python = self.private / 'venv/Scripts/python.exe'
        self.python.parent.mkdir(parents=True)
        self.python.write_bytes(b'test launcher; never executed')
        self.config = self.private / 'config.json'
        self.services_file = self.private / 'services.json'
        self.config.write_text(json.dumps({'services_file': str(self.services_file),
                                           'secret_key': 'private-config-canary'}), encoding='utf-8')
        self.services = {'schema_version': 1}
        self.write_services()

    def write_services(self):
        self.services_file.write_text(json.dumps(self.services), encoding='utf-8')

    def run_fingerprint(self, python=None):
        runner = self.root / 'fingerprint-check.ps1'
        runner.write_text(
            "$ErrorActionPreference = 'Stop'\nSet-StrictMode -Version Latest\n"
            + '. ' + ps_literal(HELPER) + '\n'
            + 'Get-SnackUpRuntimeFingerprint -ConfigPath ' + ps_literal(self.config)
            + ' -Repo ' + ps_literal(self.repo)
            + ' -PythonPath ' + ps_literal(python or self.python) + '\n', encoding='utf-8-sig')
        return subprocess.run([str(POWERSHELL), '-NoProfile', '-NonInteractive', '-File', str(runner)],
                              capture_output=True, text=True, timeout=20)

    def fingerprint(self, python=None):
        result = self.run_fingerprint(python)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        self.assertRegex(result.stdout.strip(), r'^[0-9a-f]{64}$')
        return result.stdout.strip()

    def test_unchanged_runtime_is_stable_and_prints_only_digest(self):
        self.assertEqual(self.fingerprint(), self.fingerprint())

    def test_other_venv_with_identical_launcher_changes_fingerprint(self):
        alternate = self.private / 'alternate-venv/Scripts/python.exe'
        alternate.parent.mkdir(parents=True)
        alternate.write_bytes(self.python.read_bytes())
        self.assertNotEqual(self.fingerprint(), self.fingerprint(alternate))

    def test_python_replaced_in_place_changes_fingerprint(self):
        before = self.fingerprint()
        self.python.write_bytes(b'updated launcher; never executed')
        self.assertNotEqual(before, self.fingerprint())

    def configure_secret(self, provider, secret_file):
        if provider == 'smtp':
            self.services['smtp'] = {'enabled': True, 'user': 'test-provider-user',
                                     'password_file': str(secret_file)}
        else:
            key = {'fcm': 'credentials_file', 'apns': 'key_file', 'webpush': 'private_key_file'}[provider]
            self.services['push'] = {'enabled': True, provider: {key: str(secret_file)}}
        self.write_services()

    def assert_rotation_detected(self, provider):
        secret = self.private / (provider + '-private.txt')
        secret.write_text('test-secret-before', encoding='utf-8')
        self.configure_secret(provider, secret)
        before = self.fingerprint()
        secret.write_text('test-secret-after', encoding='utf-8')
        self.assertNotEqual(before, self.fingerprint())

    def test_smtp_password_rotation_is_detected(self):
        self.assert_rotation_detected('smtp')

    def test_fcm_credentials_rotation_is_detected(self):
        self.assert_rotation_detected('fcm')

    def test_apns_key_rotation_is_detected(self):
        self.assert_rotation_detected('apns')

    def test_webpush_key_rotation_is_detected(self):
        self.assert_rotation_detected('webpush')

    def test_disabled_services_do_not_open_missing_secret_files(self):
        missing = self.private / 'missing-secret-canary.txt'
        self.services = {'schema_version': 1,
                         'smtp': {'enabled': False, 'user': 'test', 'password_file': str(missing)},
                         'push': {'enabled': False, 'fcm': {'credentials_file': str(missing)},
                                  'apns': {'key_file': str(missing)},
                                  'webpush': {'private_key_file': str(missing)}}}
        self.write_services()
        before = self.fingerprint()
        missing.write_text('should-never-be-read', encoding='utf-8')
        self.assertEqual(before, self.fingerprint())
        missing.write_text('rotated-but-still-disabled', encoding='utf-8')
        self.assertEqual(before, self.fingerprint())

    def test_local_capture_does_not_require_provider_secrets(self):
        self.services['smtp'] = {'enabled': True, 'mode': 'local_capture', 'host': '127.0.0.1',
                                 'port': 1025, 'starttls': False, 'from': 'snackup@example.test'}
        self.write_services()
        self.fingerprint()

    def test_absent_services_file_is_supported(self):
        self.config.write_text('{}', encoding='utf-8')
        self.services_file.unlink()
        self.fingerprint()

    def test_active_missing_secret_fails_without_disclosing_config_or_secret_path(self):
        self.configure_secret('smtp', self.private / 'sensitive-path-canary.txt')
        result = self.run_fingerprint()
        self.assertNotEqual(result.returncode, 0)
        output = result.stdout + result.stderr
        self.assertIn('No se pudo verificar la huella', output)
        for canary in ('sensitive-path-canary', 'private-config-canary', 'test-provider-user'):
            self.assertNotIn(canary, output)

    def test_invalid_private_json_fails_without_echoing_its_content(self):
        self.services_file.write_text('{"password": "malformed-json-secret-canary", broken}', encoding='utf-8')
        result = self.run_fingerprint()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('malformed-json-secret-canary', result.stdout + result.stderr)

if __name__ == '__main__':
    unittest.main()
