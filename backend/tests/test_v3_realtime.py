"""Actual Engine.IO/Socket.IO frames over the mounted ASGI WebSocket path."""
from contextlib import contextmanager
from datetime import timedelta
import json
import os
import time
from uuid import uuid4

import jwt
import pytest
from fastapi.testclient import TestClient
from redis import Redis
from sqlalchemy import select
from starlette.websockets import WebSocketDisconnect

from snackup.db import OutboxEvent, emit_event, utcnow
from snackup.identity_models import RefreshSession, User
from snackup.main import create_app
from snackup.operation_models import Business

pytestmark = pytest.mark.v3
PATH = "/socket.io/?EIO=4&transport=websocket"
UPGRADE = {"Upgrade": "websocket"}


def packet(ws):
    while True:
        value = ws.receive_text()
        if value == "2":
            ws.send_text("3")
        else:
            return value


@contextmanager
def connected(client, token, origin="http://testserver"):
    with client.websocket_connect(PATH, headers={**UPGRADE, "Origin": origin}) as ws:
        assert packet(ws).startswith("0{")
        ws.send_text("40" + json.dumps({"token": token}))
        result = packet(ws)
        assert result.startswith("40{"), result
        yield ws


def subscribe(ws, topics, action="subscribe", number=1):
    ws.send_text("42" + str(number) + json.dumps([action, {"topics": topics}]))
    response = packet(ws)
    assert response.startswith("43" + str(number)), response
    return json.loads(response[len("43" + str(number)):])[0]


def access(tokens, identity):
    return tokens[identity]["Authorization"].removeprefix("Bearer ")


def test_wire_heartbeat_keeps_margin_for_a_short_stall(client):
    with client.websocket_connect(PATH, headers={**UPGRADE, "Origin": "http://testserver"}) as ws:
        opening = packet(ws)
        assert opening.startswith("0{")
        handshake = json.loads(opening[1:])
        assert handshake["pingTimeout"] == 20_000
        assert 0 < handshake["pingInterval"] <= handshake["pingTimeout"] - 5_000


def test_socketio_wire_uses_websocket_handshake_and_filters_order_data(client, app, tokens):
    with connected(client, access(tokens, "student")) as ws:
        assert subscribe(ws, ["room_user_student"])["topics"] == ["user:student:orders"]
        event = {"id": "event-1", "type": "order.updated", "topic": "user:student:orders",
                 "occurredAt": utcnow().isoformat(), "data": {"id": "order-1", "businessId": "business-1",
                     "status": "ready", "version": 4, "pickupCode": "938271", "numeroDeControl": "PRIVATE",
                     "customer": {"matricula": "PRIVATE"}, "refreshToken": "PRIVATE"}}
        client.portal.call(app.state.socketio_gateway.emit_event, event)
        kind, received = json.loads(packet(ws)[2:])
        assert kind == "order.updated" and received["id"] == "event-1"
        assert received["occurredAt"] == event["occurredAt"]
        assert set(received["data"]) == {"id", "businessId", "status", "version"}
        assert "PRIVATE" not in json.dumps(received) and "938271" not in json.dumps(received)
        assert subscribe(ws, ["room_user_student"], "unsubscribe", 2) == {"ok": True, "topics": []}


@pytest.mark.parametrize("identity,topic", [
    ("student", "user:other-student:orders"), ("student", "business:business-1:orders"),
    ("operator", "business:business-2:orders"), ("operator", "room_user_student"),
    ("operator", "business:business-2"), ("operator", "business:business-2:products"),
    ("admin", "room_business_business-1"), ("admin", "user:student:orders"),
])
def test_private_rooms_cannot_cross_user_business_or_role(client, tokens, identity, topic):
    with connected(client, access(tokens, identity)) as ws:
        assert subscribe(ws, [topic]) == {"ok": False, "error": {"code": "FORBIDDEN"}}


@pytest.mark.parametrize("identity", ["student", "operator", "admin"])
def test_authenticated_catalog_subscriptions_and_real_sql_outbox(client, app, tokens, identity):
    business = "business-1" if identity == "operator" else "business-2"
    with connected(client, access(tokens, identity)) as ws:
        assert subscribe(ws, [f"business:{business}", f"business:{business}:products"])["ok"]
        with app.state.db.sessions.begin() as db:
            emit_event(db, f"business:{business}:products", "product.updated", {
                "id": "catalog-product", "businessId": business, "stock": 0, "isAvailable": False,
                "version": 3, "pickupCode": "FORBIDDEN"})
        client.portal.call(app.state.events.dispatch_once)
        kind, event = json.loads(packet(ws)[2:])
        assert kind == "product.updated" and event["data"]["stock"] == 0
        assert event["occurredAt"] and "pickupCode" not in event["data"]
        with app.state.db.sessions() as db:
            assert db.scalar(select(OutboxEvent)).published_at is not None


@pytest.mark.parametrize("query,origin", [
    ("&token=credential-in-url", "http://testserver"), ("&accessToken=credential", "http://testserver"),
    ("", "https://other-origin.invalid"),
])
def test_query_credentials_and_foreign_origins_are_rejected(client, query, origin):
    with pytest.raises(WebSocketDisconnect) as closed:
        with client.websocket_connect(PATH + query, headers={**UPGRADE, "Origin": origin}):
            pytest.fail("Forbidden Socket.IO handshake was accepted")
    assert closed.value.code == 1008


def test_no_http_polling_transport_or_cookie_authentication(client, tokens):
    assert client.get("/socket.io/?EIO=4&transport=polling").status_code == 400
    with client.websocket_connect(PATH, headers=UPGRADE) as ws:
        assert packet(ws).startswith("0{")
        ws.send_text("40")
        assert packet(ws).startswith("44"), "A refresh cookie is not Socket.IO authentication"


def test_expired_handshake_and_revoked_before_emit_fail_closed(client, app, tokens):
    token = access(tokens, "student")
    claims = jwt.decode(token, options={"verify_signature": False})
    claims["exp"] = int(time.time()) - 1
    expired = jwt.encode(claims, app.state.settings.secret_key, algorithm="HS256")
    with client.websocket_connect(PATH, headers=UPGRADE) as ws:
        packet(ws)
        ws.send_text("40" + json.dumps({"token": expired}))
        rejected = packet(ws)
        assert rejected.startswith("44") and "TOKEN_EXPIRED" in rejected
    with connected(client, token) as ws:
        assert subscribe(ws, ["user:student:orders"])["ok"]
        with app.state.db.sessions.begin() as db:
            user = db.get(User, "student")
            user.auth_version += 1
        client.portal.call(app.state.socketio_gateway.emit_event, {
            "id": "revoked", "type": "order.updated", "topic": "user:student:orders",
            "data": {"id": "private", "status": "ready", "version": 1}})
        assert packet(ws) == "41"


def test_batch_delivery_is_exact_and_rechecks_each_recipient(client, app, tokens):
    gateway = app.state.socketio_gateway
    topic = "business:business-1:products"
    with (connected(client, access(tokens, "student")) as student,
          connected(client, access(tokens, "other-student")) as revoked,
          connected(client, access(tokens, "operator")) as operator,
          connected(client, access(tokens, "admin")) as outside):
        for ws in (student, revoked, operator):
            assert subscribe(ws, [topic])["ok"]
        assert subscribe(outside, ["business:business-2:products"])["ok"]
        with app.state.db.sessions.begin() as db:
            db.get(User, "other-student").auth_version += 1
        client.portal.call(gateway.emit_event, {
            "id": "item-1", "type": "product.updated", "topic": topic,
            "data": {"id": "p1", "stock": 10, "pickupCode": "PRIVATE"}})
        assert packet(revoked) == "41"
        for ws in (student, operator):
            kind, event = json.loads(packet(ws)[2:])
            assert kind == "product.updated" and event["data"] == {"id": "p1", "stock": 10}
        # A stray event or a duplicate would be received before this ACK.
        for ws in (student, operator, outside):
            assert subscribe(ws, ["business:business-1"], number=2)["ok"]


def test_unrelated_broadcasts_do_not_evict_local_subscribers(client, app, tokens):
    gateway = app.state.socketio_gateway

    def publish():
        for i in range(gateway.queue.maxsize + 1):
            gateway._enqueue({"topic": f"user:absent-{i}:orders", "type": "order.updated", "data": {}})
        assert gateway.queue.empty() and gateway.resync_cause is None
        gateway._enqueue({"topic": "user:student:orders", "type": "order.updated",
                          "id": "local", "data": {"id": "own", "version": 1}})

    with connected(client, access(tokens, "student")) as ws:
        assert subscribe(ws, ["room_user_student"])["ok"]
        client.portal.call(publish)
        assert json.loads(packet(ws)[2:])[1]["id"] == "local"
        client.portal.call(gateway._enqueue, {"type": "resync.required"})
        assert packet(ws) == "41"
        assert gateway.counters["close_broker_resync"] == 1


def test_batch_fails_closed_when_authorization_unavailable(client, app, tokens, monkeypatch):
    from sqlalchemy.exc import TimeoutError
    gateway = app.state.socketio_gateway

    def unavailable(*args):
        raise TimeoutError("do not log session details")

    with connected(client, access(tokens, "student")) as ws:
        assert subscribe(ws, ["room_user_student"])["ok"]
        monkeypatch.setattr(gateway, "_validate_batch", unavailable)
        client.portal.call(gateway.emit_event, {
            "type": "order.updated", "topic": "user:student:orders", "data": {"id": "own"}})
        assert packet(ws) == "41"
        assert gateway.counters["validationError_pool"] == 1
        assert gateway.counters["close_event_auth_error"] == 1


def test_student_catalog_notices_on_active_create_and_deactivation_without_explicit_topic(client, app, tokens):
    from test_v3_admin import business_body

    def notice(ws):
        client.portal.call(app.state.events.dispatch_once)
        kind, event = json.loads(packet(ws)[2:])
        assert kind == event["type"] == "catalog.changed"
        assert event["topic"] == "catalog" and event["data"] == {}
        return event["id"]

    with (connected(client, access(tokens, "student")) as student,
          connected(client, access(tokens, "operator")) as operator,
          connected(client, access(tokens, "admin")) as admin):
        # The first shop in an empty catalog has no existing per-shop room.
        created = client.post("/api/v1/admin/businesses", json=business_body(), headers=tokens["admin"])
        assert created.status_code == 201
        created_id = notice(student)
        bid = created.json()["business"]["id"]
        rooms = ["business:" + bid, "business:" + bid + ":products"]
        assert subscribe(student, rooms + ["user:student:orders"])["ok"]
        assert client.delete("/api/v1/admin/businesses/" + bid, headers=tokens["admin"]).status_code == 204
        removed_id = notice(student)
        assert created_id and removed_id and created_id != removed_id
        assert subscribe(student, rooms, "unsubscribe", 2) == {"ok": True, "topics": ["user:student:orders"]}
        # ACKs would be preceded by any duplicate or out-of-scope notification.
        assert subscribe(student, ["user:student:orders"], number=3)["ok"]
        for ws in (operator, admin):
            assert subscribe(ws, ["business:business-1"]) == {"ok": True, "topics": ["business:business-1"]}


def test_legacy_membership_events_and_unsubscribe_from_inactive_business(client, app, tokens):
    path = "/api/legacy/v1/admin/businesses"
    headers = tokens["admin"]
    body = {"name": "QA", "category": "Comida", "description": "Local", "isActive": True}
    created = client.post(path, headers=headers, json={**body, "cafeteriaId": "cafeteria", "timezone": "America/Mexico_City"})
    assert created.status_code == 201
    bid = created.json()["id"]
    topic = "business:" + bid
    with connected(client, access(tokens, "student")) as student:
        assert subscribe(student, [topic]) == {"ok": True, "topics": [topic]}
        for version, active in enumerate((True, False, True), start=1):
            changed = client.patch(path + "/" + bid, headers=headers,
                                   json={**body, "isActive": active, "expectedVersion": version})
            assert changed.status_code == 200
            if not active:
                assert subscribe(student, [topic], "unsubscribe", 2) == {"ok": True, "topics": []}
                assert subscribe(student, [topic], number=3)["error"]["code"] == "FORBIDDEN"
    # Creation, deactivation and reactivation only. Neither a normal edit nor a
    # rejected stale write generates another catalog-wide refresh.
    assert client.patch(path + "/" + bid, headers=headers,
                        json={**body, "isActive": False, "expectedVersion": 1}).status_code == 409
    with app.state.db.sessions() as db:
        rows = db.scalars(select(OutboxEvent).where(OutboxEvent.topic == "catalog")).all()
        assert [(row.event_type, row.data) for row in rows] == [("catalog.changed", {})] * 3


def test_catalog_event_redacts_payload_and_revalidates_students_in_one_batch(client, app, tokens):
    from sqlalchemy import event as sql_event
    gateway = app.state.socketio_gateway
    with (connected(client, access(tokens, "student")) as student,
          connected(client, access(tokens, "other-student")) as revoked):
        with app.state.db.sessions.begin() as db:
            db.get(User, "other-student").auth_version += 1
        queries = []

        def count_reads(_connection, _cursor, statement, *_):
            if statement.lstrip().upper().startswith("SELECT"):
                queries.append(statement)

        sql_event.listen(app.state.db.engine, "before_cursor_execute", count_reads)
        try:
            client.portal.call(gateway.emit_event, {
                "id": "catalog-change", "type": "catalog.changed", "topic": "catalog",
                "data": {"id": "PRIVATE", "ownerId": "PRIVATE", "email": "PRIVATE", "pickupCode": "PRIVATE"}})
        finally:
            sql_event.remove(app.state.db.engine, "before_cursor_execute", count_reads)
        assert len(queries) == 1
        assert packet(revoked) == "41"
        kind, event = json.loads(packet(student)[2:])
        assert kind == "catalog.changed" and event["data"] == {} and "PRIVATE" not in json.dumps(event)


def test_periodic_revocation_disconnects_an_idle_connection(client, app, tokens):
    app.state.settings.websocket_revalidate_seconds = 1
    token = access(tokens, "operator")
    sid = jwt.decode(token, options={"verify_signature": False})["sid"]
    with connected(client, token) as ws:
        with app.state.db.sessions.begin() as db:
            db.get(RefreshSession, sid).revoked_at = utcnow()
        started = time.monotonic()
        assert packet(ws) == "41"
        assert time.monotonic() - started < 3


def test_unauthenticated_socketio_connections_share_legacy_capacity(client, app):
    app.state.settings.max_websockets = 1
    with client.websocket_connect(PATH, headers=UPGRADE) as ws:
        packet(ws)
        with pytest.raises(WebSocketDisconnect) as closed:
            with client.websocket_connect("/api/legacy/v1/realtime", headers={"Origin": "http://testserver"}):
                pytest.fail("Pending Socket.IO connection did not reserve capacity")
        assert closed.value.code == 1008


def test_socketio_auth_deadline_cannot_be_extended_by_unauthed_pongs(client, app):
    app.state.socketio_gateway.handshake_timeout_seconds = 0.2
    with client.websocket_connect(PATH, headers=UPGRADE) as ws:
        packet(ws)
        ws.send_text("3")
        with pytest.raises(WebSocketDisconnect) as closed:
            packet(ws)
        assert closed.value.code == 1008


def test_redis_delivers_committed_event_to_socketio_clients_on_two_workers(client, app, tokens):
    url = os.environ.get("SNACKUP_TEST_REDIS_URL")
    if not url:
        pytest.skip("A dedicated Redis service is required for cross-worker delivery.")
    business_id = "redis-business-" + uuid4().hex
    with app.state.db.sessions.begin() as db:
        db.add(Business(id=business_id, name="Isolated test catalog", cafeteria_id="test", cafeteria_name="Test"))
    app.state.settings.redis_url = url
    app.state.events.redis = Redis.from_url(url, socket_timeout=2, socket_connect_timeout=2)
    peer = create_app(app.state.settings.model_copy())
    with TestClient(peer) as second:
        with connected(client, access(tokens, "student")) as first_ws, connected(second, access(tokens, "student")) as second_ws:
            topic = f"business:{business_id}:products"
            assert subscribe(first_ws, [topic])["ok"]
            assert subscribe(second_ws, [topic])["ok"]
            client.portal.call(app.state.events.start)
            second.portal.call(peer.state.events.start)
            with app.state.db.sessions.begin() as db:
                emit_event(db, topic, "product.updated", {"id": "shared-product", "businessId": business_id,
                                                          "stock": 2, "version": 8})
            client.portal.call(app.state.events.dispatch_once)
            one, two = json.loads(packet(first_ws)[2:]), json.loads(packet(second_ws)[2:])
            assert one == two and one[0] == "product.updated" and one[1]["data"]["version"] == 8
