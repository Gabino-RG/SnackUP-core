import importlib.util
import json
from pathlib import Path

import pytest


spec = importlib.util.spec_from_file_location('production_preflight', Path(__file__).parents[1] / 'deploy/unified/preflight.py')
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


def configured():
    # Fictional configuration only; no external connections or credentials.
    return {
        'SNACKUP_DOMAIN': 'snackup.universidad.edu.mx',
        'SNACKUP_KITCHEN_PUBLIC_ORIGIN': 'https://cocina.universidad.edu.mx',
        'SNACKUP_ADMINISTRATION_PUBLIC_ORIGIN': 'https://administracion.universidad.edu.mx',
        'POSTGRES_DB': 'snackup', 'POSTGRES_USER': 'postgres_admin', 'SNACKUP_DB_USER': 'snackup',
        'POSTGRES_PASSWORD': '0123456789abcdef' * 4,
        'SNACKUP_DB_PASSWORD': 'abcdef9876543210' * 4,
        'SNACKUP_SECRET_KEY': '13579abcdef24680' * 4,
        'SNACKUP_ADMIN_EMAIL_DOMAINS': 'universidad.edu.mx',
        'SNACKUP_STUDENT_EMAIL_DOMAINS': 'alumnos.universidad.edu.mx',
        'SNACKUP_INSTITUTION_ID': 'uni', 'SNACKUP_INSTITUTION_NAME': 'Universidad',
        'SNACKUP_CAFETERIA_ID': 'campus', 'SNACKUP_CAFETERIA_NAME': 'Cafetería',
        'TLS_ACME_EMAIL': 'operaciones@universidad.edu.mx',
        'SNACKUP_SMTP_FROM': 'snackup@universidad.edu.mx',
        'SNACKUP_SMTP_HOST': 'smtp.universidad.edu.mx', 'SNACKUP_SMTP_PORT': '587',
        'SNACKUP_SMTP_USER': 'snackup', 'SNACKUP_SMTP_PASSWORD': 'fixture-password',
        'SNACKUP_SMTP_STARTTLS': 'true',
    }


def test_complete_configuration_still_lists_acceptance_not_proven():
    result = preflight.inspect(configured())
    assert result['passed'] and result['scope'] == 'configuration-only'
    assert 'Carga con recursos definitivos' in result['pendingAcceptance']


@pytest.mark.parametrize(('key', 'value', 'code'), [
    ('SNACKUP_DOMAIN', 'snackup.example.edu', 'PUBLIC_DNS_REQUIRED'),
    ('SNACKUP_DOMAIN', 'localhost', 'PUBLIC_DNS_REQUIRED'),
    ('SNACKUP_DOMAIN', '127.0.0.1', 'PUBLIC_DNS_REQUIRED'),
    ('SNACKUP_KITCHEN_PUBLIC_ORIGIN', '', 'STAFF_DNS_REQUIRED'),
    ('SNACKUP_KITCHEN_PUBLIC_ORIGIN', 'https://snackup.universidad.edu.mx', 'INVALID_SETTINGS'),
    ('SNACKUP_KITCHEN_PUBLIC_ORIGIN', 'https://cocina.universidad.edu.mx/path', 'INVALID_SETTINGS'),
    ('SNACKUP_SECRET_KEY', 'x' * 64, 'SECRET_REQUIRED'),
    ('SNACKUP_DB_PASSWORD', '0123456789abcdef' * 4, 'SECRETS_REUSED'),
    ('SNACKUP_DB_PASSWORD', 'good-looking-but-not-url-safe@password-123', 'DATABASE_URL_PASSWORD'),
    ('SNACKUP_DB_USER', 'postgres_admin', 'DATABASE_ROLES'),
    ('SNACKUP_STUDENT_EMAIL_DOMAINS', '*.universidad.edu.mx', 'INSTITUTIONAL_DOMAINS'),
    ('SNACKUP_SMTP_HOST', '', 'SMTP_REQUIRED'),
    ('SNACKUP_SMTP_STARTTLS', 'false', 'INVALID_SETTINGS'),
    ('SNACKUP_SMTP_PORT', '0', 'SMTP_PORT'),
    ('SNACKUP_SMTP_PASSWORD', '', 'SMTP_CREDENTIAL_PAIR'),
    ('SNACKUP_SMTP_FROM', 'capture@example.edu', 'MAIL_IDENTITY'),
    ('SNACKUP_WORKERS', '9', 'WORKERS'),
    ('SNACKUP_ENABLE_TEST_MAILBOX', 'true', 'INVALID_SETTINGS'),
])
def test_rejects_incomplete_or_unsafe_deployment(key, value, code):
    values = configured()
    values[key] = value
    result = preflight.inspect(values)
    assert not result['passed']
    assert code in {error['code'] for error in result['errors']}


def test_does_not_inherit_missing_values_or_disclose_secrets(monkeypatch):
    values = configured()
    secret = values.pop('SNACKUP_SECRET_KEY')
    monkeypatch.setenv('SNACKUP_SECRET_KEY', secret)
    values['SNACKUP_WORKERS'] = secret
    serialized = json.dumps(preflight.inspect(values))
    assert secret not in serialized
    assert values['SNACKUP_SMTP_PASSWORD'] not in serialized
    assert 'SECRET_REQUIRED' in serialized and 'INVALID_SETTINGS' in serialized


def test_tls465_and_explicit_relay_without_auth_are_valid():
    values = configured()
    values.update(SNACKUP_SMTP_PORT='465', SNACKUP_SMTP_STARTTLS='false',
                  SNACKUP_SMTP_USER='', SNACKUP_SMTP_PASSWORD='')
    assert preflight.inspect(values)['passed']


def test_webpush_requires_real_private_key_and_contact(tmp_path):
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives import serialization
    key = ec.generate_private_key(ec.SECP256R1())
    path = tmp_path / 'vapid.pem'
    path.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                      serialization.NoEncryption()))
    values = configured()
    assert not preflight.inspect(values, require_webpush=True)['passed']
    values.update(SNACKUP_WEBPUSH_KEY_ON_HOST=str(path),
                  SNACKUP_PUSH_WEBPUSH_SUBJECT='mailto:operaciones@universidad.edu.mx')
    assert preflight.inspect(values, require_webpush=True)['passed']
    path.write_text('not a private key')
    result = preflight.inspect(values, require_webpush=True)
    assert 'WEBPUSH_KEY' in {error['code'] for error in result['errors']}
