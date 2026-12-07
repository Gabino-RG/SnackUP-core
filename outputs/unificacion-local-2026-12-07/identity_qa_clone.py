"""Private PostgreSQL clone for real UI registration/recovery checks.

Never serves or changes the original database. Does not start a browser or fake
HTTP responses. Registration itself must be performed through the UI.
"""
from __future__ import annotations

import argparse
import contextlib
import csv
import hashlib
import io
import json
import os
from pathlib import Path
import re
import secrets
import socket
import subprocess
import sys
import uuid
import zipfile

import psycopg
from psycopg import sql
from sqlalchemy.engine import make_url

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tools'), str(REPO / 'backend')]
from integrated_server import configuration, local_settings, create_integrated_app
from verify_local_restore import private_directory, table_fingerprints

SOURCE_NAME = 'snackup_integration'
QA_PREFIX = 'snackup_identity_'
STATE_NAME = 'qa-state.json'


def write_json(path, value):
    Path(path).write_text(json.dumps(value, ensure_ascii=False, indent=2), encoding='utf-8')


def fingerprints(connection):
    return {name: {'rows': count, 'sha256': digest.hex()}
            for name, (count, digest) in table_fingerprints(connection).items()}


def source_connection_info(config_path):
    path = Path(config_path).resolve(strict=True)
    if path.is_relative_to(REPO) or path.name != 'config.json':
        raise RuntimeError('Expected private external config.json.')
    config = configuration(path)
    url = make_url(config['database_url'])
    if (url.host != '127.0.0.1' or url.port != 55432
            or url.username != 'snackup_local' or url.database != SOURCE_NAME
            or url.query or not url.password):
        raise RuntimeError('Source is not the known isolated integration database.')
    kwargs = dict(host=url.host, port=url.port, user=url.username,
                  password=url.password, connect_timeout=5)
    return path, config, url, kwargs


def verify_cluster(connection, root):
    actual = Path(connection.execute('SHOW data_directory').fetchone()[0]).resolve()
    if actual != (root / 'postgres-data').resolve():
        raise RuntimeError('Unexpected PostgreSQL cluster; no mutation performed.')


def load_state(state_path):
    state_path = Path(state_path).resolve(strict=True)
    state = json.loads(state_path.read_text(encoding='utf-8'))
    config_path, source, url, kwargs = source_connection_info(state['source_config'])
    root = config_path.parent
    tag = state.get('qa_id', '')
    if (not re.fullmatch('[a-f0-9]{32}', tag)
            or state.get('database') != QA_PREFIX + tag
            or state_path.name != STATE_NAME
            or state_path.parent != root / ('qa-identity-' + tag)
            or state.get('repo') != str(REPO)
            or state['database'] == SOURCE_NAME):
        raise RuntimeError('QA state ownership does not match this run.')
    return state_path, state, source, url, kwargs


def prepare(config_path, backup_dir):
    config_path, source, url, kwargs = source_connection_info(config_path)
    root = config_path.parent
    backup = Path(backup_dir).resolve(strict=True)
    if backup.parent != root or not backup.name.startswith('backup-'):
        raise RuntimeError('Backup must belong to the external integration root.')
    dump = backup / 'database.dump'
    media_zip = backup / 'media.zip'
    for artifact in (dump, media_zip):
        expected = artifact.with_suffix(artifact.suffix + '.sha256').read_text('ascii').split()[0]
        actual = hashlib.sha256(artifact.read_bytes()).hexdigest()
        if actual != expected:
            raise RuntimeError('Backup artifact checksum mismatch.')
    tag = uuid.uuid4().hex
    database_name = QA_PREFIX + tag
    private = private_directory(root, 'qa-identity-' + tag)
    media = private / 'media'
    media.mkdir()
    with zipfile.ZipFile(media_zip) as archive:
        for member in archive.infolist():
            target = (media / member.filename).resolve()
            if not target.is_relative_to(media):
                raise RuntimeError('Unsafe archived media path.')
            archive.extract(member, media)
    services = {'schema_version': 1,
                'smtp': {'enabled': True, 'mode': 'local_capture',
                         'host': '127.0.0.1', 'port': 1025, 'starttls': False,
                         'from': 'SnackUP QA local <snackup@example.test>'},
                'push': {'enabled': False}}
    write_json(private / 'services.json', services)
    qa_config = dict(source, database_url=url.set(database=database_name).render_as_string(hide_password=False),
                     secret_key=secrets.token_hex(32), media_dir=str(media),
                     services_file=str(private / 'services.json'))
    write_json(private / 'config.json', qa_config)
    short = tag[:10]
    roster_entry = {'email': f'registro.qa.{short}@utsjr.edu.mx',
                    'institutional_id': f'QA-LOCAL-{short.upper()}',
                    'display_name': 'Registro QA local', 'kind': 'student',
                    'career_id': 'qa-career-' + short, 'career_name': 'Carrera QA local',
                    'group_id': 'qa-group-' + short, 'group_name': 'Grupo QA local',
                    'is_active': 'true'}
    with (private / 'roster.csv').open('w', newline='', encoding='utf-8') as stream:
        writer = csv.DictWriter(stream, fieldnames=list(roster_entry))
        writer.writeheader()
        writer.writerow(roster_entry)
    state = {'schema_version': 1, 'qa_id': tag, 'database': database_name,
             'repo': str(REPO), 'source_config': str(config_path),
             'backup': str(backup), 'config': str(private / 'config.json'),
             'status': 'preparing', 'original_database_mutated': False}
    state_path = private / STATE_NAME
    write_json(state_path, state)
    environment = {k: v for k, v in os.environ.items() if not k.upper().startswith('PG')}
    environment.update(PGHOST=url.host, PGPORT=str(url.port), PGUSER=url.username,
                       PGPASSWORD=url.password)
    with psycopg.connect(dbname='postgres', autocommit=True, **kwargs) as admin:
        verify_cluster(admin, root)
        if admin.execute('SELECT 1 FROM pg_database WHERE datname=%s', (database_name,)).fetchone():
            raise RuntimeError('QA database already exists; refusing to reuse it.')
        with psycopg.connect(dbname=SOURCE_NAME, **kwargs) as original:
            original.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
            expected = fingerprints(original)
        state['source_fingerprints_before'] = expected
        admin.execute(sql.SQL('CREATE DATABASE {} TEMPLATE template0').format(sql.Identifier(database_name)))
        state['created_database'] = True
        write_json(state_path, state)
        admin.execute(sql.SQL('REVOKE ALL ON DATABASE {} FROM PUBLIC').format(sql.Identifier(database_name)))
        with (private / 'restore.log').open('wb') as log:
            proc = subprocess.run([str(root / 'runtime/pgsql/bin/pg_restore.exe'),
                                   '--exit-on-error', '--single-transaction', '--no-owner',
                                   '--no-password', '--dbname', database_name, str(dump)],
                                  env=environment, stdout=log, stderr=log,
                                  creationflags=subprocess.CREATE_NO_WINDOW)
        if proc.returncode:
            raise RuntimeError('QA restore failed; private state retained for cleanup.')
        with psycopg.connect(dbname=database_name, **kwargs) as cloned:
            cloned.execute('SET TRANSACTION READ ONLY')
            restored = fingerprints(cloned)
            if restored != expected:
                raise RuntimeError('Restored clone differs from original before test setup.')
            accounts = cloned.execute(
                "SELECT email, role, is_master FROM users WHERE is_active AND approval_status='approved' ORDER BY email"
            ).fetchall()
        state['clone_verified_before_setup'] = True
        state['source_tables'] = len(expected)
        state['source_rows'] = sum(item['rows'] for item in expected.values())
        write_json(state_path, state)
    # This is the same institutional importer as private production administration.
    # Settings point exclusively to the generated clone; original remains read-only.
    settings = local_settings(qa_config)
    if make_url(settings.database_url).database != database_name:
        raise RuntimeError('Importer target guard failed.')
    from snackup.cli import main as private_cli
    result_buffer = io.StringIO()
    with contextlib.redirect_stdout(result_buffer):
        if private_cli(['import-roster', str(private / 'roster.csv'), '--source',
                        'local-identity-qa-' + short, '--dry-run'], settings=settings):
            raise RuntimeError('QA roster validation failed.')
        if private_cli(['import-roster', str(private / 'roster.csv'), '--source',
                        'local-identity-qa-' + short], settings=settings):
            raise RuntimeError('QA roster import failed.')
    state['roster_import'] = [json.loads(line) for line in result_buffer.getvalue().splitlines() if line.strip()]
    qa_identities = {
        'student': dict(roster_entry, password='QaLocal-' + secrets.token_urlsafe(16) + '!',
                        new_password='QaNuevo-' + secrets.token_urlsafe(16) + '!'),
        'staff_request': {'email': f'cocina.qa.{short}@staff.example.edu', 'name': 'Cocina QA local',
                          'password': 'QaLocal-' + secrets.token_urlsafe(16) + '!'},
        'admin_request': {'email': f'admin.qa.{short}@staff.example.edu', 'name': 'Administracion QA local',
                          'password': 'QaLocal-' + secrets.token_urlsafe(16) + '!'},
        'existing_accounts': [{'email': email, 'role': role, 'is_master': master,
                               'new_password': 'QaRecuperar-' + secrets.token_urlsafe(16) + '!'}
                              for email, role, master in accounts],
        'scope': 'Disposable local clone only; never use these passwords in original database.'}
    write_json(private / 'identities.json', qa_identities)
    state.update(status='prepared', identities_file=str(private / 'identities.json'))
    with psycopg.connect(dbname=SOURCE_NAME, **kwargs) as original:
        original.execute('SET TRANSACTION READ ONLY')
        state['source_unchanged_after_prepare'] = fingerprints(original) == expected
    if not state['source_unchanged_after_prepare']:
        raise RuntimeError('Original data changed independently; review before testing.')
    write_json(state_path, state)
    print(json.dumps({'prepared': True, 'statePath': str(state_path),
                      'tablesVerified': state['source_tables'], 'rowsVerified': state['source_rows'],
                      'originalUnchanged': True, 'pushEnabled': False, 'serverStarted': False}))


def serve(state_path):
    state_path, state, source, source_url, kwargs = load_state(state_path)
    if state['status'] not in ('prepared', 'tested') or not state.get('clone_verified_before_setup'):
        raise RuntimeError('QA clone is not prepared.')
    config = json.loads(Path(state['config']).read_text('utf-8'))
    qa_url = make_url(config['database_url'])
    if qa_url != source_url.set(database=state['database']):
        raise RuntimeError('QA database URL changed; refusing to serve.')
    if Path(config['media_dir']).resolve() != state_path.parent / 'media':
        raise RuntimeError('QA media target changed.')
    services = json.loads(Path(config['services_file']).read_text('utf-8'))
    if (Path(config['services_file']).resolve() != state_path.parent / 'services.json'
            or services['smtp'] != {'enabled': True, 'mode': 'local_capture',
                                    'host': '127.0.0.1', 'port': 1025, 'starttls': False,
                                    'from': 'SnackUP QA local <snackup@example.test>'}
            or services.get('push') != {'enabled': False}):
        raise RuntimeError('QA services must remain captured and push disabled.')
    with socket.socket() as port_check:
        if port_check.connect_ex(('127.0.0.1', 18080)) == 0:
            raise RuntimeError('Port 18080 is occupied; no process was stopped.')
    with psycopg.connect(dbname=state['database'], **kwargs) as connection:
        connection.execute('SET TRANSACTION READ ONLY')
        if connection.execute('SELECT current_database()').fetchone()[0] != state['database']:
            raise RuntimeError('QA connection target mismatch.')
    # create_integrated_app has the real API, routing and scheduler. Only the DB,
    # signing key, private media and local service file are isolated for this run.
    app = create_integrated_app(config)
    import uvicorn
    print('QA clone server only; original database is not served.', flush=True)
    uvicorn.run(app, host='127.0.0.1', port=18080, workers=1, access_log=False, proxy_headers=False)


def status(state_path):
    _, state, _, _, kwargs = load_state(state_path)
    with psycopg.connect(dbname=SOURCE_NAME, **kwargs) as original:
        original.execute('SET TRANSACTION READ ONLY')
        unchanged = fingerprints(original) == state['source_fingerprints_before']
    print(json.dumps({'status': state['status'], 'originalUnchanged': unchanged,
                      'cloneVerifiedBeforeSetup': state.get('clone_verified_before_setup', False),
                      'sourceTables': state.get('source_tables'), 'sourceRows': state.get('source_rows')}))


def cleanup(state_path):
    state_path, state, _, _, kwargs = load_state(state_path)
    if not state.get('created_database'):
        raise RuntimeError('No created QA database is recorded.')
    with psycopg.connect(dbname='postgres', autocommit=True, **kwargs) as admin:
        verify_cluster(admin, Path(state['source_config']).parent)
        connected = admin.execute('SELECT count(*) FROM pg_stat_activity WHERE datname=%s',
                                  (state['database'],)).fetchone()[0]
        if connected:
            raise RuntimeError('QA database still has connections; stop the owned QA server first.')
        admin.execute(sql.SQL('DROP DATABASE IF EXISTS {}').format(sql.Identifier(state['database'])))
    state['status'] = 'removed'
    write_json(state_path, state)
    status(state_path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    prep = sub.add_parser('prepare')
    prep.add_argument('--config', required=True, type=Path)
    prep.add_argument('--backup', required=True, type=Path)
    for command in ('serve', 'status', 'cleanup'):
        item = sub.add_parser(command)
        item.add_argument('--state', required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == 'prepare':
            prepare(args.config, args.backup)
        else:
            globals()[args.command](args.state)
    except Exception as error:
        print('QA operation failed: ' + (str(error) if type(error) is RuntimeError else type(error).__name__)
              + '. Private values are not printed.', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
