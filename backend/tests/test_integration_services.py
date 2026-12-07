"""Local SMTP configuration boundaries; no database or network is used."""
import importlib.util
import json
import os
from pathlib import Path

import pytest
from pydantic import ValidationError

from snackup.config import Settings


_spec = importlib.util.spec_from_file_location(
    'snackup_local_services', Path(__file__).resolve().parents[2] / 'tools/integration_services.py')
services = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(services)


@pytest.fixture(autouse=True)
def isolated_settings_environment(monkeypatch):
    for key in list(os.environ):
        if key.upper().startswith('SNACKUP_'):
            monkeypatch.delenv(key)


@pytest.fixture
def configured_file(tmp_path):
    repo = tmp_path / 'repository'
    repo.mkdir()
    private = tmp_path / 'services.json'

    def write(smtp, **extra):
        private.write_text(json.dumps({'schema_version': 1, 'smtp': smtp, **extra}), encoding='utf-8')
        return {'services_file': str(private)}, repo

    return write


def capture_settings(**changes):
    return {
        'enabled': True, 'mode': 'local_capture', 'host': '127.0.0.1',
        'port': 1025, 'starttls': False, 'from': 'SnackUP local <snackup@example.test>',
        **changes,
    }


def backend_settings(overrides, **changes):
    return Settings(
        _env_file=None, secret_key='private-settings-test-only-1234567890',
        environment=changes.pop('environment', 'development'), **overrides, **changes)


def test_absent_services_remain_disabled():
    result = services.service_settings({}, Path(__file__).parents[2])
    assert result['smtp_host'] == result['smtp_from'] == ''
    assert result['smtp_starttls'] is True
    assert result['push_enabled'] is False


def test_local_capture_requires_explicit_launcher_opt_in(configured_file):
    config, repo = configured_file(capture_settings())
    with pytest.raises(services.ServiceConfigurationError, match='smtp.mode'):
        services.service_settings(config, repo)


@pytest.mark.parametrize('host', ['127.0.0.1', '::1'])
def test_explicit_capture_only_targets_literal_loopback(configured_file, host):
    config, repo = configured_file(capture_settings(host=host))
    result = services.service_settings(config, repo, allow_local_capture=True)
    assert result['smtp_host'] == host
    assert result['smtp_port'] == 1025
    assert result['smtp_starttls'] is False
    assert result['smtp_user'] == result['smtp_password'] == ''
    assert result['push_enabled'] is False


@pytest.mark.parametrize('host', [
    'localhost', 'mailpit', 'smtp.example.test', '192.168.1.5', '0.0.0.0',
    '127.0.0.2', '::', '::ffff:127.0.0.1', '127.0.0.1.example.test',
])
def test_capture_rejects_names_lan_and_noncanonical_loopback(configured_file, host):
    config, repo = configured_file(capture_settings(host=host))
    with pytest.raises(services.ServiceConfigurationError, match='smtp.host'):
        services.service_settings(config, repo, allow_local_capture=True)


@pytest.mark.parametrize('changes', [
    {'user': 'provider-user-secret'},
    {'password_file': 'unread-provider-secret-file'},
    {'user': 'provider-user-secret', 'password_file': 'unread-provider-secret-file'},
])
def test_capture_never_loads_provider_credentials(configured_file, changes):
    config, repo = configured_file(capture_settings(**changes))
    with pytest.raises(services.ServiceConfigurationError, match='smtp.user') as error:
        services.service_settings(config, repo, allow_local_capture=True)
    for value in changes.values():
        assert value not in str(error.value)


@pytest.mark.parametrize('changes', [{'starttls': True}, {'port': 465}])
def test_capture_rejects_ambiguous_tls_configuration(configured_file, changes):
    config, repo = configured_file(capture_settings(**changes))
    with pytest.raises(services.ServiceConfigurationError, match='smtp.starttls'):
        services.service_settings(config, repo, allow_local_capture=True)


@pytest.mark.parametrize('mode', ['provider', None])
def test_provider_still_requires_encrypted_smtp_even_on_loopback(configured_file, mode):
    smtp = capture_settings(mode=mode)
    if mode is None:
        smtp.pop('mode')
    config, repo = configured_file(smtp)
    with pytest.raises(services.ServiceConfigurationError, match='smtp.starttls'):
        services.service_settings(config, repo, allow_local_capture=True)


@pytest.mark.parametrize('port,starttls', [(587, True), (465, False), (1025, True)])
def test_provider_tls_configurations_are_preserved(configured_file, port, starttls):
    smtp = capture_settings(mode='provider', host='smtp.example.test', port=port, starttls=starttls)
    config, repo = configured_file(smtp)
    result = services.service_settings(config, repo)
    assert result['smtp_host'] == 'smtp.example.test'
    assert result['smtp_port'] == port
    assert result['smtp_starttls'] is starttls


def test_disabled_capture_does_not_read_credentials_or_require_opt_in(configured_file):
    config, repo = configured_file(capture_settings(enabled=False, password_file='nonexistent-private-file'))
    result = services.service_settings(config, repo)
    assert result['smtp_host'] == result['smtp_password'] == ''


def test_invalid_mode_diagnostic_never_echoes_input(configured_file):
    sensitive_input = 'do-not-echo-this-private-value'
    config, repo = configured_file(capture_settings(mode=sensitive_input))
    with pytest.raises(services.ServiceConfigurationError, match='smtp.mode') as error:
        services.service_settings(config, repo, allow_local_capture=True)
    assert sensitive_input not in str(error.value)


def test_local_capture_cannot_be_reused_as_production_settings(configured_file):
    config, repo = configured_file(capture_settings())
    result = services.service_settings(config, repo, allow_local_capture=True)
    with pytest.raises(ValidationError, match='Production SMTP requires TLS or STARTTLS') as error:
        backend_settings(result, environment='production',
                         database_url='postgresql+psycopg://localhost/not_connected',
                         public_origin='https://snackup.example.test',
                         redis_url='redis://127.0.0.1:6379/0',
                         admin_email_domains='example.test')
    assert 'private-settings-test-only' not in str(error.value)


def test_capture_diagnostic_does_not_claim_external_delivery(configured_file):
    config, repo = configured_file(capture_settings())
    settings = backend_settings(services.service_settings(config, repo, allow_local_capture=True))
    status = services.service_status(settings)
    assert status['email'] == {
        'configured': True, 'mode': 'local_capture',
        'encryptedTransportRequired': False, 'deliveryVerified': False,
    }
    serialized = json.dumps(status)
    assert 'snackup@example.test' not in serialized
    assert settings.secret_key not in serialized
    assert '127.0.0.1' not in serialized


def test_provider_diagnostic_keeps_encryption_and_redaction(configured_file):
    config, repo = configured_file(capture_settings(mode='provider', starttls=True))
    settings = backend_settings(services.service_settings(config, repo))
    status = services.service_status(settings)
    assert status['email']['mode'] == 'provider'
    assert status['email']['encryptedTransportRequired'] is True
    assert status['email']['deliveryVerified'] is False
