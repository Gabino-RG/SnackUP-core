"""Run all backend tests with owned disposable PostgreSQL and Redis services.

The application's PostgreSQL database and running services are not stopped or
changed. Redis listens on a private loopback port, requires a temporary password
and disables disk persistence. Raw failure diagnostics remain outside Git.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import time
import uuid
import venv
import xml.etree.ElementTree as ET

import psycopg
from psycopg import sql
from redis import Redis

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'outputs/unificacion-local-2026-12-07'))
from identity_qa_clone import source_connection_info, verify_cluster
from verify_local_restore import private_directory, table_fingerprints

PREFIX = 'snackup_release_tests_'


def now():
    return datetime.now(timezone.utc).isoformat()


def source_snapshot(kwargs):
    with psycopg.connect(dbname='snackup_integration', **kwargs) as connection:
        connection.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
        return table_fingerprints(connection)


def run(config_path, python_path=None):
    config_path, config, source_url, kwargs = source_connection_info(config_path)
    root = config_path.parent
    tag = uuid.uuid4().hex
    name = PREFIX + tag
    if name == source_url.database or len(name) > 63:
        raise RuntimeError('Unsafe temporary database name.')
    private = private_directory(root, 'qa-release-tests-' + tag)
    output = Path(__file__).parent / ('backend-postgres-' + tag)
    output.mkdir(exist_ok=False)
    requested_python = Path(python_path) if python_path else Path(config['python_path'])
    if not requested_python.is_absolute():
        raise RuntimeError('Expected an absolute private Python environment path.')
    source_python = requested_python.resolve(strict=True)
    if (not source_python.is_relative_to((root / 'runtime').resolve())
            or source_python.name.lower() != 'python.exe' or source_python.parent.name != 'Scripts'):
        raise RuntimeError('Expected a dedicated Python environment inside the private runtime.')
    source_packages = (source_python.parent.parent / 'Lib/site-packages').resolve(strict=True)
    source_versions = {distribution.metadata['Name'].lower().replace('_', '-'): distribution.version
                       for distribution in importlib.metadata.distributions(path=[str(source_packages)])}
    isolated_venv = private / 'venv'
    venv.EnvBuilder(with_pip=False, system_site_packages=False).create(isolated_venv)
    (isolated_venv / 'Lib/site-packages/snackup_local_dependencies.pth').write_text(
        str(source_packages) + '\n', encoding='utf-8')
    python = (isolated_venv / 'Scripts/python.exe').resolve(strict=True)
    caddy = (root / 'runtime/caddy-2.11.8/caddy.exe').resolve(strict=True)
    redis_binary = (root / 'runtime/redis-7.4.11/Redis-7.4.11-Windows-x64-cygwin/redis-server.exe').resolve(strict=True)
    with socket.socket() as port_probe:
        port_probe.bind(('127.0.0.1', 0))
        redis_port = port_probe.getsockname()[1]
    redis_password = secrets.token_hex(32)
    redis_config = private / 'redis.conf'
    redis_config.write_text(
        'bind 127.0.0.1\nprotected-mode yes\nport ' + str(redis_port) + '\n'
        'requirepass ' + redis_password + '\nsave ""\nappendonly no\ndaemonize no\n'
        'maxmemory 128mb\nmaxmemory-policy noeviction\n', encoding='ascii')
    redis_url = 'redis://:' + redis_password + '@127.0.0.1:' + str(redis_port) + '/0'
    dsn = source_url.set(database=name).render_as_string(hide_password=False)
    signing_secret = secrets.token_hex(32)
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith(('SNACKUP_', 'PG', 'PYTHON', 'REDIS')) and k != 'CADDY_BIN'}
    env.update(SNACKUP_TEST_DATABASE_URL=dsn, SNACKUP_DATABASE_URL=dsn,
               SNACKUP_TEST_REDIS_URL=redis_url, SNACKUP_ENVIRONMENT='test',
               SNACKUP_SECRET_KEY=signing_secret, CADDY_BIN=str(caddy),
               PYTHONDONTWRITEBYTECODE='1', PYTHONIOENCODING='utf-8',
               PYTHONNOUSERSITE='1', PYTHONUNBUFFERED='1')
    sources = sorted((REPO / 'backend').glob('tests/*.py'))
    sources += sorted((REPO / 'backend/snackup').glob('*.py'))
    sources += sorted((REPO / 'backend/contracts').glob('*.json'))
    sources += sorted((REPO / 'backend/deploy').rglob('*.py'))
    initial_hashes = {str(path.relative_to(REPO)).replace('\\', '/'): hashlib.sha256(path.read_bytes()).hexdigest()
                      for path in sources}
    source_before = source_snapshot(kwargs)
    locked = [line.strip().split('==', 1) for line in (REPO / 'backend/requirements.lock').read_text().splitlines()
              if '==' in line and not line.startswith('#')]
    lock_mismatches = []
    for package, expected in locked:
        actual = source_versions.get(package.lower().replace('_', '-'))
        if actual != expected:
            lock_mismatches.append({'package': package, 'locked': expected, 'installed': actual})
    result = {
        'startedAt': now(), 'selection': 'tests/ (complete backend suite)',
        'scope': 'Automated backend tests with real isolated PostgreSQL, Redis and Caddy. Not browser or load evidence.',
        'temporaryDatabasePrefix': PREFIX, 'sourceServicesStopped': False,
        'sourceDatabaseMutatedByRunner': False, 'databaseCreated': False, 'databaseRemoved': False,
        'newVirtualEnvironment': True, 'redisDedicated': True, 'redisPersistence': False,
        'redisBoundToLoopback': True, 'redisAuthenticationRequired': True,
        'redisStopped': False, 'sourceSha256': initial_hashes,
        'versions': {package: source_versions.get(package.lower().replace('_', '-')) for package in
                     ['pytest', 'fastapi', 'SQLAlchemy', 'psycopg', 'redis', 'httpx']},
        'pythonVersion': sys.version.split()[0], 'platform': sys.platform,
        'dependencySource': 'Existing local packages exposed read-only to a new venv; no downloads.',
        'sourceEnvironmentName': source_python.parent.parent.name,
        'dependencyLock': {'packages': len(locked), 'mismatches': lock_mismatches,
                           'sha256': hashlib.sha256((REPO / 'backend/requirements.lock').read_bytes()).hexdigest()},
    }
    state = private / 'state.json'
    state.write_text(json.dumps({'database': name, 'sourceConfig': str(config_path), 'repo': str(REPO)}, indent=2), encoding='utf-8')
    created = False
    redis_process = None
    broker = None
    return_code = 1
    started = time.monotonic()
    if lock_mismatches:
        result.update(runnerError='DependencyLockMismatch', exitCode=1, passedExecutedTests=False,
                      finishedAt=now(), counts={'passed': 0, 'failed': 0, 'skipped': 0})
        (output / 'resultados.json').write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
        print(json.dumps({'status': 'not_started', 'reason': 'DependencyLockMismatch',
                          'reportDirectory': str(output), 'mismatches': lock_mismatches}), flush=True)
        return 1

    def redact(raw):
        for hidden in [dsn, str(source_url), source_url.password, config.get('secret_key'),
                       redis_url, redis_password, signing_secret]:
            if hidden:
                raw = raw.replace(hidden, '[REDACTED]')
        return raw

    with psycopg.connect(dbname='postgres', autocommit=True, **kwargs) as admin:
        verify_cluster(admin, root)
        if admin.execute('SELECT 1 FROM pg_database WHERE datname=%s', (name,)).fetchone():
            raise RuntimeError('Temporary database already exists; refusing to run.')
        admin.execute(sql.SQL('CREATE DATABASE {} TEMPLATE template0').format(sql.Identifier(name)))
        created = True
        result['databaseCreated'] = True
        try:
            admin.execute(sql.SQL('REVOKE ALL ON DATABASE {} FROM PUBLIC').format(sql.Identifier(name)))
            with psycopg.connect(dbname=name, **kwargs) as target:
                target.execute('SET TRANSACTION READ ONLY')
                if (target.execute('SELECT current_database()').fetchone()[0] != name or
                    target.execute("SELECT count(*) FROM pg_tables WHERE schemaname='public'").fetchone()[0] != 0):
                    raise RuntimeError('Target is not the newly-created empty test database.')
                result['emptyDatabaseVerified'] = True
                result['versions']['postgres'] = target.execute('SHOW server_version').fetchone()[0]
            with (private / 'redis.log').open('wb') as redis_log:
                # The portable Redis uses Cygwin paths; a relative config name
                # is unambiguous in the exclusively owned working directory.
                redis_process = subprocess.Popen([str(redis_binary), redis_config.name], cwd=private,
                    env=env, stdout=redis_log, stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
                broker = Redis.from_url(redis_url, socket_connect_timeout=1, socket_timeout=3)
                for _ in range(100):
                    if redis_process.poll() is not None:
                        raise RuntimeError('The exclusively launched Redis exited before readiness.')
                    try:
                        if broker.ping():
                            break
                    except Exception:
                        time.sleep(.1)
                else:
                    raise RuntimeError('The exclusively launched Redis did not become ready.')
                result['versions']['redisServer'] = broker.info('server')['redis_version']
                if broker.dbsize() != 0:
                    raise RuntimeError('New isolated Redis is not empty.')
                result['emptyRedisVerified'] = True
                result['versions']['caddy'] = subprocess.check_output([str(caddy), 'version'],
                    creationflags=subprocess.CREATE_NO_WINDOW, text=True).strip().split()[0]
                private_junit = private / 'pytest.xml'
                command = [str(python), '-B', '-m', 'pytest', 'tests', '-q', '-ra', '--tb=no',
                           '--show-capture=no', '-p', 'no:cacheprovider', '--junitxml', str(private_junit)]
                print(json.dumps({'status': 'running', 'reportDirectory': str(output),
                                  'selection': 'complete backend suite', 'services': result['versions']}), flush=True)
                with (private / 'pytest-private.log').open('wb') as log:
                    completed = subprocess.run(command, cwd=REPO / 'backend', env=env, stdout=log,
                        stderr=subprocess.STDOUT, timeout=1800, creationflags=subprocess.CREATE_NO_WINDOW)
                return_code = completed.returncode
                raw = (private / 'pytest-private.log').read_text(encoding='utf-8', errors='replace')
                (output / 'pytest.log').write_text(redact(raw), encoding='utf-8')
                if private_junit.is_file():
                    cases = []
                    for case in ET.parse(private_junit).getroot().iter('testcase'):
                        failed = case.find('failure') is not None or case.find('error') is not None
                        skipped = case.find('skipped')
                        status = 'failed' if failed else 'skipped' if skipped is not None else 'passed'
                        entry = {'name': case.attrib['name'], 'class': case.attrib.get('classname'),
                                 'seconds': float(case.attrib.get('time', '0')), 'status': status}
                        if skipped is not None:
                            entry['reason'] = skipped.attrib.get('message', '')
                        cases.append(entry)
                    result['cases'] = cases
                result['exitCode'] = return_code
                contract = REPO / 'backend/reports/contract-responses.json'
                if contract.is_file():
                    (output / 'contract-responses.json').write_text(redact(contract.read_text(encoding='utf-8')), encoding='utf-8')
        except BaseException as error:
            result['runnerError'] = type(error).__name__
            result['exitCode'] = return_code
        finally:
            if broker is not None:
                try:
                    broker.shutdown(nosave=True)
                except Exception:
                    pass
                broker.close()
            if redis_process is not None:
                try:
                    redis_process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    redis_process.terminate()
                    redis_process.wait(timeout=10)
                result['redisStopped'] = redis_process.poll() is not None
            if created:
                verify_cluster(admin, root)
                result['connectionsClosedDuringCleanup'] = admin.execute(
                    'SELECT count(*) FROM pg_stat_activity WHERE datname=%s', (name,)).fetchone()[0]
                admin.execute('SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname=%s', (name,))
                admin.execute(sql.SQL('DROP DATABASE {}').format(sql.Identifier(name)))
                result['databaseRemoved'] = admin.execute('SELECT 1 FROM pg_database WHERE datname=%s', (name,)).fetchone() is None
            cases = result.get('cases', [])
            result['counts'] = {status: sum(case['status'] == status for case in cases)
                                for status in ('passed', 'failed', 'skipped')}
            result['elapsedSeconds'] = round(time.monotonic() - started, 3)
            result['finishedAt'] = now()
            result['sourcesUnchangedDuringRun'] = all(path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == initial_hashes[str(path.relative_to(REPO)).replace('\\', '/')]
                                                      for path in sources)
            result['dependencyLock']['unchangedDuringRun'] = (
                hashlib.sha256((REPO / 'backend/requirements.lock').read_bytes()).hexdigest()
                == result['dependencyLock']['sha256'])
            source_after = source_snapshot(kwargs)
            result['principalFingerprintUnchanged'] = source_before == source_after
            result['principalBefore'] = {'tables': len(source_before), 'rows': sum(row[0] for row in source_before.values())}
            result['principalAfter'] = {'tables': len(source_after), 'rows': sum(row[0] for row in source_after.values())}
            result['passedExecutedTests'] = bool(return_code == 0 and cases and not result['counts']['failed']
                                                 and result['databaseRemoved'] and result['redisStopped'])
            (output / 'resultados.json').write_text(redact(json.dumps(result, ensure_ascii=False, indent=2)), encoding='utf-8')
            state.write_text(json.dumps({'database': name, 'removed': result['databaseRemoved'],
                                         'redisStopped': result['redisStopped']}, indent=2), encoding='utf-8')
    print(json.dumps({'passedExecutedTests': result['passedExecutedTests'], **result['counts'],
                      'exitCode': return_code, 'databaseRemoved': result['databaseRemoved'], 'redisStopped': result['redisStopped'],
                      'sourcesUnchangedDuringRun': result['sourcesUnchangedDuringRun'],
                      'principalFingerprintUnchanged': result['principalFingerprintUnchanged'],
                      'reportDirectory': str(output), 'elapsedSeconds': result['elapsedSeconds']}), flush=True)
    return 0 if result['passedExecutedTests'] else 1


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', required=True, type=Path)
    parser.add_argument('--python', type=Path, help='Alternative existing venv under the private runtime; leaves main config unchanged.')
    args = parser.parse_args()
    try:
        raise SystemExit(run(args.config, args.python))
    except Exception as error:
        print('Isolated backend validation failed: ' + type(error).__name__ + '. Private diagnostics are not printed.', file=sys.stderr)
        raise SystemExit(1)
