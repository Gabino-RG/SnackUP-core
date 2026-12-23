from contextlib import asynccontextmanager
from concurrent.futures import ThreadPoolExecutor
import json
import logging
import mimetypes
from pathlib import Path
import time
from urllib.parse import urlsplit

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError, OperationalError, TimeoutError as PoolTimeoutError
from starlette.middleware.trustedhost import TrustedHostMiddleware
from starlette.datastructures import Headers, MutableHeaders
from starlette.exceptions import HTTPException
from starlette.concurrency import run_in_threadpool

from .config import Settings
from .db import Database
from .errors import ApiError
from .limits import RateLimiter
from .realtime import EventBridge

log = logging.getLogger('snackup.http')

# Both upload APIs store WebP. Some Windows MIME registries omit this extension.
mimetypes.add_type('image/webp', '.webp')


def create_app(settings: Settings | None = None):
    from . import admin, identity, operations, realtime, v3_admin, v3_identity, v3_operations, v3_media, v3_reviews, push, v32_api, v32_chat
    from .push import install_push
    from .socketio_gateway import install_socketio

    settings = settings or Settings()
    app_logger = logging.getLogger('snackup')
    if not app_logger.handlers:
        handler = logging.StreamHandler()
        handler.setFormatter(logging.Formatter('%(asctime)s %(levelname)s %(name)s %(message)s'))
        app_logger.addHandler(handler)
    app_logger.setLevel(logging.INFO)
    app_logger.propagate = False
    database = Database(settings)

    @asynccontextmanager
    async def lifespan(app):
        with database.engine.connect() as connection:
            connection.execute(text('SELECT 1'))
            if settings.environment != 'test':
                connection.execute(text('SELECT version_num FROM alembic_version'))
        if settings.background_events:
            await app.state.socketio_gateway.start()
            await app.state.events.start()
            await app.state.push.start()
        try:
            yield
        finally:
            await app.state.push.stop()
            await app.state.events.stop()
            await app.state.socketio_gateway.stop()
            app.state.limiter.close()
            app.state.password_executor.shutdown(wait=True, cancel_futures=True)
            database.dispose()

    app = FastAPI(title='SnackUP API V3 · FastAPI', version='3.2.0', lifespan=lifespan,
                  description='Contrato canónico V3 en /api/v1. Compatibilidad de paneles anteriores en /api/legacy/v1. '
                              'Registro institucional requiere verificación de correo antes de emitir una sesión. '
                              'Pagos son métodos registrados; no se procesa cobro. Tiempo real Socket.IO: /socket.io.',
                  docs_url='/api/docs' if settings.environment != 'production' else None,
                  redoc_url=None, openapi_url='/api/openapi.json' if settings.environment != 'production' else None)
    app.state.settings = settings
    app.state.db = database
    app.state.password_executor = ThreadPoolExecutor(max_workers=settings.password_concurrency,
                                                    thread_name_prefix='snackup-password')
    from .admission import DatabaseAdmission
    app.add_middleware(DatabaseAdmission, capacity=min(24, max(1, settings.pool_size + settings.max_overflow - 4)),
                       wait_seconds=settings.admission_wait_seconds, login_wait_seconds=settings.login_wait_seconds,
                       write_concurrency=settings.write_concurrency)
    app.state.limiter = RateLimiter(settings)
    app.state.events = EventBridge(database, settings)
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=[urlsplit(value).hostname for value in settings.public_origins()])

    @app.exception_handler(ApiError)
    async def api_error(_, error):
        if error.audit:
            def persist_failure():
                from .identity_models import audit_event
                with database.sessions.begin() as db:
                    audit_event(db, **error.audit)
            try:
                await run_in_threadpool(persist_failure)
            except Exception:
                # An unavailable audit store must not expose exception details
                # or turn a denied delivery into a successful operation.
                log.warning('Audit persistence unavailable for %s', error.code)
        return JSONResponse(error.payload(), status_code=error.status,
                            headers={'Retry-After': '60' if error.status == 429 else '1'} if error.status in {429, 503} else None)

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_, error):
        return JSONResponse({'error': {'code': 'INVALID_INPUT', 'message': 'Revisa los campos de la solicitud.',
                                      'details': [{'field': '.'.join(map(str, e['loc'])), 'rule': e['type']} for e in error.errors()[:10]]}}, status_code=422)

    @app.exception_handler(IntegrityError)
    async def conflict(_, error):
        return JSONResponse({'error': {'code': 'CONFLICT', 'message': 'La operación entra en conflicto con un registro existente.'}}, status_code=409)

    @app.exception_handler(PoolTimeoutError)
    @app.exception_handler(OperationalError)
    async def database_unavailable(_, error):
        return JSONResponse({'error': {'code': 'DATABASE_UNAVAILABLE', 'message': 'No se pudo confirmar la operación. Actualiza antes de repetirla.'}}, status_code=503, headers={'Retry-After': '1'})

    @app.exception_handler(HTTPException)
    async def http_error(_, error):
        code = {404: 'NOT_FOUND', 405: 'METHOD_NOT_ALLOWED', 413: 'PAYLOAD_TOO_LARGE'}.get(error.status_code, 'INVALID_REQUEST')
        return JSONResponse({'error': {'code': code, 'message': 'La solicitud no está disponible.'}},
                            status_code=error.status_code, headers=error.headers)

    async def checked_body(request, path):
        # Buffer once up to the configured limit, including chunked requests.
        origin = request.headers.get('origin')
        # Cookie endpoints enforce presence too; bearer CLI clients can omit Origin.
        from .portal_scope import expected_origin
        if origin and origin != expected_origin(request):
            raise ApiError(403, 'ORIGIN_DENIED', 'Origen no autorizado.')
        maximum = 6 * 1024 * 1024 if path in {'/api/v1/media', '/api/legacy/v1/media'} else 64 * 1024
        try:
            claimed = int(request.headers.get('content-length', '0'))
        except ValueError:
            raise ApiError(400, 'INVALID_INPUT')
        if claimed < 0 or claimed > maximum:
            raise ApiError(413, 'PAYLOAD_TOO_LARGE')
        body = bytearray()
        async for chunk in request.stream():
            body.extend(chunk)
            if len(body) > maximum:
                raise ApiError(413, 'PAYLOAD_TOO_LARGE')
        if path.startswith(('/api/v1/auth/', '/api/legacy/v1/auth/')) or path == '/api/legacy/v1/student/register':
            address = request.client.host if request.client else 'unknown'
            await run_in_threadpool(app.state.limiter.check, 'auth-ip', address, 3000, 60)
            if path.endswith(('/login', '/register', '/forgot-password', '/resend-verification')):
                try:
                    payload = json.loads(body)
                    email = payload.get('email', '')
                    if isinstance(email, str) and email:
                        await run_in_threadpool(app.state.limiter.check, 'auth-account:' + path.rsplit('/', 1)[-1],
                                                email.strip().lower(), 10, 60)
                except (ValueError, AttributeError):
                    pass
        return bytes(body)

    def http_guard(app):
        # A direct ASGI send wrapper avoids a task group and a pair of memory
        # streams per request. Reads and media responses can stream unchanged.
        async def guard(scope, receive, send):
            if scope['type'] != 'http':
                return await app(scope, receive, send)
            started = time.monotonic()
            path, method = scope['path'], scope['method']

            async def send_with_headers(message):
                if message['type'] == 'http.response.start':
                    headers = MutableHeaders(scope=message)
                    headers['X-Content-Type-Options'] = 'nosniff'
                    headers['Referrer-Policy'] = 'no-referrer'
                    headers['X-Frame-Options'] = 'DENY'
                    if path.startswith('/api/'):
                        headers['Cache-Control'] = 'no-store'
                    if method in {'GET', 'HEAD'} and path.startswith('/media/'):
                        # Only expose successful public image reads to the staff sites.
                        headers.add_vary_header('Origin')
                        origin = Headers(scope=scope).get('origin')
                        if (origin and origin in {settings.kitchen_public_origin, settings.administration_public_origin}
                                and (200 <= message['status'] < 300 or message['status'] == 304)):
                            headers['Access-Control-Allow-Origin'] = origin
                    if settings.environment == 'production':
                        headers['Strict-Transport-Security'] = 'max-age=31536000'
                    log.info('%s %s %d %.0fms', method, path, message['status'], (time.monotonic() - started) * 1000)
                await send(message)

            if method not in {'POST', 'PUT', 'PATCH', 'DELETE'}:
                return await app(scope, receive, send_with_headers)

            request = Request(scope, receive)
            try:
                body = await checked_body(request, path)
            except ApiError as error:
                response = await api_error(request, error)
                return await response(scope, receive, send_with_headers)

            async def replay():
                nonlocal body
                if body is None:
                    return await receive()
                data, body = body, None
                return {'type': 'http.request', 'body': data, 'more_body': False}

            return await app(scope, replay, send_with_headers)
        return guard

    app.add_middleware(http_guard)

    for router in (v32_api.router, v32_chat.router, v3_identity.router, v3_admin.router, v3_operations.router, v3_media.router, v3_reviews.router, push.router):
        app.include_router(router, prefix='/api/v1')
    # Keep the established panels' strict lower-case DTOs explicitly versioned.
    # They do not override or dilute the canonical V3 roles, errors or payloads.
    for router in (identity.router, admin.router, operations.router, realtime.router):
        app.include_router(router, prefix='/api/legacy/v1', include_in_schema=False)
    from fastapi import APIRouter
    administrative_extensions = APIRouter(tags=['Administración institucional'])
    for route in admin.router.routes:
        if (route.path in {'/institution', '/admin/access-requests', '/admin/access-requests/{id}/decision'} or (route.path == '/admin/users' and 'POST' in route.methods) or route.path.startswith(('/admin/reviews', '/admin/followups', '/admin/academic-catalog'))):
            administrative_extensions.routes.append(route)
    app.include_router(administrative_extensions, prefix='/api/v1')
    install_push(app)
    install_socketio(app)

    @app.get('/health/live')
    def live():
        return {'status': 'ok'}

    @app.get('/health/ready')
    def ready():
        with database.engine.connect() as connection:
            connection.execute(text('SELECT 1'))
        if app.state.limiter.redis:
            try:
                app.state.limiter.redis.ping()
            except Exception as error:
                raise ApiError(503, 'SERVICE_UNAVAILABLE') from error
        return {'status': 'ready'}

    settings.media_dir.mkdir(parents=True, exist_ok=True)
    app.mount('/media', StaticFiles(directory=settings.media_dir), name='media')

    if settings.web_dir:
        web_root = settings.web_dir.resolve()
        if not (web_root / 'index.html').is_file():
            raise ValueError('SNACKUP_WEB_DIR does not contain a compiled frontend.')

        @app.get('/{path:path}', include_in_schema=False)
        def frontend(path: str):
            if path == 'api' or path.startswith(('api/', 'health/', 'media/')):
                raise ApiError(404, 'NOT_FOUND')
            target = (web_root / path).resolve()
            if not target.is_relative_to(web_root):
                raise ApiError(404, 'NOT_FOUND')
            if not target.is_file():
                target = web_root / 'index.html'
            return FileResponse(target)

    from .openapi import install_openapi
    install_openapi(app)
    # Last-added middleware is outermost: scoped staff API requests must reach
    # the same origin, size, throttling and admission guards as /api requests.
    from .portal_scope import PortalScopeMiddleware
    app.add_middleware(PortalScopeMiddleware, settings=settings)
    return app
