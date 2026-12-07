"""Read-only configuration gate, never a claim of tested production readiness.

Run before Compose with the backend dependencies installed. No values, tokens,
passwords or exception bodies are emitted. DNS, SMTP delivery and load require
separate acceptance tests against the eventual server.
"""
import argparse
import json
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

from dotenv import dotenv_values
from pydantic import ValidationError

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from snackup.config import Settings


class SuppliedSettings(Settings):
    @classmethod
    def settings_customise_sources(cls, settings_cls, init_settings, env_settings,
                                   dotenv_settings, file_secret_settings):
        # An unrelated inherited environment must not fill gaps in this file.
        return (init_settings,)


def public_dns_name(value):
    if not re.fullmatch(r'(?=.{1,253}$)[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', value or ''):
        return False
    labels = value.lower().split('.')
    if any(len(label) > 63 or label.startswith('-') or label.endswith('-') for label in labels):
        return False
    if labels[-1].isdigit() or labels[-1] in {'localhost', 'local', 'test', 'invalid', 'example'}:
        return False
    return not any(value.lower() == example or value.lower().endswith('.' + example)
                   for example in ('example.edu', 'example.com', 'example.org', 'example.net'))


def inspect(values, require_webpush=False):
    errors = []

    def fail(code, detail):
        errors.append({'code': code, 'detail': detail})

    domain = values.get('SNACKUP_DOMAIN', '')
    if not public_dns_name(domain):
        fail('PUBLIC_DNS_REQUIRED', 'SNACKUP_DOMAIN debe ser el nombre DNS real de Alumnos, sin esquema ni puerto.')
    for key in ('SNACKUP_KITCHEN_PUBLIC_ORIGIN', 'SNACKUP_ADMINISTRATION_PUBLIC_ORIGIN'):
        try:
            origin = urlsplit(values.get(key) or '')
            valid = origin.scheme == 'https' and public_dns_name(origin.hostname)
        except ValueError:
            valid = False
        if not valid:
            fail('STAFF_DNS_REQUIRED', key + ' requiere un origen HTTPS con DNS real.')
    secrets = [values.get(key, '') for key in ('POSTGRES_PASSWORD', 'SNACKUP_DB_PASSWORD', 'SNACKUP_SECRET_KEY')]
    for key, value in zip(('POSTGRES_PASSWORD', 'SNACKUP_DB_PASSWORD', 'SNACKUP_SECRET_KEY'), secrets):
        if not isinstance(value, str) or len(value) < 32 or len(set(value)) < 8:
            fail('SECRET_REQUIRED', key + ' requiere un secreto independiente generado aleatoriamente.')
    if all(secrets) and len(set(secrets)) != len(secrets):
        fail('SECRETS_REUSED', 'No reutilizar las claves de sesión y de los dos roles de base de datos.')
    if not re.fullmatch(r'[A-Za-z0-9_-]+', values.get('SNACKUP_DB_PASSWORD') or ''):
        fail('DATABASE_URL_PASSWORD', 'SNACKUP_DB_PASSWORD debe usar caracteres seguros para la URL; generar hexadecimal.')
    for key in ('POSTGRES_DB', 'POSTGRES_USER', 'SNACKUP_DB_USER'):
        if not re.fullmatch(r'[a-z_][a-z0-9_]{0,62}', values.get(key) or ''):
            fail('DATABASE_IDENTIFIER', key + ' requiere un identificador SQL simple de hasta 63 caracteres.')
    if values.get('POSTGRES_USER') == values.get('SNACKUP_DB_USER'):
        fail('DATABASE_ROLES', 'El rol administrativo de PostgreSQL debe ser distinto del rol de aplicación.')
    for key in ('SNACKUP_ADMIN_EMAIL_DOMAINS', 'SNACKUP_STUDENT_EMAIL_DOMAINS'):
        domains = [item.strip() for item in (values.get(key) or '').split(',') if item.strip()]
        if not domains or not all(public_dns_name(item) for item in domains):
            fail('INSTITUTIONAL_DOMAINS', key + ' requiere los dominios institucionales autorizados, sin comodines.')
    for key in ('SNACKUP_INSTITUTION_ID', 'SNACKUP_INSTITUTION_NAME', 'SNACKUP_CAFETERIA_ID', 'SNACKUP_CAFETERIA_NAME'):
        if not (values.get(key) or '').strip():
            fail('INSTITUTIONAL_IDENTITY', key + ' es obligatorio.')
    for key in ('TLS_ACME_EMAIL', 'SNACKUP_SMTP_FROM'):
        address = values.get(key) or ''
        local, _, hostname = address.rpartition('@')
        if not local or any(c.isspace() for c in local) or not public_dns_name(hostname):
            fail('MAIL_IDENTITY', key + ' requiere una dirección real de contacto/remitente.')
    if not public_dns_name(values.get('SNACKUP_SMTP_HOST')):
        fail('SMTP_REQUIRED', 'Configurar el servidor SMTP real; el buzón de captura local no acredita entrega externa.')
    if bool(values.get('SNACKUP_SMTP_USER')) != bool(values.get('SNACKUP_SMTP_PASSWORD')):
        fail('SMTP_CREDENTIAL_PAIR', 'Configurar juntos usuario y contraseña SMTP, o usar un relay autorizado sin ambos.')
    try:
        if not 1 <= int(values.get('SNACKUP_SMTP_PORT', '587')) <= 65535:
            raise ValueError
    except (ValueError, TypeError):
        fail('SMTP_PORT', 'SNACKUP_SMTP_PORT debe ser un puerto TCP válido.')
    try:
        if not 1 <= int(values.get('SNACKUP_WORKERS', '2')) <= 8:
            raise ValueError
    except (ValueError, TypeError):
        fail('WORKERS', 'SNACKUP_WORKERS debe estar entre 1 y 8.')
    config = {key.removeprefix('SNACKUP_').lower(): value for key, value in values.items()
              if key.startswith('SNACKUP_') and key.removeprefix('SNACKUP_').lower() in Settings.model_fields}
    config.update(environment='production', public_origin='https://' + (domain or ''),
                  redis_url='unix:///tmp/snackup-redis.sock?db=0',
                  database_url='postgresql+psycopg://snackup:configuration-check@db/snackup')
    try:
        SuppliedSettings(**config)
    except ValidationError as error:
        for item in error.errors(include_input=False, include_context=False, include_url=False):
            field = '.'.join(str(part) for part in item['loc']) or 'production'
            fail('INVALID_SETTINGS', 'Configuración inválida: ' + field + '. Revisar límites, TLS y separación de orígenes.')
    if require_webpush:
        key = values.get('SNACKUP_WEBPUSH_KEY_ON_HOST') or ''
        path = Path(key)
        try:
            if not path.is_absolute() or not path.is_file() or path.resolve().is_relative_to(ROOT.parent.resolve()):
                raise ValueError
            from cryptography.hazmat.primitives.serialization import load_pem_private_key
            from cryptography.hazmat.primitives.asymmetric.ec import EllipticCurvePrivateKey, SECP256R1
            private = load_pem_private_key(path.read_bytes(), password=None)
            if not isinstance(private, EllipticCurvePrivateKey) or not isinstance(private.curve, SECP256R1):
                raise ValueError
        except (OSError, ValueError, TypeError):
            fail('WEBPUSH_KEY', 'La clave VAPID debe ser PEM EC P-256, legible y estar en una ruta absoluta fuera del repositorio.')
        subject = values.get('SNACKUP_PUSH_WEBPUSH_SUBJECT') or ''
        if not ((subject.startswith('mailto:') and '@' in subject[7:])
                or (subject.startswith('https://') and public_dns_name(urlsplit(subject).hostname))):
            fail('WEBPUSH_CONTACT', 'Configurar un contacto VAPID mailto: o HTTPS válido.')
    return {'scope': 'configuration-only', 'passed': not errors, 'errors': errors,
            'pendingAcceptance': ['DNS y HTTPS reales', 'Entrega SMTP al destinatario autorizado',
                                  'Padrón autorizado e identidad', 'Push en dispositivos reales',
                                  'Carga con recursos definitivos', 'Restauración aislada y alertas operativas']}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--env-file', type=Path, required=True)
    parser.add_argument('--webpush', action='store_true', help='Validar también el override Web Push y su clave privada.')
    args = parser.parse_args()
    try:
        if not args.env_file.is_file():
            raise OSError
        values = dotenv_values(args.env_file, interpolate=False)
        result = inspect(values, args.webpush)
    except (OSError, UnicodeError, ValueError):
        result = {'scope': 'configuration-only', 'passed': False,
                  'errors': [{'code': 'ENV_FILE', 'detail': 'No se pudo validar el archivo de entorno privado.'}]}
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if result['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())
