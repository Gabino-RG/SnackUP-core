"""Finite, read-only SnackUP availability monitor. Output is local JSON Lines."""
import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
from html.parser import HTMLParser
from http.client import HTTPConnection, HTTPException, HTTPSConnection
import ipaddress
import json
import math
import re
import signal
import ssl
import time
from urllib.parse import urlsplit


MAX_BYTES = 65536
# Python 3.12 on Windows can quantize monotonic() to ~15 ms. Use the
# high-resolution monotonic counter for both network samples and duration.
clock = time.perf_counter


class Arguments(argparse.ArgumentParser):
    def error(self, message):
        # argparse normally echoes the offending value, possibly a private URL.
        self.exit(2, 'Configuración inválida. Consulta --help y usa solo orígenes sin credenciales.\n')


def seconds(value):
    match = re.fullmatch(r'(\d+(?:\.\d+)?)([smh]?)', value)
    if not match:
        raise ValueError
    number = float(match[1]) * {'': 1, 's': 1, 'm': 60, 'h': 3600}[match[2]]
    if not math.isfinite(number) or number <= 0:
        raise ValueError
    return number


def origin(value):
    if not value.isascii() or re.search(r'[\x00-\x20\x7f@?#%\\]', value):
        raise ValueError
    url = urlsplit(value if '://' in value else 'https://' + value)
    host = url.hostname
    if not host or url.path not in ('', '/') or url.port == 0 or url.netloc.endswith(':'):
        raise ValueError
    try:
        local = ipaddress.ip_address(host).is_loopback
    except ValueError:
        if not all(re.fullmatch(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?', s) for s in host.split('.')):
            raise ValueError from None
        local = host == 'localhost' or host.endswith('.localhost')
    if url.scheme != 'https' and not (url.scheme == 'http' and local):
        raise ValueError
    return url


class PortalHTML(HTMLParser):
    def __init__(self):
        super().__init__()
        self.bases = []
        self.flutter = False

    def handle_starttag(self, tag, attrs):
        if tag == 'base':
            self.bases.append(dict(attrs).get('href'))
        if tag == 'script' and dict(attrs).get('src') == 'flutter_bootstrap.js':
            self.flutter = True


def valid_body(target, mime, data):
    if target == 'readiness':
        if mime != 'application/json':
            return False
        result = json.loads(data)
        return isinstance(result, dict) and result.get('status') == 'ready'
    if mime != 'text/html':
        return False
    page = PortalHTML()
    page.feed(data.decode('utf-8'))
    page.close()
    return page.bases == ['/'] and page.flutter


def probe(target, url, timeout):
    # No proxy environment, cookies, redirects or response data in logs.
    if url.scheme == 'https':
        connection = HTTPSConnection(url.hostname, url.port, timeout=timeout)
    else:
        # *.localhost must never resolve to a non-loopback address.
        host = '127.0.0.1' if url.hostname.endswith('localhost') else url.hostname
        connection = HTTPConnection(host, url.port, timeout=timeout)
    status = None
    try:
        path = '/health/ready' if target == 'readiness' else '/'
        connection.request('GET', path, headers={'Host': url.netloc, 'Cache-Control': 'no-cache',
                                                 'Connection': 'close', 'User-Agent': 'SnackUP-Monitor/1'})
        with connection.getresponse() as response:
            status = response.status
            if status != 200:
                return status, 'http'
            expected = response.length
            data = response.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES or (expected is not None and len(data) != expected):
                return status, 'body_size'
            if not valid_body(target, response.headers.get_content_type(), data):
                return status, 'content'
            return status, None
    except TimeoutError:
        return status, 'timeout'
    except ssl.SSLError:
        return status, 'tls'
    except (OSError, HTTPException):
        return status, 'connection'
    except (ValueError, RecursionError, AssertionError):
        return status, 'content'
    finally:
        connection.close()


def emit(event, **fields):
    print(json.dumps({'event': event, 'at': datetime.now(timezone.utc).isoformat(), **fields},
                     allow_nan=False), flush=True)


@dataclass
class Stats:
    samples: int = 0
    failures: int = 0
    slow: int = 0
    alerts: int = 0
    recoveries: int = 0
    total_ms: float = 0
    max_ms: float = 0
    active: str | None = None

    def record(self, target, status, reason, elapsed_ms, slow_ms):
        self.samples += 1
        self.total_ms += elapsed_ms
        self.max_ms = max(self.max_ms, elapsed_ms)
        if reason:
            self.failures += 1
        elif elapsed_ms >= slow_ms:
            reason = 'slow'
            self.slow += 1
        if reason == self.active:
            return
        if reason:
            self.alerts += 1
        else:
            self.recoveries += 1
        emit('alert' if reason else 'recovery', target=target, status=status,
             reason=reason, previous=self.active, latencyMs=round(elapsed_ms, 3))
        self.active = reason

    def summary(self):
        return {'samples': self.samples, 'failures': self.failures, 'slow': self.slow,
                'alerts': self.alerts, 'recoveries': self.recoveries, 'active': self.active,
                'meanMs': round(self.total_ms / self.samples, 3) if self.samples else None,
                'maxMs': round(self.max_ms, 3) if self.samples else None}


class Terminated(KeyboardInterrupt):
    pass


def terminate(*_):
    raise Terminated


def main(argv=None):
    parser = Arguments(description=__doc__, allow_abbrev=False)
    for name in ('students', 'kitchen', 'administration'):
        parser.add_argument('--' + name, required=True, type=origin, metavar='ORIGIN')
    parser.add_argument('--duration', required=True, type=seconds, help='Ejemplos: 30s, 5m, 24h')
    parser.add_argument('--interval', type=seconds, default=60, help='Entre rondas, predeterminado 60s')
    parser.add_argument('--timeout', type=seconds, default=5, help='Por operación de red, predeterminado 5s')
    parser.add_argument('--slow-ms', type=int, default=1500, help='Umbral de demora en ms')
    args = parser.parse_args(argv)
    targets = {'readiness': args.students, 'students': args.students,
               'kitchen': args.kitchen, 'administration': args.administration}
    if len({u.hostname for u in targets.values()}) != 3 or args.slow_ms <= 0:
        parser.error('Invalid configuration')
    stats = {name: Stats() for name in targets}
    started = clock()
    deadline = started + args.duration
    rounds = 0
    try:
        emit('start', durationSeconds=args.duration, intervalSeconds=args.interval,
             timeoutSeconds=args.timeout, slowMs=args.slow_ms)
        while not rounds or clock() < deadline:
            next_round = clock() + args.interval
            for name, url in targets.items():
                before = clock()
                status, reason = probe(name, url, args.timeout)
                elapsed = (clock() - before) * 1000
                stats[name].record(name, status, reason, elapsed, args.slow_ms)
            rounds += 1
            # Some Windows clocks wake slightly before the requested deadline.
            while (pause := min(next_round, deadline) - clock()) > 0:
                time.sleep(pause)
        code = int(any(s.alerts for s in stats.values()))
    except KeyboardInterrupt as stop:
        code = 143 if isinstance(stop, Terminated) else 130
    except Exception:
        code = 2
    emit('summary', exitCode=code, completed=code in (0, 1), rounds=rounds,
         requestedSeconds=args.duration, elapsedSeconds=round(clock() - started, 3),
         targets={name: s.summary() for name, s in stats.items()})
    return code


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, terminate)
    raise SystemExit(main())
