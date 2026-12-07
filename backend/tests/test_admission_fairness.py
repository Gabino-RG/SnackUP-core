"""Admission scheduling under pressure; no SQL, accounts or network fixtures."""
import asyncio
from collections import Counter

import pytest
from starlette.responses import JSONResponse

from snackup.admission import DatabaseAdmission


async def request(app, method='GET', path='/api/probe'):
    messages = []

    async def receive():
        return {'type': 'http.request', 'body': b''}

    async def send(message):
        messages.append(message)

    await app({'type': 'http', 'method': method, 'path': path}, receive, send)
    return messages[0]['status']


async def finish(tasks):
    for task in tasks:
        if not task.done():
            task.cancel()
    await asyncio.gather(*tasks, return_exceptions=True)


@pytest.mark.parametrize('method,path', [
    ('GET', '/api/catalog'),
    ('POST', '/api/v1/auth/login'),
    ('POST', '/api/legacy/v1/auth/login'),
])
def test_read_or_login_backlog_leaves_room_for_a_mutation(method, path):
    async def exercise():
        busy, release = asyncio.Event(), asyncio.Event()
        active = peak = mutations = 0

        async def endpoint(scope, receive, send):
            nonlocal active, peak, mutations
            active += 1
            peak = max(peak, active)
            try:
                if scope['path'] == path:
                    if active >= 2:
                        busy.set()
                    await release.wait()
                else:
                    mutations += 1
                await JSONResponse({'ok': True})(scope, receive, send)
            finally:
                active -= 1

        gate = DatabaseAdmission(endpoint, capacity=3, wait_seconds=.1,
                                 login_wait_seconds=.1, write_concurrency=1)
        readers = [asyncio.create_task(request(gate, method, path)) for _ in range(2)]
        try:
            await asyncio.wait_for(busy.wait(), 1)
            readers.extend(asyncio.create_task(request(gate, method, path)) for _ in range(8))
            await asyncio.sleep(0)  # All background requests enter their admission wait.
            result = await request(gate, 'POST', '/api/v1/orders')
            assert result == 200, 'Read/login backlog consumed the mutation deadline.'
            assert mutations == 1 and peak == 3
        finally:
            release.set()
            await finish(readers)
        assert active == 0
        assert await request(gate, 'POST', '/api/v1/orders') == 200

    asyncio.run(exercise())


def test_reserved_capacity_still_obeys_global_and_mutation_limits():
    async def exercise():
        reads_ready, writes_ready = asyncio.Event(), asyncio.Event()
        release_reads, release_writes = asyncio.Event(), asyncio.Event()
        active, peak = Counter(), Counter()

        async def endpoint(scope, receive, send):
            kind = 'read' if scope['method'] == 'GET' else 'write'
            active[kind] += 1
            active['all'] += 1
            peak[kind] = max(peak[kind], active[kind])
            peak['all'] = max(peak['all'], active['all'])
            if active[kind] == 2:
                (reads_ready if kind == 'read' else writes_ready).set()
            try:
                await (release_reads if kind == 'read' else release_writes).wait()
                await JSONResponse({'ok': True})(scope, receive, send)
            finally:
                active[kind] -= 1
                active['all'] -= 1

        gate = DatabaseAdmission(endpoint, capacity=4, wait_seconds=.2, write_concurrency=2)
        tasks = [asyncio.create_task(request(gate)) for _ in range(2)]
        try:
            await asyncio.wait_for(reads_ready.wait(), 1)
            tasks.extend(asyncio.create_task(request(gate, 'POST')) for _ in range(5))
            await asyncio.wait_for(writes_ready.wait(), 1)
            assert active['all'] == 4 and active['write'] == 2
            release_writes.set()
            assert await asyncio.gather(*tasks[2:]) == [200] * 5
            release_reads.set()
            assert await asyncio.gather(*tasks[:2]) == [200] * 2
        finally:
            release_reads.set()
            release_writes.set()
            await finish(tasks)
        assert peak['all'] == 4 and peak['write'] == 2 and active['all'] == 0

    asyncio.run(exercise())


@pytest.mark.parametrize('held_method,waiting_method', [('GET', 'POST'), ('POST', 'GET')])
def test_capacity_one_preserves_progress_and_the_shared_limit(held_method, waiting_method):
    async def exercise():
        busy, release = asyncio.Event(), asyncio.Event()
        active = peak = 0

        async def endpoint(scope, receive, send):
            nonlocal active, peak
            active += 1
            peak = max(peak, active)
            try:
                if scope['path'].endswith('/hold'):
                    busy.set()
                    await release.wait()
                await JSONResponse({'ok': True})(scope, receive, send)
            finally:
                active -= 1

        gate = DatabaseAdmission(endpoint, capacity=1, wait_seconds=.02, write_concurrency=1)
        held = asyncio.create_task(request(gate, held_method, '/api/hold'))
        try:
            await asyncio.wait_for(busy.wait(), 1)
            assert await request(gate, waiting_method) == 503
            release.set()
            assert await held == 200
            assert await request(gate, waiting_method) == 200
        finally:
            release.set()
            await finish([held])
        assert peak == 1 and active == 0

    asyncio.run(exercise())


@pytest.mark.parametrize('blocked_on', ['read-lane', 'global-slot'])
@pytest.mark.parametrize('ending', ['timeout', 'cancel'])
def test_waiting_reads_release_permits_on_timeout_and_cancel(blocked_on, ending):
    async def exercise():
        busy, release = asyncio.Event(), asyncio.Event()

        async def endpoint(scope, receive, send):
            if scope['path'].endswith('/hold'):
                busy.set()
                await release.wait()
            await JSONResponse({'ok': True})(scope, receive, send)

        capacity = 2 if blocked_on == 'read-lane' else 1
        held_method = 'GET' if blocked_on == 'read-lane' else 'POST'
        gate = DatabaseAdmission(endpoint, capacity=capacity, wait_seconds=.02, write_concurrency=1)
        held = asyncio.create_task(request(gate, held_method, '/api/hold'))
        pending = None
        try:
            await asyncio.wait_for(busy.wait(), 1)
            pending = asyncio.create_task(request(gate))
            if ending == 'cancel':
                await asyncio.sleep(0)
                pending.cancel()
                with pytest.raises(asyncio.CancelledError):
                    await pending
            else:
                assert await pending == 503
            release.set()
            assert await held == 200
            assert await request(gate) == 200
            assert await request(gate, 'POST') == 200
        finally:
            release.set()
            await finish([held] + ([pending] if pending else []))

    asyncio.run(exercise())


@pytest.mark.parametrize('method', ['GET', 'POST'])
@pytest.mark.parametrize('ending', ['exception', 'cancel'])
def test_handler_failure_releases_both_admission_permits(method, ending):
    async def exercise():
        entered = asyncio.Event()

        async def endpoint(scope, receive, send):
            if scope['path'].endswith('/fail'):
                entered.set()
                if ending == 'exception':
                    raise RuntimeError('Handler failure')
                await asyncio.Event().wait()
            await JSONResponse({'ok': True})(scope, receive, send)

        gate = DatabaseAdmission(endpoint, capacity=1, wait_seconds=.02, write_concurrency=1)
        failed = asyncio.create_task(request(gate, method, '/api/fail'))
        try:
            await asyncio.wait_for(entered.wait(), 1)
            if ending == 'cancel':
                failed.cancel()
            with pytest.raises(asyncio.CancelledError if ending == 'cancel' else RuntimeError):
                await failed
            assert await request(gate) == 200
            assert await request(gate, 'POST') == 200
        finally:
            await finish([failed])

    asyncio.run(exercise())


@pytest.mark.parametrize('method,other_method', [('GET', 'POST'), ('POST', 'GET')])
def test_response_headers_do_not_release_permits_before_handler_cleanup(method, other_method):
    async def exercise():
        response_sent, cleanup = asyncio.Event(), asyncio.Event()

        async def endpoint(scope, receive, send):
            await JSONResponse({'ok': True})(scope, receive, send)
            if scope['path'].endswith('/cleanup'):
                response_sent.set()
                await cleanup.wait()

        gate = DatabaseAdmission(endpoint, capacity=2, wait_seconds=.02, write_concurrency=1)
        first = asyncio.create_task(request(gate, method, '/api/cleanup'))
        try:
            await asyncio.wait_for(response_sent.wait(), 1)
            assert await request(gate, method) == 503
            assert await request(gate, other_method) == 200
            cleanup.set()
            assert await first == 200
            assert await request(gate, method) == 200
        finally:
            cleanup.set()
            await finish([first])

    asyncio.run(exercise())
