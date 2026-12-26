"""Persist a validated reservation in one round trip under the stock locks."""
import logging

from pydantic_core import to_json
from sqlalchemy import text

from .db import utcnow


class IncompleteReservation(Exception):
    """A checked write affected fewer rows than required, before COMMIT."""


log = logging.getLogger("snackup.orders")


_ORDER = """
    INSERT INTO orders (
        id, pickup_code, business_id, student_id, order_number, customer_name,
        customer_institutional_id, total, subtotal, created_at, updated_at, version,
        status, payment_method, payment_status, stock_restored, scheduled_pickup_time
    ) VALUES (
        :oid, :code, :business_id, :student_id, :order_number, :customer_name,
        :customer_institutional_id, :total, :subtotal, :created_at, :updated_at, :version,
        :status, :payment_method, :payment_status, :stock_restored, :scheduled_pickup_time
    ) ON CONFLICT (pickup_code) WHERE length(pickup_code) = 6 DO NOTHING RETURNING id
"""

# Each write depends on the order returned by the INSERT. A pickup-code
# collision must write nothing, including stock, receipt and notifications.
_DETAILS = """
    , changed AS (
        UPDATE products AS p SET stock = s.stock, is_available = s.available,
            version = s.version, updated_at = s.updated_at
        FROM json_to_recordset(CAST(:stock AS json)) AS s(
            id text, stock integer, available boolean, version integer, updated_at timestamptz)
        WHERE p.id = s.id AND p.business_id = :shop AND p.version = s.version - 1
          AND EXISTS (SELECT FROM inserted)
        RETURNING p.id
    ), lines AS (
        INSERT INTO order_items (id, order_id, product_id, name, price, quantity, notes, reserved_quantity)
        SELECT i.id, inserted.id, product_id, name, price, quantity, notes, reserved_quantity
        FROM json_to_recordset(CAST(:items AS json)) AS i(
            id text, product_id text, name text, price numeric, quantity integer, notes text,
            reserved_quantity integer) CROSS JOIN inserted
        RETURNING id
    ), receipt AS (
        INSERT INTO idempotency_records
            (id, user_id, key, payload_hash, order_id, response_json, created_at, updated_at)
        SELECT :receipt, :buyer, :key, :digest, id, CAST(:result AS json), :stamp, :stamp FROM inserted
        RETURNING id
    ), history AS (
        INSERT INTO order_transitions
            (id, order_id, actor_id, to_status, version, action, actor_role, created_at)
        SELECT :transition, id, :buyer, 'pending', 1, 'created', 'ALUMNO', :stamp FROM inserted
        RETURNING id
    ), events AS (
        INSERT INTO outbox_events (event_id, topic, event_type, data, created_at, publish_attempts)
        SELECT event_id, topic, event_type, data, :stamp, 0
        FROM json_to_recordset(CAST(:events AS json)) AS e(
            event_id text, topic text, event_type text, data json) CROSS JOIN inserted
        RETURNING id
    ), removed AS (
        DELETE FROM cart_items
        WHERE user_id = :buyer AND id = ANY(CAST(:cart_ids AS text[]))
          AND EXISTS (SELECT FROM inserted)
        RETURNING id
    )
    SELECT (SELECT count(*) FROM changed), (SELECT count(*) FROM lines), (SELECT count(*) FROM events),
           (SELECT count(*) FROM receipt), (SELECT count(*) FROM history), (SELECT count(*) FROM removed)
    FROM inserted
"""

_RESERVE = text("WITH inserted AS (" + _ORDER + ")" + _DETAILS)
# A meal voucher references the order and must be visible to its DTO query,
# so it still needs an earlier INSERT in the same transaction.
_VOUCHER_ORDER = text(_ORDER)
_VOUCHER_DETAILS = text("WITH inserted AS (SELECT id FROM orders WHERE id = :oid)" + _DETAILS)


def insert_voucher_order(db, order, values):
    return db.connection().scalar(_VOUCHER_ORDER, {
        **values, "oid": order.id, "code": order.pickup_code,
    }) is not None


def persist_reservation(db, order, products, events, key, digest, result, values, cart_rows, write_ids, event_ids):
    voucher = order.payment_method == "ValeComida"
    params = {
        **values, "code": order.pickup_code,
        "oid": order.id, "buyer": order.student_id, "shop": order.business_id,
        "key": key, "digest": digest, "result": to_json(result).decode(),
        "cart_ids": [row.id for row in cart_rows],
        "stamp": utcnow(), **write_ids,
        "stock": to_json([
            dict(id=p.id, stock=p.stock, available=p.is_available,
                 version=p.version, updated_at=p.updated_at.isoformat())
            for p in products
        ]).decode(),
        "items": to_json([
            dict(id=i.id, product_id=i.product_id, name=i.name, price=str(i.price),
                 quantity=i.quantity, notes=i.notes, reserved_quantity=i.reserved_quantity)
            for i in order.items
        ]).decode(),
        "events": to_json([
            dict(event_id=event_ids[index], topic=topic, event_type=kind, data=data)
            for index, (topic, kind, data) in enumerate(events)
        ]).decode(),
    }
    counts = db.connection().execute(_VOUCHER_DETAILS if voucher else _RESERVE, params).one_or_none()
    if counts is None and not voucher:
        return False
    expected = (len(products), len(order.items), len(events), 1, 1, len(cart_rows))
    if counts is None or tuple(counts) != expected:
        # No customer or receipt data in logs. The caller must discard the
        # entire transaction before making a fresh attempt with the same key.
        log.error("Reservation row counts (stock,lines,events,receipt,history,cart) expected=%s observed=%s",
                  expected, tuple(counts) if counts is not None else None)
        raise IncompleteReservation
    return True
