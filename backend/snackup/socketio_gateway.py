"""Socket.IO V3 gateway, mounted separately from the legacy native WebSocket.

Connect with ``transports: ['websocket'], auth: {token: accessToken}``.
The ``subscribe``/``unsubscribe`` events accept ``{topics: [topic, ...]}`` and
acknowledge with ``{ok, topics}``. Credentials never belong in query strings.
Clients renew access via REST and reconnect; no in-place privilege changes.
"""
import asyncio
from collections import Counter
from contextlib import suppress
from dataclasses import dataclass, field
import json
import logging
import os
import time
from urllib.parse import parse_qs

import socketio
from sqlalchemy import select
from sqlalchemy.exc import OperationalError, TimeoutError as PoolTimeout

from .auth import verify_access_token, verify_access_tokens
from .errors import ApiError
from .operation_models import Business
from .portal_scope import PORTALS, SCOPE_KEY, require_browser_entry, require_role_for_portal, role_matches_portal

log = logging.getLogger("snackup.socketio")
_DISCONNECTS = {name: name.replace(" ", "_") for name in (
    "server disconnect", "client disconnect", "ping timeout", "transport close", "transport error"
)}


@dataclass(frozen=True)
class Identity:
    user_id: str
    role: str
    business_id: str | None


@dataclass
class Connection:
    token: str
    identity: Identity
    topics: set[str] = field(default_factory=set)
    window: float = field(default_factory=time.monotonic)
    messages: int = 0
    portal: str | None = None
    browser_origin: str | None = None

    def receives(self, topic):
        return self.identity.role == "user" if topic == "catalog" else topic in self.topics


def _identity(db, token, settings):
    user = verify_access_token(token, db, settings)
    return Identity(user.id, user.role, user.business_id)


def _canonical_topic(topic):
    if topic.startswith("room_business_"):
        return "business:" + topic.removeprefix("room_business_") + ":orders"
    if topic.startswith("room_user_"):
        return "user:" + topic.removeprefix("room_user_") + ":orders"
    return topic


def sanitized_event(event):
    """A second boundary prevents future outbox changes leaking private fields."""
    kind, topic, data = event.get("type"), event.get("topic"), event.get("data")
    if not isinstance(data, dict) or not isinstance(topic, str):
        return None
    if kind == "catalog.changed" and topic == "catalog":
        allowed = set()
    elif kind in {"order.created", "order.updated"} and topic.endswith(":orders"):
        allowed = {"id", "businessId", "status", "version", "updatedAt", "isRated", "change"}
        if topic.startswith("user:") and kind != "order.updated":
            return None
    elif kind in {"order.pickup_soon", "order.business_closed"} and topic.endswith(":orders"):
        if kind == "order.pickup_soon" and not topic.startswith("business:"):
            return None
        if kind == "order.business_closed" and not topic.startswith("user:"):
            return None
        allowed = {"id", "businessId", "status", "version", "updatedAt", "scheduledPickupTime"}
    elif kind in {"chat.message", "chat.closed", "chat.opened"} and topic.endswith(":chats"):
        allowed = {"chatId", "messageId"}
    elif kind == "product.updated" and topic.startswith("business:") and topic.endswith(":products"):
        allowed = {"id", "businessId", "name", "description", "category", "price", "stock", "imageUrl",
                   "isAvailable", "isFeatured", "version", "updatedAt", "deletedAt"}
    elif kind == "business.updated" and topic.startswith("business:") and not topic.endswith((":orders", ":products")):
        # Inactive shops have no authorized catalog audience. The accompanying
        # catalog.changed lets students drop stale rooms without disconnecting
        # their unrelated order and chat subscriptions on this update.
        if data.get("isActive") is False:
            return None
        allowed = {"id", "name", "description", "category", "isOpen", "isActive", "version", "updatedAt", "logoUrl"}
    else:
        return None
    return {"id": event.get("id"), "type": kind, "topic": topic,
            "occurredAt": event.get("occurredAt"),
            "data": {key: value for key, value in data.items() if key in allowed
                     and (value is None or isinstance(value, (str, int, float, bool)))}}


def _topic_businesses(identity, topics):
    public_businesses = set()
    for topic in topics:
        if topic.endswith(":chats"):
            if identity.role == "user" and topic == f"user:{identity.user_id}:chats":
                continue
            if identity.role == "business" and topic == f"business:{identity.business_id}:chats":
                continue
            raise ApiError(403, "FORBIDDEN")
        if topic.endswith(":orders"):
            if identity.role == "user" and topic == f"user:{identity.user_id}:orders":
                continue
            if identity.role == "business" and topic == f"business:{identity.business_id}:orders":
                continue
            raise ApiError(403, "FORBIDDEN")
        if not topic.startswith("business:"):
            raise ApiError(403, "FORBIDDEN")
        business = topic.removeprefix("business:")
        if business.endswith(":products"):
            business = business.removesuffix(":products")
        if not business:
            raise ApiError(403, "FORBIDDEN")
        if identity.role == "business" and business != identity.business_id:
            raise ApiError(403, "FORBIDDEN")
        public_businesses.add(business)
    return public_businesses


class SocketIOGateway:
    def __init__(self, app):
        self.app, self.settings, self.db, self.bridge = app, app.state.settings, app.state.db, app.state.events
        protocol_log = logging.Logger("snackup.socketio.protocol")
        # Engine.IO debug messages can contain entire authentication packets.
        # Do not let a deployment-wide logging level expose access tokens.
        protocol_log.disabled = True
        # Send a heartbeat before the 20 s response window. A brief stall
        # near a ping should not exhaust the client's idle write deadline.
        # Leave the pong timeout and authorization checks unchanged.
        self.sio = socketio.AsyncServer(async_mode="asgi", transports=["websocket"], allow_upgrades=False,
            cors_allowed_origins=self.settings.public_origins(), cors_credentials=False,
            max_http_buffer_size=16384, logger=protocol_log, engineio_logger=protocol_log, async_handlers=False,
            ping_interval=15, ping_timeout=20)
        self.connections: dict[str, Connection] = {}
        self.queue = asyncio.Queue(maxsize=200)
        self.tasks = []
        self.resync_cause = None
        self.counters = Counter()
        self.peaks = Counter()
        self.validation_slots = asyncio.Semaphore(2)
        self.handshake_timeout_seconds = 10
        self.sio.on("connect", self._connect)
        self.sio.on("disconnect", self._disconnect)
        self.sio.on("subscribe", self._subscribe)
        self.sio.on("unsubscribe", self._unsubscribe)
        self.sio.on("*", self._unsupported)
        self.asgi = socketio.ASGIApp(self.sio, socketio_path=None)
        self.bridge.add_listener(self._enqueue)

    def _validate(self, token, expected=None, topics=(), portal=None, browser_origin=None):
        with self.db.sessions() as db:
            identity = _identity(db, token, self.settings)
            require_role_for_portal(portal, identity.role)
            require_browser_entry(self.settings, portal, browser_origin, identity.role)
            if expected is not None and identity != expected:
                raise ApiError(401, "UNAUTHENTICATED")
            public_businesses = _topic_businesses(identity, topics)
            if public_businesses:
                active = set(db.scalars(select(Business.id).where(Business.id.in_(public_businesses),
                                                                 Business.is_active.is_(True))))
                if active != public_businesses:
                    raise ApiError(403, "FORBIDDEN")
            return identity

    async def _validated(self, *args):
        async with self.validation_slots:
            return await asyncio.to_thread(self._validate, *args)

    def _validate_batch(self, entries, topic=None):
        valid = set()
        with self.db.sessions() as db:
            users = verify_access_tokens([c.token for _, c in entries], db, self.settings)
            # Private destinations are checked by identity; checking the public
            # catalog for every individual order wastes a second round trip.
            active = None
            for sid, connection in entries:
                user = users.get(connection.token)
                if user is None:
                    continue
                identity = Identity(user.id, user.role, user.business_id)
                try:
                    require_browser_entry(self.settings, connection.portal, connection.browser_origin, identity.role)
                    if topic == "catalog" and identity.role == "user":
                        # Automatic student room. No per-shop lookup for a list invalidation.
                        destinations = set()
                    else:
                        destinations = _topic_businesses(identity, [topic] if topic else tuple(connection.topics))
                except ApiError:
                    continue
                if destinations and active is None:
                    query = select(Business.id).where(Business.is_active.is_(True))
                    if topic:
                        query = query.where(Business.id.in_(destinations))
                    active = set(db.scalars(query))
                if (identity == connection.identity and (not destinations or destinations <= active)
                        and role_matches_portal(connection.portal, identity.role)):
                    valid.add(sid)
        return valid

    async def _batch(self, entries, topic=None):
        queued = time.monotonic()
        async with self.validation_slots:
            started = time.monotonic()
            self._peak("validationWaitMs", (started - queued) * 1000)
            self._peak("batchSize", len(entries))
            self.counters["checked"] += len(entries)
            try:
                valid = await asyncio.to_thread(self._validate_batch, entries, topic)
            except Exception as exc:
                category = ("pool" if isinstance(exc, PoolTimeout) else
                            "sql" if isinstance(exc, OperationalError) else "other")
                self.counters["validationError_" + category] += 1
                raise
            finally:
                self._peak("validationMs", (time.monotonic() - started) * 1000)
            self.counters["authorized"] += len(valid)
            return valid

    def _peak(self, key, value):
        self.peaks[key] = max(self.peaks[key], round(value, 2))

    async def _stats_loop(self):
        # Fixed names and numbers only. Never log the exception, token, topic,
        # connection identifier or payload, even on an authorization failure.
        interval = 5 if self.settings.environment == "test" else 60
        while True:
            start = time.monotonic()
            await asyncio.sleep(interval)
            if not self.connections and not self.counters:
                continue
            log.info("snackup_ws_stats %s", json.dumps({
                "pid": os.getpid(), "utc": round(time.time(), 3),
                "active": len(self.connections), "queued": self.queue.qsize(),
                "lagMs": round(max(0, time.monotonic() - start - interval) * 1000, 2),
                "eventLoopAlive": not self.tasks[0].done(),
                "revalidationAlive": not self.tasks[1].done(),
                "counts": dict(self.counters), "peaks": dict(self.peaks),
            }, separators=(",", ":")))
            self.counters.clear()
            self.peaks.clear()

    async def _connect(self, sid, environ, auth):
        if not isinstance(auth, dict) or set(auth) != {"token"} or not isinstance(auth["token"], str) or len(auth["token"]) > 8192:
            raise socketio.exceptions.ConnectionRefusedError("UNAUTHENTICATED", {"code": "UNAUTHENTICATED"})
        scope = environ.get("asgi.scope", {})
        portal = scope.get(SCOPE_KEY)
        browser_origin = next((value.decode('ascii') for key, value in scope.get('headers', []) if key.lower() == b'origin'), None)
        remaining = max(0, scope.get("snackup.auth_deadline", time.monotonic() + self.handshake_timeout_seconds) - time.monotonic())
        try:
            identity = await asyncio.wait_for(self._validated(auth["token"], None, (), portal, browser_origin), timeout=remaining)
        except ApiError as error:
            raise socketio.exceptions.ConnectionRefusedError(error.code, {"code": error.code}) from None
        except Exception:
            raise socketio.exceptions.ConnectionRefusedError("AUTH_UNAVAILABLE", {"code": "AUTH_UNAVAILABLE"}) from None
        self.connections[sid] = Connection(auth["token"], identity, portal=portal, browser_origin=browser_origin)
        if identity.role == "user":
            # Independent of explicit subscriptions, their limit and their ACKs.
            await self.sio.enter_room(sid, "catalog")
        self.counters["connected"] += 1
        if scope.get("snackup.authenticated") is not None:
            scope["snackup.authenticated"].set()
        await self.start()
        # Clients explicitly subscribe and reconcile REST after acknowledgment.
        return True

    async def _disconnect(self, sid, reason=None):
        self.counters["transport_" + _DISCONNECTS.get(reason, "unknown")] += 1
        self.connections.pop(sid, None)

    async def _close(self, sid, cause):
        if self.connections.pop(sid, None) is None:
            return
        self.counters["close_" + cause] += 1
        eio_sid = self.sio.manager.eio_sid_from_sid(sid, "/")
        with suppress(Exception):
            await self.sio.disconnect(sid)
        if eio_sid is not None:
            with suppress(Exception):
                # A disconnected ASGI peer can leave Engine.IO's writer gone
                # before its queue drains; never hang shutdown on queue.join().
                await asyncio.wait_for(self.sio.eio.disconnect(eio_sid), timeout=1)

    async def _request(self, sid, payload, subscribe):
        connection = self.connections.get(sid)
        if connection is None:
            return {"ok": False, "error": {"code": "UNAUTHENTICATED"}}
        if time.monotonic() - connection.window >= 60:
            connection.window, connection.messages = time.monotonic(), 0
        connection.messages += 1
        if connection.messages > 120:
            await self._close(sid, "rate_limit")
            return {"ok": False, "error": {"code": "RATE_LIMITED"}}
        if (not isinstance(payload, dict) or set(payload) != {"topics"} or not isinstance(payload["topics"], list)
                or not 1 <= len(payload["topics"]) <= 64
                or any(not isinstance(topic, str) or not 1 <= len(topic) <= 1600 for topic in payload["topics"])):
            return {"ok": False, "error": {"code": "INVALID_INPUT"}}
        topics = {_canonical_topic(topic) for topic in payload["topics"]}
        if subscribe and len(connection.topics | topics) > 64:
            return {"ok": False, "error": {"code": "SUBSCRIPTION_LIMIT"}}
        try:
            # A shop may have become inactive since subscribe. Leaving an owned
            # room only needs a valid session, not a new catalog lookup.
            validate_topics = topics if subscribe else topics - connection.topics
            await self._validated(connection.token, connection.identity, validate_topics,
                                  connection.portal, connection.browser_origin)
        except ApiError as error:
            if error.code != "FORBIDDEN":
                await self._close(sid, "request_denied")
            return {"ok": False, "error": {"code": error.code}}
        except Exception:
            await self._close(sid, "request_error")
            return {"ok": False, "error": {"code": "AUTH_UNAVAILABLE"}}
        for topic in topics:
            if subscribe:
                connection.topics.add(topic)
                await self.sio.enter_room(sid, topic)
            else:
                connection.topics.discard(topic)
                await self.sio.leave_room(sid, topic)
        return {"ok": True, "topics": sorted(connection.topics)}

    async def _subscribe(self, sid, payload=None):
        return await self._request(sid, payload, True)

    async def _unsubscribe(self, sid, payload=None):
        return await self._request(sid, payload, False)

    async def _unsupported(self, event, sid, *args):
        connection = self.connections.get(sid)
        if connection:
            if time.monotonic() - connection.window >= 60:
                connection.window, connection.messages = time.monotonic(), 0
            connection.messages += 1
            if connection.messages > 120:
                await self._close(sid, "rate_limit")
        return {"ok": False, "error": {"code": "INVALID_EVENT"}}

    def _enqueue(self, event):
        topic = event.get("topic")
        if event.get("type") == "resync.required":
            self.resync_cause = "broker_resync"
            self.counters["brokerResync"] += 1
        elif not self.connections or not isinstance(topic, str) or not topic or next(
                self.sio.manager.get_participants("/", topic), None) is None:
            # Redis fans every event out to every worker. Private orders with
            # no local subscribers must not fill this worker's bounded queue.
            return
        try:
            self.queue.put_nowait(event)
            self._peak("queue", self.queue.qsize())
        except asyncio.QueueFull:
            # Bounded memory; force clients to reconcile after reconnecting.
            self.counters["overflow"] += 1
            self.resync_cause = self.resync_cause or "queue_overflow"

    async def emit_event(self, event):
        event = sanitized_event(event)
        if event is None:
            return
        topic = event["topic"]
        recipients = [(sid, self.connections[sid]) for sid, _ in self.sio.manager.get_participants("/", topic)
                      if sid in self.connections and self.connections[sid].receives(topic)]
        for offset in range(0, len(recipients), 250):
            entries = recipients[offset:offset + 250]
            try:
                valid = await self._batch(entries, topic)
                reason = "event_auth_denied"
            except Exception:
                valid = set()
                reason = "event_auth_error"
            targets, denied = [], []
            for sid, connection in entries:
                if self.connections.get(sid) is not connection or not connection.receives(topic):
                    continue
                if sid not in valid:
                    denied.append(sid)
                elif event['type'] == 'chat.message':
                    try:
                        delivery = await asyncio.to_thread(self._chat_message, connection, event)
                    except Exception:
                        await self._close(sid, "chat_error")
                        continue
                    if (delivery is not None and self.connections.get(sid) is connection
                            and topic in connection.topics):
                        await self.sio.emit(event['type'], delivery, to=sid)
                else:
                    targets.append(sid)
            # Only the revalidated SIDs, never the whole room. Socket.IO can
            # encode once and enqueue all identical frames in one loop turn.
            if targets:
                await self.sio.emit(event["type"], event, to=targets)
            if denied:
                await asyncio.gather(*(self._close(sid, reason) for sid in denied))

    def _chat_message(self, connection, event):
        from .v32_chat import realtime_message
        with self.db.sessions() as db:
            identity = _identity(db, connection.token, self.settings)
            if identity != connection.identity:
                return None
            return realtime_message(db, identity, event)

    async def _event_loop(self):
        while True:
            event = await self.queue.get()
            if self.resync_cause:
                cause, self.resync_cause = self.resync_cause, None
                await asyncio.gather(*(self._close(sid, cause) for sid in list(self.connections)))
            await self.emit_event(event)

    async def _revalidate_loop(self):
        while True:
            await asyncio.sleep(self.settings.websocket_revalidate_seconds)
            entries = list(self.connections.items())
            for offset in range(0, len(entries), 250):
                batch = entries[offset:offset + 250]
                try:
                    valid = await self._batch(batch)
                    reason = "periodic_auth_denied"
                except Exception:
                    valid = set()
                    reason = "periodic_auth_error"
                denied = [sid for sid, c in batch if sid not in valid and self.connections.get(sid) is c]
                if denied:
                    await asyncio.gather(*(self._close(sid, reason) for sid in denied))

    async def start(self):
        if not self.tasks:
            self.tasks = [asyncio.create_task(self._event_loop()), asyncio.create_task(self._revalidate_loop()),
                          asyncio.create_task(self._stats_loop())]

    async def stop(self):
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        self.tasks = []
        await asyncio.gather(*(self._close(sid, "shutdown") for sid in list(self.connections)))
        self.bridge.remove_listener(self._enqueue)
        with suppress(asyncio.TimeoutError):
            await asyncio.wait_for(self.sio.shutdown(), timeout=2)

    async def __call__(self, scope, receive, send):
        if scope["type"] not in {"http", "websocket"}:
            await self.asgi(scope, receive, send)
            return
        try:
            raw_query = scope.get("query_string", b"")
            if len(raw_query) > 1024:
                raise ValueError
            query = parse_qs(raw_query.decode("ascii"), keep_blank_values=True)
            headers = {key.lower(): value for key, value in scope.get("headers", [])}
            origin = headers.get(b"origin")
            if (set(query) - {"EIO", "transport", "sid", "t", "b64"}
                    or query.get("transport") != ["websocket"] or query.get("EIO") != ["4"]
                    or (origin is not None and origin.decode("ascii") !=
                        self.settings.origin_for_role(PORTALS.get(scope.get(SCOPE_KEY))))):
                raise ValueError
            if scope["type"] != "websocket" or self.bridge.connections >= self.settings.max_websockets:
                raise ValueError
        except (ValueError, UnicodeError):
            if scope["type"] == "websocket":
                await send({"type": "websocket.close", "code": 1008})
            else:
                await send({"type": "http.response.start", "status": 400,
                            "headers": [(b"content-type", b"application/json"), (b"cache-control", b"no-store")]})
                await send({"type": "http.response.body", "body": b'{"error":{"code":"WEBSOCKET_REQUIRED"}}'})
            return
        # Reservations include physical connections awaiting the auth packet.
        self.bridge.connections += 1
        scope = dict(scope)
        authenticated = scope["snackup.authenticated"] = asyncio.Event()
        deadline = scope["snackup.auth_deadline"] = time.monotonic() + self.handshake_timeout_seconds

        async def receive_with_auth_deadline():
            # This is one overall deadline, so unauthenticated ping/pong traffic
            # cannot keep a physical connection and consume capacity forever.
            if authenticated.is_set():
                return await receive()
            try:
                return await asyncio.wait_for(receive(), timeout=max(0, deadline - time.monotonic()))
            except asyncio.TimeoutError:
                with suppress(Exception):
                    await send({"type": "websocket.close", "code": 1008})
                return {"type": "websocket.disconnect", "code": 1008}

        try:
            await self.asgi(scope, receive_with_auth_deadline, send)
        finally:
            self.bridge.connections -= 1


def install_socketio(app):
    gateway = SocketIOGateway(app)
    app.state.socketio_gateway = gateway
    app.mount("/socket.io", gateway, name="socketio")
    return gateway
