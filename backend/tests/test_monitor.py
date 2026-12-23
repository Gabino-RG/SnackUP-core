"""Local HTTP integration and deterministic state checks for the external monitor."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import sys
import threading
import time

import pytest

from deploy import monitor


PORTAL = b'<html><base href="/"><script src="flutter_bootstrap.js" async></script></html>'
READY = b'{"status":"ready"}'


@contextmanager
def service(port=0):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            host = self.headers['Host'].split(':')[0]
            entry = (host, self.path)
            self.server.requests.append((entry, self.headers))
            number = sum(1 for key, _ in self.server.requests if key == entry)
            status, mime, body = 200, 'text/html', PORTAL
            if self.path == '/health/ready':
                mime, body = 'application/json', READY
                if self.server.degraded and number in (2, 3):
                    status, body = 503, b'private-service-data'
            elif host == 'cocina.localhost' and self.server.degraded and number == 1:
                time.sleep(0.35)
            if self.server.override:
                status, mime, body = self.server.override
            self.send_response(status)
            if status == 302:
                self.send_header('Location', '/secret')
            self.send_header('Content-Type', mime + '; charset=utf-8')
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Set-Cookie', 'forbidden=private-service-data')
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(('127.0.0.1', port), Handler) as server:
        server.requests = []
        server.degraded = False
        server.override = None
        thread = threading.Thread(target=server.serve_forever, kwargs={'poll_interval': 0.02}, daemon=True)
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join(timeout=3)


def options(port):
    return ['--students', f'http://localhost:{port}', '--kitchen', f'http://cocina.localhost:{port}',
            '--administration', f'http://administracion.localhost:{port}']


def events(output):
    return [json.loads(line) for line in output.splitlines()]


def test_cli_observes_http_outage_delay_and_recovery_without_exposing_responses():
    with service() as server:
        server.degraded = True
        command = [sys.executable, str(Path(monitor.__file__)), *options(server.server_port),
                   '--duration', '2s', '--interval', '0.1s', '--timeout', '2', '--slow-ms', '200']
        result = subprocess.run(command, capture_output=True, text=True, timeout=15)
    assert result.returncode == 1 and not result.stderr
    assert not any(s in result.stdout for s in ('localhost', 'private-service-data', 'forbidden'))
    rows = events(result.stdout)
    assert rows[0]['event'] == 'start'
    summary = rows[-1]
    assert summary['event'] == 'summary' and summary['exitCode'] == 1 and summary['completed']
    assert summary['elapsedSeconds'] >= 2 and summary['rounds'] >= 4
    assert summary['targets']['readiness']['failures'] == 2
    assert summary['targets']['kitchen']['maxMs'] >= 300
    incident = [e for e in rows if e.get('target') == 'readiness']
    assert [e['event'] for e in incident] == ['alert', 'recovery']
    assert incident[0]['reason'] == 'http' and incident[0]['status'] == 503
    assert any(e.get('reason') == 'slow' and e.get('target') == 'kitchen' for e in rows)
    assert any(e.get('event') == 'recovery' and e['target'] == 'kitchen' for e in rows)
    assert all(r['active'] is None and r['samples'] == summary['rounds'] for r in summary['targets'].values())
    assert {key for key, _ in server.requests} == {
        ('localhost', '/health/ready'), ('localhost', '/'),
        ('cocina.localhost', '/'), ('administracion.localhost', '/')}
    assert all('Cookie' not in h and 'Authorization' not in h for _, h in server.requests)


def test_socket_stop_and_restart_generate_one_alert_and_recovery(capsys):
    stats = monitor.Stats()

    def check():
        started = time.monotonic()
        status, reason = monitor.probe('readiness', url, 1)
        stats.record('readiness', status, reason, (time.monotonic() - started) * 1000, 5000)

    with service() as server:
        port = server.server_port
        url = monitor.origin(f'http://127.0.0.1:{port}')
        check()
    check()  # The listening socket has been closed.
    with service(port):
        check()
    alert, recovery = events(capsys.readouterr().out)
    assert alert['event'] == 'alert' and alert['reason'] in ('connection', 'timeout')
    assert recovery['event'] == 'recovery' and recovery['status'] == 200
    assert stats.samples == 3 and stats.failures == 1 and stats.active is None


def test_clean_run_and_invalid_content(capsys):
    with service() as server:
        assert monitor.main([*options(server.server_port), '--duration', '0.05s', '--slow-ms', '5000']) == 0
        start, summary = events(capsys.readouterr().out)
        assert start['event'] == 'start' and summary['rounds'] == 1
        assert summary['exitCode'] == 0 and summary['completed']
        url = monitor.origin(f'http://localhost:{server.server_port}')
        for override, expected in [
            ((302, 'text/html', PORTAL), 'http'),
            ((200, 'text/html', PORTAL), 'content'),
            ((200, 'application/json', b'{"status":"down"}'), 'content'),
            ((200, 'application/json', b'invalid'), 'content'),
            ((200, 'application/json', b' ' * monitor.MAX_BYTES + READY), 'body_size'),
        ]:
            server.override = override
            assert monitor.probe('readiness', url, 1)[1] == expected
        assert not any(key[1] == '/secret' for key, _ in server.requests)


@pytest.mark.parametrize('html', [
    b'<h1>Welcome</h1>', PORTAL.replace(b'"/"', b'"/paneles/"'), PORTAL + b'<base href="/">',
    PORTAL.replace(b'flutter_bootstrap.js', b'other.js'), b'<!--' + PORTAL + b'-->',
])
def test_portal_needs_the_actual_flutter_entrypoint(html):
    assert not monitor.valid_body('students', 'text/html', html)


@pytest.mark.parametrize('value', [
    'http://example.edu', 'http://192.168.0.1', 'http://localhost.example.edu', 'http://notlocalhost',
    'http://127.0.0.1@outside.invalid', 'https://example.edu?secret', 'https://example.edu#fragment',
    'https://example.edu/private', 'ftp://localhost', 'https://example.edu:0', 'https://example.edu:65536',
    'https://example.edu\\@localhost', 'https://example.edu\r\nFoo: bar',
])
def test_rejects_insecure_or_sensitive_origins(value):
    with pytest.raises(ValueError):
        monitor.origin(value)


def test_https_default_24_hour_duration_and_private_input_errors(capsys):
    assert monitor.origin('campus.example.edu').scheme == 'https'
    assert monitor.origin('http://[::1]:8080').hostname == '::1'
    assert monitor.seconds('24h') == 86400 and monitor.seconds('3m') == 180
    for value in ('0', '-1', 'nan', 'inf', '1day'):
        with pytest.raises(ValueError):
            monitor.seconds(value)
    for args in (['--students', 'https://secret@example.edu'], ['--unknown', 'secret'],
                 ['--kitchen', 'http://localhost:8888'], ['--slow-ms', '0']):
        with pytest.raises(SystemExit) as result:
            monitor.main([*options(8877), '--duration', '1s', *args])
        assert result.value.code == 2
        assert 'secret' not in capsys.readouterr().err


@pytest.mark.parametrize('stop, code', [(KeyboardInterrupt, 130), (monitor.Terminated, 143), (RuntimeError, 2)])
def test_incomplete_run_has_real_elapsed_time_and_nonzero_status(monkeypatch, capsys, stop, code):
    def stop_after_first(name, *_):
        if name == 'readiness':
            return 200, None
        raise stop('secret')
    monkeypatch.setattr(monitor, 'probe', stop_after_first)
    assert monitor.main([*options(8877), '--duration', '24h']) == code
    output = capsys.readouterr().out
    assert 'secret' not in output
    start, summary = events(output)
    assert not summary['completed'] and summary['exitCode'] == code and summary['rounds'] == 0
    assert 0 <= summary['elapsedSeconds'] < start['durationSeconds'] == 86400
    assert summary['targets']['readiness']['samples'] == 1
    assert summary['targets']['students']['meanMs'] is None
