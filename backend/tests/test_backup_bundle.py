"""Exercise backup orchestration and file checks independently of production services."""
import hashlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile

import pytest

from deploy import verify_backup


@pytest.fixture
def backup_runner(tmp_path):
    shell = os.environ.get('SNACKUP_TEST_SH') or (shutil.which('sh') if os.name != 'nt' else None)
    if not shell and os.name == 'nt' and shutil.which('git'):
        candidate = Path(shutil.which('git')).parents[1] / 'usr/bin/sh.exe'
        if candidate.is_file():
            shell = str(candidate)
    if not shell:
        pytest.skip('A POSIX shell is required for Linux backup orchestration')
    tools = Path(shell).parent

    def posix(path):
        if os.name != 'nt':
            return str(path)
        absolute = Path(path).resolve()
        if len(absolute.drive) != 2 or absolute.drive[1] != ':':
            pytest.skip('MSYS backup test needs local drive paths')
        return '/' + absolute.drive[0].lower() + absolute.as_posix()[2:]

    repo = tmp_path / 'checkout'
    backend = repo / 'backend'
    backend.mkdir(parents=True)
    script = backend / 'backup.sh'
    script.write_text((Path(__file__).parents[1] / 'deploy/backup.sh').read_text(), encoding='utf-8', newline='\n')
    bin_dir = tmp_path / 'bin'
    bin_dir.mkdir()
    docker = bin_dir / 'docker'
    docker.write_text('''#!/bin/sh
case "$*" in
  *pg_dump*) printf 'PGDMP fixture'; [ "${TEST_FAIL_DUMP:-0}" = 0 ] ;;
  *"tar -C"*) cat "$TEST_MEDIA_ARCHIVE"; [ "${TEST_FAIL_MEDIA:-0}" = 0 ] ;;
  *"pg_restore --list"*) cat > /dev/null; [ "${TEST_FAIL_LIST:-0}" = 0 ] ;;
  *) exit 99 ;;
esac
''', encoding='utf-8', newline='\n')
    docker.chmod(0o700)
    archive = tmp_path / 'fixture.tar.gz'
    with tarfile.open(archive, 'w:gz') as tar:
        item = tarfile.TarInfo('image.txt')
        content = b'local fixture'
        item.size = len(content)
        tar.addfile(item, io.BytesIO(content))
    destination = tmp_path / 'backups'
    destination.mkdir()
    (destination / 'older-complete-backup').write_text('preserve')

    def run(*, verify=False, **variables):
        env = dict(os.environ, TEST_MEDIA_ARCHIVE=posix(archive), **variables)
        if verify:
            verifier = bin_dir / 'python3'
            verifier.write_text('''#!/bin/sh
set -eu
test "$1" = -I
test "$2" = deploy/verify_backup.py
test "$3" = --pg-bin
test "$4" = /postgres/bin
test -s "$5/database.dump"
test -s "$5/media.tar.gz"
test -s "$5/SHA256SUMS"
echo "restore invoked before publication"
exit "$TEST_RESTORE_EXIT"
''', encoding='utf-8', newline='\n')
            verifier.chmod(0o700)
        verify_args = '--verify /postgres/bin' if verify else ''
        # Shell sets PATH in POSIX form; Windows uses semicolons before MSYS
        # translates it, so do not construct a hybrid separator string here.
        result = subprocess.run([shell, '-c', f'export PATH="$1:$2:$PATH"; exec sh "$3" --unified {verify_args} "$4"',
                                 'backup-test', posix(bin_dir), posix(tools), posix(script), posix(destination)],
                                cwd=backend, env=env, capture_output=True, text=True, timeout=20)
        return result, destination

    run.has_checksums = subprocess.run([shell, '-c', 'export PATH="$1:$PATH"; command -v sha256sum',
                                        'backup-test', posix(tools)],
                                       capture_output=True, timeout=5).returncode == 0
    return run


def test_backup_publishes_valid_pair_and_relative_checksums(backup_runner):
    if not backup_runner.has_checksums:
        pytest.skip('The Linux success path requires GNU sha256sum; this reduced Windows shell does not include it')
    result, destination = backup_runner()
    assert result.returncode == 0, result.stderr
    bundles = list(destination.glob('snackup-*'))
    assert len(bundles) == 1
    bundle = bundles[0]
    for line in (bundle / 'SHA256SUMS').read_text().splitlines():
        expected, name = line.split(None, 1)
        assert name in {'database.dump', 'media.tar.gz'}
        assert hashlib.sha256((bundle / name).read_bytes()).hexdigest() == expected
    assert 'not a restoration test' in result.stdout
    assert (destination / 'older-complete-backup').read_text() == 'preserve'
    assert not list(destination.glob('.snackup-*'))


@pytest.mark.parametrize('failure', ['TEST_FAIL_DUMP', 'TEST_FAIL_MEDIA', 'TEST_FAIL_LIST'])
def test_failure_never_publishes_partial_backup_or_deletes_prior_one(backup_runner, failure):
    result, destination = backup_runner(**{failure: '1'})
    assert result.returncode != 0
    assert sorted(item.name for item in destination.iterdir()) == ['older-complete-backup']
    assert 'Backup bundle:' not in result.stdout


@pytest.mark.parametrize('code', [0, 1])
def test_verified_backup_requires_successful_rehearsal_before_publish(backup_runner, code):
    if not backup_runner.has_checksums:
        pytest.skip('The Linux publication step requires GNU sha256sum')
    result, destination = backup_runner(verify=True, TEST_RESTORE_EXIT=str(code))
    assert 'restore invoked before publication' in result.stdout
    assert result.returncode == code
    assert len(list(destination.glob('snackup-*'))) == (1 if code == 0 else 0)
    assert ('Backup bundle:' in result.stdout) == (code == 0)
    assert 'not a restoration test' not in result.stdout
    assert (destination / 'older-complete-backup').read_text() == 'preserve'
    assert not list(destination.glob('.snackup-*'))


@pytest.mark.parametrize('component', ['database.dump', 'media.tar.gz', 'SHA256SUMS'])
def test_restore_rejects_tampering_before_starting_postgres(tmp_path, component, monkeypatch):
    lines = []
    for name in ('database.dump', 'media.tar.gz'):
        artifact = tmp_path / name
        artifact.write_bytes(b'original')
        lines.append(f'{verify_backup.checksum(artifact)}  {name}\n')
    (tmp_path / 'SHA256SUMS').write_text(''.join(lines), encoding='ascii')
    verify_backup.validate_bundle(tmp_path)
    (tmp_path / component).write_bytes(b'changed')
    monkeypatch.setattr(verify_backup, 'temporary_postgres', lambda _: pytest.fail('Cluster must not start'))
    with pytest.raises(ValueError, match='checksums'):
        verify_backup.verify(tmp_path, tmp_path)


def media_archive(tmp_path, *names):
    archive = tmp_path / 'media.tar.gz'
    with tarfile.open(archive, 'w:gz') as tar:
        root = tarfile.TarInfo('./')
        root.type = tarfile.DIRTYPE
        tar.addfile(root)
        for name in names:
            item = tarfile.TarInfo(name)
            if name == 'link.webp':
                item.type = tarfile.SYMTYPE
                item.linkname = '../outside.webp'
                tar.addfile(item)
            else:
                item.size = 3
                tar.addfile(item, io.BytesIO(b'123'))
    return archive


def test_restore_writes_files_and_counts_additional_media(tmp_path):
    archive = media_archive(tmp_path, './product.webp', './extra.webp')
    result = verify_backup.restore_media(archive, tmp_path / 'media', {'product.webp': 3})
    assert (tmp_path / 'media/product.webp').read_bytes() == b'123'
    assert result == {'activeMedia': 1, 'restoredFiles': 2, 'extraFiles': 1}


def test_restore_supports_an_empty_new_media_volume(tmp_path):
    result = verify_backup.restore_media(media_archive(tmp_path), tmp_path / 'media', {})
    assert result == {'activeMedia': 0, 'restoredFiles': 0, 'extraFiles': 0}


@pytest.mark.parametrize('files', [
    ('../outside.webp',), ('link.webp',), ('a.webp', './a.webp'), ('nested/path.webp',),
])
def test_restore_rejects_unexpected_media_members(tmp_path, files):
    with pytest.raises(ValueError, match='Unexpected media'):
        verify_backup.restore_media(media_archive(tmp_path, *files), tmp_path / 'media', {})
    assert not (tmp_path / 'outside.webp').exists()


@pytest.mark.parametrize('expected', [{'missing.webp': 3}, {'product.webp': 4}])
def test_restore_rejects_inconsistent_database_and_media(tmp_path, expected):
    with pytest.raises(ValueError, match='Active media'):
        verify_backup.restore_media(media_archive(tmp_path, 'product.webp'), tmp_path / 'media', expected)
