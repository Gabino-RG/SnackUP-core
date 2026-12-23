"""Rehearse a trusted SnackUP bundle in a fresh, disposable PostgreSQL cluster."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import time


def checksum(path):
    with path.open('rb') as data:
        return hashlib.file_digest(data, 'sha256').hexdigest()


def validate_bundle(bundle):
    files = ('database.dump', 'media.tar.gz')
    for name in (*files, 'SHA256SUMS'):
        path = bundle / name
        if path.is_symlink() or not path.is_file() or not path.stat().st_size:
            raise ValueError('Missing or invalid backup component')
    manifest = (bundle / 'SHA256SUMS').read_text(encoding='ascii').splitlines()
    if sorted(manifest) != sorted(f'{checksum(bundle / name)}  {name}' for name in files):
        raise ValueError('Invalid checksums')


def restore_media(archive, directory, expected):
    """SnackUP writes one flat WebP file per upload. Do not follow archive paths."""
    directory.mkdir(mode=0o700)
    recovered = {}
    with tarfile.open(archive, 'r:gz') as source:
        for item in source:
            if item.isdir() and item.name in ('.', './'):
                continue
            name = item.name.removeprefix('./')
            if (not item.isfile() or not re.fullmatch(r'[A-Za-z0-9_-]+\.webp', name)
                    or name in recovered or item.size <= 0):
                raise ValueError('Unexpected media archive member')
            path = directory / name
            digest = hashlib.sha256()
            with source.extractfile(item) as data, path.open('xb') as output:
                while chunk := data.read(1024 * 1024):
                    output.write(chunk)
                    digest.update(chunk)
            if path.stat().st_size != item.size or checksum(path) != digest.hexdigest():
                raise ValueError('Restored media differs from archive')
            recovered[name] = item.size
    if any(recovered.get(name) != size for name, size in expected.items()):
        raise ValueError('Active media missing or wrong size')
    return {'activeMedia': len(expected), 'restoredFiles': len(recovered),
            'extraFiles': len(recovered) - len(expected)}


@contextmanager
def temporary_postgres(pg_bin):
    """Never use a supplied DSN, existing PGDATA or production service."""
    if not pg_bin.is_absolute():
        raise ValueError('Use absolute PostgreSQL bin directory')
    with socket.socket() as probe:
        probe.bind(('127.0.0.1', 0))
        port = probe.getsockname()[1]
    root = Path(tempfile.gettempdir()).resolve()
    work = Path(tempfile.mkdtemp(prefix='snackup-restore-', dir=root)).resolve()
    if work.parent != root or not work.name.startswith('snackup-restore-'):
        raise RuntimeError('Invalid temporary directory')
    data = work / 'data'
    pid_file = data / 'postmaster.pid'
    # Do not forward application secrets or libpq configuration to a rehearsal.
    env = {key: value for key, value in os.environ.items()
           if not key.upper().startswith(('PG', 'SNACKUP_', 'POSTGRES_', 'REDIS_', 'SMTP_'))}
    env.update(PGHOST='127.0.0.1', PGPORT=str(port), PGUSER='restore_admin',
               PGPASSWORD=secrets.token_hex(32), PGCONNECT_TIMEOUT='5', PGCLIENTENCODING='UTF8')

    def run(program, *args, timeout=120):
        binary = pg_bin / (program + ('.exe' if os.name == 'nt' else ''))
        # On Windows a pg_ctl child can keep an inherited stdout pipe open until shutdown.
        stdout = subprocess.PIPE if program == 'psql' else subprocess.DEVNULL
        completed = subprocess.run([binary, *args], cwd=work, env=env, check=True, timeout=timeout,
                                   stdin=subprocess.DEVNULL, stdout=stdout, stderr=subprocess.DEVNULL,
                                   creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        return (completed.stdout or b'').decode('utf-8')

    def query(statement, database='postgres'):
        return run('psql', '-X', '-qAtw', '-v', 'ON_ERROR_STOP=1', '-d', database, '-c', statement).strip()

    try:
        pwfile = work / 'pw'
        pwfile.write_text(env['PGPASSWORD'] + '\n', encoding='ascii')
        run('initdb', '-D', data, '-U', env['PGUSER'], '--pwfile', pwfile,
            '-A', 'scram-sha-256', '--no-locale', '--encoding=UTF8')
        pwfile.unlink()
        with (data / 'postgresql.conf').open('a', encoding='ascii') as config:
            config.write(f"\nlisten_addresses = '127.0.0.1'\nport = {port}\nunix_socket_directories = ''\n")
        run('pg_ctl', '-D', data, '-l', work / 'server.log', '-w', 'start')
        if Path(query('SHOW data_directory')).resolve() != data or int(query('SELECT inet_server_port()')) != port:
            raise RuntimeError('Unverified temporary cluster')
        yield work, run, query
    finally:
        if pid_file.exists():
            run('pg_ctl', '-D', data, '-m', 'fast', '-w', 'stop')
        if pid_file.exists() or work.resolve() != work or work.parent != root:
            raise RuntimeError('Temporary cluster cleanup failed')
        shutil.rmtree(work)


def verify(bundle, pg_bin):
    started = time.monotonic()
    bundle = bundle.resolve(strict=True)
    validate_bundle(bundle)
    with temporary_postgres(pg_bin) as (work, run, query):
        query('CREATE ROLE rehearsal NOSUPERUSER NOCREATEDB NOCREATEROLE NOLOGIN')
        query('CREATE DATABASE snackup_rehearsal OWNER rehearsal TEMPLATE template0')
        run('pg_restore', '--no-password', '--no-owner', '--no-privileges', '--no-tablespaces',
            '--single-transaction', '--exit-on-error', '--role=rehearsal', '--dbname=snackup_rehearsal',
            bundle / 'database.dump', timeout=3600)
        inventory = json.loads(query("""
            SET ROLE rehearsal;
            SELECT json_build_object(
                'tables', (SELECT count(*) FROM pg_tables WHERE schemaname = 'public'),
                'migrations', (SELECT count(*) FROM public.alembic_version),
                'users', (SELECT count(*) FROM public.users),
                'businesses', (SELECT count(*) FROM public.businesses),
                'products', (SELECT count(*) FROM public.products),
                'orders', (SELECT count(*) FROM public.orders),
                'items', (SELECT count(*) FROM public.order_items),
                'media', (SELECT json_object_agg(filename, size) FROM public.media_files WHERE deleted_at IS NULL)
            )
        """, database='snackup_rehearsal'))
        if inventory['migrations'] < 1:
            raise ValueError('Missing migration revision')
        files = restore_media(bundle / 'media.tar.gz', work / 'media', inventory.pop('media') or {})
    return {'verified': True, **inventory, **files, 'elapsedSeconds': round(time.monotonic() - started, 3)}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pg-bin', required=True, type=Path)
    parser.add_argument('bundle', type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(verify(args.bundle, args.pg_bin)))
    except Exception as error:
        # Never echo command lines, media names, rows, DSNs or SQL errors.
        print('Restore verification failed: ' + type(error).__name__, file=sys.stderr)
        sys.exit(1)
