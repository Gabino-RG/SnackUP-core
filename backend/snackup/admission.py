"""Bound DB-bound HTTP requests before they occupy a thread or SQL connection."""
import asyncio
from starlette.responses import JSONResponse


class DatabaseAdmission:
    def __init__(self, app, capacity, wait_seconds, login_wait_seconds=8, write_concurrency=1):
        self.app = app
        self.capacity, self.wait_seconds = capacity, wait_seconds
        self.login_wait_seconds = login_wait_seconds
        self.write_concurrency = min(capacity, write_concurrency)
        # Keep room for bounded mutations even when catalog reads or logins
        # fill their queue. With one total slot, both lanes still share it.
        self.read_concurrency = max(1, capacity - self.write_concurrency)
        self._loop = None
        self._slots = None

    async def __call__(self, scope, receive, send):
        if scope['type'] != 'http' or not scope.get('path', '').startswith('/api/'):
            return await self.app(scope, receive, send)
        loop = asyncio.get_running_loop()
        if self._loop is not loop:
            self._loop, self._slots = loop, asyncio.Semaphore(self.capacity)
            self._writes = asyncio.Semaphore(self.write_concurrency)
            self._reads = asyncio.Semaphore(self.read_concurrency)
        slots = self._slots
        login = scope['path'].endswith('/auth/login')
        mutation = scope.get('method', 'GET') not in ('GET', 'HEAD', 'OPTIONS') and not login
        lane = self._writes if mutation else self._reads
        lane_acquired = False
        try:
            # Queue before taking a general slot, a thread or SQL connection.
            # Login uses the read lane: its longer timeout must not consume
            # the mutation reserve. Neither lane bypasses authentication.
            async with asyncio.timeout(self.login_wait_seconds if login else self.wait_seconds):
                await lane.acquire()
                lane_acquired = True
                await slots.acquire()
        except TimeoutError:
            if lane_acquired:
                lane.release()
            response = JSONResponse({'error': {'code': 'SERVICE_BUSY', 'message': 'Servicio ocupado. Reintenta en un momento.'}},
                                    status_code=503, headers={'Retry-After': '1', 'Cache-Control': 'no-store'})
            return await response(scope, receive, send)
        except BaseException:
            if lane_acquired:
                lane.release()
            raise
        try:
            # Includes dependency cleanup/commit, not just response headers.
            await self.app(scope, receive, send)
        finally:
            slots.release()
            if lane_acquired:
                lane.release()
