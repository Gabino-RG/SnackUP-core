"""Exercise the real load HTTP parser and redact error metadata in reports."""
import asyncio
from collections import Counter, defaultdict
import json

import aiohttp
from aiohttp import web
from aiohttp.test_utils import TestServer
import pytest

from load.phase_c import runner
from load.phase_c.pessimistic_suite import (
    PessimisticRun, Response, service_unavailable_code,
)


@pytest.mark.parametrize('code', [
    'SERVICE_BUSY', 'DATABASE_UNAVAILABLE', 'SERVICE_UNAVAILABLE',
    'CODE_GENERATION_UNAVAILABLE', 'EMAIL_UNAVAILABLE',
    'INSTITUTION_NOT_CONFIGURED', 'GOOGLE_DISABLED',
])
def test_only_http_503_has_allowlisted_code_evidence(code):
    body = {'error': {'code': code, 'message': 'private-message'}}
    assert service_unavailable_code(Response(503, body, 'private-raw')) == code
    for status in (0, 200, 401, 429, 500, 502, 504):
        assert service_unavailable_code(Response(status, body, 'private-raw')) is None


@pytest.mark.parametrize('body', [
    None, [], 'private-string', 17, True, {}, {'error': None},
    {'error': []}, {'error': 'private-error'}, {'error': {}},
    {'error': {'code': None}}, {'error': {'code': ['SERVICE_BUSY']}},
    {'error': {'code': {'SERVICE_BUSY': 'private-value'}}},
    {'error': {'code': 'NEW_SERVER_CODE'}}, {'error': {'code': 'service_busy'}},
    {'error': {'code': 'SERVICE_BUSY\nprivate-secret'}},
    {'error': {'code': 'https://private.invalid/?token=private-token'}},
])
def test_unrecognized_envelopes_and_arbitrary_codes_have_one_closed_category(body):
    assert service_unavailable_code(Response(503, body, 'private-raw')) == 'UNKNOWN'


def test_real_http_parser_records_503_per_operation_without_private_response_data(monkeypatch):
    async def exercise():
        run = object.__new__(PessimisticRun)
        run.samples = defaultdict(list)
        run.statuses = defaultdict(Counter)
        run.error_codes = defaultdict(Counter)
        run.coverage, run.probe = Counter(), None
        # These are ephemeral parser fixtures, never production accounts or data.
        rows = [
            ('reads', 200, '{"ok":true}', None),
            ('reads', 503, '{"error":{"code":"SERVICE_BUSY","message":"private-message"}}', 'SERVICE_BUSY'),
            ('reads', 503, '{"error":{"code":"SERVICE_UNAVAILABLE"}}', 'SERVICE_UNAVAILABLE'),
            ('create', 503, '{"error":{"code":"DATABASE_UNAVAILABLE"}}', 'DATABASE_UNAVAILABLE'),
            ('reads', 503, '<html>private-body</html>', 'UNKNOWN'),
            ('reads', 503, '', 'UNKNOWN'),
            ('reads', 503, 'null', 'UNKNOWN'),
            ('reads', 503, '[]', 'UNKNOWN'),
            ('reads', 503, '"private-string"', 'UNKNOWN'),
            ('reads', 503, '{"error":{"code":["SERVICE_BUSY"]}}', 'UNKNOWN'),
            ('reads', 503, '{"error":{"code":"private-arbitrary-code"}}', 'UNKNOWN'),
            ('reads', 503, '{"error":{"code":"SERVICE_BUSY","tokens":"private-token"}}', 'SERVICE_BUSY'),
            ('reads', 500, '{"error":{"code":"SERVICE_BUSY"}}', None),
            ('reads', 401, '{"error":{"code":"private-unauthorized"}}', None),
        ]
        calls = Counter()
        async def respond(request):
            index = int(request.match_info['index'])
            calls[index] += 1
            _, status, body, _ = rows[index]
            return web.Response(status=status, text=body, content_type='application/json',
                headers={'Set-Cookie': 'session=private-cookie', 'X-Private': 'private-header', 'Retry-After': '1'})

        async def disconnect(request):
            calls['disconnect'] += 1
            request.transport.close()
            return web.Response()

        app = web.Application()
        app.router.add_get('/api/v1/probe/{index}', respond)
        app.router.add_post('/api/v1/disconnect', disconnect)
        async with TestServer(app) as server:
            monkeypatch.setattr(runner, 'BASE', str(server.make_url('/')).rstrip('/'))
            async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as run.http:
                for index, (operation, status, raw, expected_code) in enumerate(rows):
                    response = await run.request_full('GET', f'/api/v1/probe/{index}?token=private-query',
                                                      name=operation)
                    assert response.status == status
                    assert response.raw == raw  # Preserve internal evidence for existing assertions.
                    assert service_unavailable_code(response) == expected_code
                # Exercise the tuple wrapper used by inherited scenario methods too.
                response_tuple = await run.request('POST', '/api/v1/disconnect', name='transport')
                assert response_tuple == (0, {}, '')

        assert calls == Counter({**{index: 1 for index in range(len(rows))}, 'disconnect': 1})
        metrics = run.request_metrics()
        assert metrics['reads']['errorCodes'] == {'SERVICE_BUSY': 2, 'SERVICE_UNAVAILABLE': 1, 'UNKNOWN': 7}
        assert metrics['create']['errorCodes'] == {'DATABASE_UNAVAILABLE': 1}
        assert metrics['transport']['errorCodes'] == {}
        assert metrics['reads']['status'] == {200: 1, 503: 10, 500: 1, 401: 1}
        assert metrics['create']['status'] == {503: 1}
        assert metrics['transport']['status'] == {0: 1}
        assert sum(row['count'] for row in metrics.values()) == len(rows) + 1
        for row in metrics.values():
            assert sum(row['errorCodes'].values()) == row['status'].get(503, 0)
            assert set(row) == {'count', 'p50Ms', 'p95Ms', 'p99Ms', 'status', 'errorCodes'}
            assert row['p50Ms'] <= row['p95Ms'] <= row['p99Ms']
        # The added report metadata and existing coverage never copy body fields,
        # response headers, raw URL queries, or transport exception strings.
        evidence = json.dumps({'metrics': metrics, 'coverage': [list(key) for key in run.coverage]})
        assert 'private-' not in evidence
        assert '?' not in evidence
        assert 'message' not in evidence and 'cookie' not in evidence and 'token' not in evidence

    asyncio.run(exercise())
