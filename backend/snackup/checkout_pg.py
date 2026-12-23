"""Persist a validated reservation in one round trip under the stock locks."""
import json

from sqlalchemy import text

from .db import new_id, utcnow


# All products have already been locked and priced. Only the caller calculates
# quantities, availability and versions. A failed substatement rolls back the
# entire purchase, including its number and the preceding order INSERT.
_RESERVE = text("""
    WITH changed AS (
        UPDATE products AS p SET stock = s.stock, is_available = s.available,
            version = s.version, updated_at = s.updated_at
        FROM json_to_recordset(CAST(:stock AS json)) AS s(
            id text, stock integer, available boolean, version integer, updated_at timestamptz)
        WHERE p.id = s.id AND p.business_id = :shop AND p.version = s.version - 1
        RETURNING p.id
    ), lines AS (
        INSERT INTO order_items (id, order_id, product_id, name, price, quantity, notes, reserved_quantity)
        SELECT id, :oid, product_id, name, price, quantity, notes, reserved_quantity
        FROM json_to_recordset(CAST(:items AS json)) AS i(
            id text, product_id text, name text, price numeric, quantity integer, notes text,
            reserved_quantity integer)
        RETURNING id
    ), receipt AS (
        INSERT INTO idempotency_records
            (id, user_id, key, payload_hash, order_id, response_json, created_at, updated_at)
        VALUES (:receipt, :buyer, :key, :digest, :oid, CAST(:result AS json), :stamp, :stamp)
    ), history AS (
        INSERT INTO order_transitions
            (id, order_id, actor_id, to_status, version, action, actor_role, created_at)
        VALUES (:transition, :oid, :buyer, 'pending', 1, 'created', 'ALUMNO', :stamp)
    ), events AS (
        INSERT INTO outbox_events (event_id, topic, event_type, data, created_at, publish_attempts)
        SELECT event_id, topic, event_type, data, :stamp, 0
        FROM json_to_recordset(CAST(:events AS json)) AS e(
            event_id text, topic text, event_type text, data json)
        RETURNING id
    )
    SELECT (SELECT count(*) FROM changed), (SELECT count(*) FROM lines), (SELECT count(*) FROM events)
""")


def persist_reservation(db, order, products, events, key, digest, result):
    params = {
        "oid": order.id, "buyer": order.student_id, "shop": order.business_id,
        "key": key, "digest": digest, "result": json.dumps(result),
        "stamp": utcnow(), "receipt": new_id(), "transition": new_id(),
        "stock": json.dumps([
            dict(id=p.id, stock=p.stock, available=p.is_available,
                 version=p.version, updated_at=p.updated_at.isoformat())
            for p in products
        ]),
        "items": json.dumps([
            dict(id=i.id, product_id=i.product_id, name=i.name, price=str(i.price),
                 quantity=i.quantity, notes=i.notes, reserved_quantity=i.reserved_quantity)
            for i in order.items
        ]),
        "events": json.dumps([
            dict(event_id=new_id(), topic=topic, event_type=kind, data=data)
            for topic, kind, data in events
        ]),
    }
    counts = db.connection().execute(_RESERVE, params).one()
    if tuple(counts) != (len(products), len(order.items), len(events)):
        raise RuntimeError("Incomplete reservation write")
    # The statement above already wrote these locked columns. Discard their
    # pending ORM history so a later flush cannot apply a second update.
    for product in products:
        db.expire(product, ["stock", "is_available", "version", "updated_at"])
