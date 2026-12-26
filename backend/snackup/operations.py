"""Transactional catalog, kitchen and student ordering HTTP API."""
from __future__ import annotations

import hashlib
import hmac
import io
import json
import logging
import re
import secrets
import string
from datetime import date as Date, datetime, time, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from types import SimpleNamespace
from typing import Annotated, Literal
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Body, Depends, File, Form, Header, Query, Request, Response, UploadFile
from pydantic import BaseModel, ConfigDict, Field, StrictInt
from sqlalchemy import and_, bindparam, case, func, or_, select, true, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, load_only
from sqlalchemy.orm.attributes import set_committed_value

from .auth import LockedBuyer, as_utc, checkout_context, current_user, recheck_locked_buyer, require_business, require_student
from .common import iso, page_result, require, validate_body, version_check
from .db import emit_event, get_db, new_id, utcnow
from .errors import ApiError
from .identity_models import User
from .media_validation import validated_image
from .operation_models import Business, IdempotencyRecord, MediaFile, Order, OrderItem, OrderTransition, Product
from .v32_models import CartItem

router = APIRouter()
log = logging.getLogger("snackup.orders")
ACTIVE = ("pending", "accepted", "preparing", "ready")
DB = Annotated[Session, Depends(get_db, scope="function")]
Operator = Annotated[User, Depends(require_business)]
Student = Annotated[User, Depends(require_student)]
PAGE = Annotated[int, Query(ge=1)]
LIMIT = Annotated[int, Query(ge=1, le=200)]


def business_dict(b: Business) -> dict:
    return {"id": b.id, "name": b.name, "category": b.category, "description": b.description,
            "timezone": b.timezone, "cafeteriaId": b.cafeteria_id, "cafeteriaName": b.cafeteria_name,
            "isActive": b.is_active, "isOpen": b.is_open, "version": b.version}


def product_dict(p: Product) -> dict:
    return {"id": p.id, "businessId": p.business_id, "name": p.name, "description": p.description,
            "category": p.category, "price": float(p.price), "stock": p.stock, "imageUrl": p.image_url,
            "isAvailable": p.is_available, "isFeatured": p.is_featured, "version": p.version,
            "updatedAt": iso(p.updated_at)}


def order_dict(o: Order, db: Session, include_pickup: bool = False) -> dict:
    """Default DTO never reveals the code, student ID, email or academic ID."""
    result = {"id": o.id, "businessId": o.business_id, "orderNumber": o.order_number,
              "version": o.version, "status": o.status, "customerName": o.customer_name,
              "paymentMethod": "cash" if o.payment_method == "Efectivo" else o.payment_method,
              "paymentStatus": o.payment_status,
              "total": float(o.total), "subtotal": float(o.total),
              "items": [{"id": x.id, "productId": x.product_id, "name": x.name,
                         "quantity": x.quantity, "price": float(x.price), "notes": x.notes} for x in o.items],
              "cancelReason": o.cancel_reason, "cancelNotes": o.cancel_notes}
    for key, attr in (("createdAt", "created_at"), ("updatedAt", "updated_at"),
                      ("acceptedAt", "accepted_at"), ("preparingAt", "preparing_at"),
                      ("readyAt", "ready_at"), ("completedAt", "completed_at"),
                      ("cancelledAt", "cancelled_at"), ("scheduledPickupTime", "scheduled_pickup_time")):
        value = getattr(o, attr)
        result[key] = iso(value) if value else None
    if include_pickup:
        result["pickupCode"] = o.pickup_code
    return result


def _business(db: Session, user: User, business_id: str, lock: bool = False) -> Business:
    require(user.business_id == business_id, 403, "FORBIDDEN", "El local no pertenece a esta cuenta.")
    stmt = select(Business).where(Business.id == business_id)
    if lock:
        stmt = stmt.with_for_update().execution_options(populate_existing=True)
    b = db.scalar(stmt)
    require(b is not None, 404, "NOT_FOUND", "Local no encontrado.")
    require(b.is_active, 403, "BUSINESS_INACTIVE", "El local está desactivado.")
    return b


def _product(db: Session, user: User, product_id: str, lock: bool = False) -> Product:
    stmt = select(Product).where(Product.id == product_id, Product.business_id == user.business_id,
                                 Product.is_deleted.is_(False))
    if lock:
        stmt = stmt.with_for_update().execution_options(populate_existing=True)
    product = db.scalar(stmt)
    require(product is not None, 404, "NOT_FOUND", "Producto no encontrado.")
    _business(db, user, product.business_id)
    return product


def _touch(record) -> None:
    record.version += 1
    record.updated_at = utcnow()


def effective_availability(product: Product) -> bool:
    """A stock return must never undo an operator's explicit pause."""
    return bool(product.manual_available and not product.is_deleted and
                (product.stock is None or product.stock > 0))


def check_optional_version(record, body: dict) -> None:
    if "expectedVersion" not in body:
        return
    expected = body["expectedVersion"]
    require(type(expected) is int and expected >= 1, 422, "INVALID_INPUT",
            "expectedVersion debe ser un entero positivo.")
    if record.version != expected:
        raise ApiError(409, "VERSION_CONFLICT", "El recurso cambió; vuelve a consultarlo.",
                       {"currentVersion": record.version})


def _product_event(db: Session, product: Product) -> None:
    emit_event(db, *_product_update(product))


def _product_update(product):
    return (f"business:{product.business_id}:products", "product.updated", {
        "id": product.id, "businessId": product.business_id, "version": product.version,
        "updatedAt": iso(product.updated_at), "isAvailable": product.is_available,
        "stock": product.stock, "deletedAt": iso(product.deleted_at),
    })


def _product_fields(db: Session, b: Business, data: dict, request: Request, current: Product | None = None) -> dict:
    from .v32_services import enforce_featured_limit
    enforce_featured_limit(db, b.id, data["isFeatured"], current.id if current else None)
    price = Decimal(str(data["price"]))
    require(price.is_finite() and price == price.quantize(Decimal("0.01")),
            422, "INVALID_PRICE", "El precio admite como máximo dos decimales.")
    stock = data.get("stock", current.stock if current else None)
    require(stock != 0 or data["isAvailable"] is False, 422, "INVALID_STOCK",
            "Un producto sin existencias debe estar no disponible.")
    image_url = data["imageUrl"]
    if image_url is not None:
        # Only attach media actually uploaded by this business; no arbitrary remote URLs.
        origin = str(request.app.state.settings.public_origin).rstrip("/")
        prefix = origin + "/media/"
        filename = image_url[len(prefix):] if image_url.startswith(prefix) else ""
        media = db.scalar(select(MediaFile).where(MediaFile.filename == filename,
                                                  MediaFile.business_id == b.id,
                                                  MediaFile.purpose == "product",
                                                  MediaFile.deleted_at.is_(None))
                          .with_for_update().execution_options(populate_existing=True))
        require(media is not None, 422, "INVALID_IMAGE", "Sube una imagen de este local antes de asociarla.")
    # Preserve space for returns of already reserved stock, including after edits.
    if current and stock is not None:
        reserved = db.scalar(select(func.coalesce(func.sum(OrderItem.reserved_quantity), 0))
                             .join(Order, Order.id == OrderItem.order_id)
                             .where(OrderItem.product_id == current.id, Order.status.in_(ACTIVE),
                                    Order.stock_restored.is_(False)))
        require(stock + reserved <= 1_000_000, 422, "INVALID_STOCK",
                "El inventario y las reservas pendientes exceden el máximo permitido.")
    fields = {"name": data["name"].strip(), "description": data["description"].strip(),
              "category": data["category"].strip(), "price": price, "image_url": image_url,
              "is_available": data["isAvailable"], "manual_available": data["isAvailable"],
              "is_featured": data["isFeatured"]}
    require(bool(fields["name"] and fields["category"]), 422, "VALIDATION_ERROR", "Nombre y categoría son obligatorios.")
    if "stock" in data:
        fields["stock"] = stock
    return fields


@router.get("/businesses/{id}")
def get_business(id: str, db: DB, user: Operator):
    return business_dict(_business(db, user, id))


@router.patch("/businesses/{id}")
def update_business(id: str, db: DB, user: Operator, body: dict = Body(...)):
    validate_body("updateBusiness", body)
    b = _business(db, user, id, True)
    version_check(b, body["expectedVersion"])
    require(bool(body["name"].strip()), 422, "VALIDATION_ERROR", "El nombre es obligatorio.")
    for field in ("name", "category", "description"):
        setattr(b, field, body[field].strip())
    _touch(b)
    emit_event(db, f"business:{b.id}", "business.updated", {"id": b.id, "version": b.version})
    return business_dict(b)


@router.patch("/businesses/{id}/status")
def set_business_open(id: str, db: DB, user: Operator, body: dict = Body(...)):
    validate_body("setBusinessOpen", body)
    b = _business(db, user, id, True)
    version_check(b, body["expectedVersion"])
    from .v32_services import notify_business_closed
    if b.is_open and not body["isOpen"]:
        notify_business_closed(db, b)
    b.is_open = body["isOpen"]
    _touch(b)
    emit_event(db, f"business:{b.id}", "business.updated", {"id": b.id, "version": b.version})
    return business_dict(b)


@router.get("/businesses/{id}/products")
def list_products(id: str, db: DB, user: Operator, page: PAGE = 1,
                  limit: Annotated[int, Query(ge=1, le=100)] = 20, q: str = "",
                  isAvailable: bool | None = None):
    _business(db, user, id)
    stmt = select(Product).where(Product.business_id == id, Product.is_deleted.is_(False))
    if q:
        stmt = stmt.where(Product.name.ilike(f"%{q.strip()}%"))
    if isAvailable is not None:
        stmt = stmt.where(Product.is_available == isAvailable)
    return page_result(db, stmt.order_by(Product.created_at, Product.id), product_dict, page, limit)


@router.get("/products/{id}")
def get_product(id: str, db: DB, user: Operator):
    return product_dict(_product(db, user, id))


@router.post("/businesses/{id}/products", status_code=201)
def create_product(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    validate_body("createProduct", body)
    b = _business(db, user, id, True)
    p = Product(business_id=b.id, **_product_fields(db, b, body, request))
    db.add(p)
    db.flush()
    _product_event(db, p)
    return product_dict(p)


@router.patch("/products/{id}")
def update_product(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    validate_body("updateProduct", body)
    _business(db, user, user.business_id, True)
    p = _product(db, user, id, True)
    version_check(p, body["expectedVersion"])
    b = _business(db, user, p.business_id)
    for field, value in _product_fields(db, b, body, request, p).items():
        setattr(p, field, value)
    _touch(p)
    _product_event(db, p)
    return product_dict(p)


@router.delete("/products/{id}", status_code=204)
def delete_product(id: str, db: DB, user: Operator, body: dict = Body(...)):
    validate_body("deleteProduct", body)
    p = _product(db, user, id, True)
    version_check(p, body["expectedVersion"])
    p.is_deleted, p.is_available = True, False
    p.deleted_at = utcnow()
    _touch(p)
    _product_event(db, p)
    return Response(status_code=204)


@router.post("/media", status_code=201)
def upload_product_image(request: Request, db: DB, user: Operator,
                         purpose: str = Form(...), file: UploadFile = File(...)):
    b = _business(db, user, user.business_id)
    require(purpose == "product", 422, "INVALID_MEDIA_PURPOSE", "El destino de la imagen debe ser product.")
    content = file.file.read(5 * 1024 * 1024 + 1)
    require(0 < len(content) <= 5 * 1024 * 1024, 413 if content else 422,
            "FILE_TOO_LARGE" if content else "INVALID_IMAGE", "La imagen debe contener entre 1 byte y 5 MiB.")
    with validated_image(content, file.content_type, invalid_message="El archivo no es una imagen válida.") as source:
        # Re-encode raster pixels; discard metadata and any appended executable payload.
        converted = source.convert("RGBA" if "A" in source.getbands() else "RGB")
        encoded = io.BytesIO()
        converted.save(encoded, format="WEBP", quality=85, method=4)
    data = encoded.getvalue()
    media_id = new_id()
    filename = f"{media_id}.webp"
    directory = Path(request.app.state.settings.media_dir)
    directory.mkdir(parents=True, exist_ok=True)
    # A random name cannot collide with a previously published image; never use the supplied filename.
    with (directory / filename).open("xb") as output:
        output.write(data)
    db.add(MediaFile(id=media_id, business_id=b.id, filename=filename, mime_type="image/webp", size=len(data)))
    db.flush()
    return {"id": media_id, "url": str(request.app.state.settings.public_origin).rstrip("/") + "/media/" + filename}


def _order(db: Session, user: User, id: str, student: bool = False, lock: bool = False) -> Order:
    stmt = select(Order).where(Order.id == id)
    stmt = stmt.where(Order.student_id == user.id) if student else stmt.where(Order.business_id == user.business_id)
    if lock:
        stmt = stmt.with_for_update().execution_options(populate_existing=True)
    order = db.scalar(stmt)
    require(order is not None, 404, "NOT_FOUND", "Pedido no encontrado.")
    if not student:
        _business(db, user, order.business_id)
    return order


def _order_event(db: Session, order: Order, created: bool = False) -> None:
    for event in _order_notifications(order, created):
        emit_event(db, *event)


def _order_notifications(order, created):
    event = "order.created" if created else "order.updated"
    data = {"id": order.id, "businessId": order.business_id, "version": order.version,
            "status": order.status, "updatedAt": iso(order.updated_at)}
    return [(f"business:{order.business_id}:orders", event, data),
            (f"user:{order.student_id}:orders", event, data)]


@router.get("/businesses/{id}/orders/active")
def active_orders(id: str, db: DB, user: Operator, page: PAGE = 1, limit: LIMIT = 20):
    _business(db, user, id)
    stmt = select(Order).where(Order.business_id == id, Order.status.in_(ACTIVE)).order_by(Order.created_at, Order.id)
    return page_result(db, stmt, lambda o: order_dict(o, db), page, limit)


@router.get("/orders/{id}")
def get_order(id: str, db: DB, user: Operator):
    return order_dict(_order(db, user, id), db)


def _range(start: Date, end: Date, tz: str) -> tuple[datetime, datetime]:
    require(start <= end and (end - start).days <= 366, 422, "INVALID_DATE_RANGE",
            "El rango debe ser válido y no superar 367 días.")
    zone = ZoneInfo(tz)
    require(end < Date.max, 422, "INVALID_DATE_RANGE", "La fecha final está fuera del rango permitido.")
    return (datetime.combine(start, time.min, zone).astimezone(timezone.utc),
            datetime.combine(end + timedelta(days=1), time.min, zone).astimezone(timezone.utc))


def _history_filter(id: str, start: datetime, end: datetime):
    return and_(Order.business_id == id, or_(
        and_(Order.status == "completed", Order.completed_at >= start, Order.completed_at < end),
        and_(Order.status == "cancelled", Order.cancelled_at >= start, Order.cancelled_at < end)))


def _summary(db: Session, condition) -> dict:
    row = db.execute(select(
        func.coalesce(func.sum(case((Order.status == "completed", 1), else_=0)), 0),
        func.coalesce(func.sum(case((Order.status == "cancelled", 1), else_=0)), 0),
        func.coalesce(func.sum(case((Order.status == "completed", Order.total), else_=0)), 0)
    ).where(condition)).one()
    return {"completed": int(row[0]), "cancelled": int(row[1]), "totalSold": float(row[2])}


@router.get("/businesses/{id}/orders/history")
def order_history(id: str, date: Date, db: DB, user: Operator, page: PAGE = 1, limit: LIMIT = 20):
    b = _business(db, user, id)
    start, end = _range(date, date, b.timezone)
    condition = _history_filter(id, start, end)
    stmt = select(Order).where(condition).order_by(func.coalesce(Order.completed_at, Order.cancelled_at).desc(), Order.id)
    result = page_result(db, stmt, lambda o: order_dict(o, db), page, limit)
    result["summary"] = _summary(db, condition)
    return result


@router.get("/businesses/{id}/stats")
def sales_summary(id: str, db: DB, user: Operator,
                  from_date: Annotated[Date, Query(alias="from")], to: Date):
    b = _business(db, user, id)
    start, end = _range(from_date, to, b.timezone)
    return _summary(db, _history_filter(id, start, end))


def _restore_stock(db: Session, order: Order, request: Request) -> None:
    if order.stock_restored:
        current_user(request, db)
        return
    quantities: dict[str, int] = {}
    for item in order.items:
        quantities[item.product_id] = quantities.get(item.product_id, 0) + item.reserved_quantity
    # Same ascending product lock order as purchases; no double-return after repeated cancellation.
    products = db.scalars(select(Product).where(Product.id.in_(sorted(quantities)))
                          .order_by(Product.id).with_for_update().execution_options(populate_existing=True)).all()
    current_user(request, db)
    for p in products:
        returned = quantities[p.id]
        if returned and p.stock is not None:
            p.stock += returned
            p.is_available = effective_availability(p)
            _touch(p)
            _product_event(db, p)
    order.stock_restored = True


def transition(db: Session, user: User, id: str, action: str, body: dict, request: Request,
               student: bool = False, *, canonical: bool = False) -> dict | Order:
    operation_ids = {"accept": "acceptOrder", "start": "startOrder", "ready": "readyOrder",
                     "complete": "completeOrder", "cancel": "cancelOrder"}
    if not canonical:
        validate_body("acceptOrder" if student else operation_ids[action], body)
    # A request authenticated before waiting must observe a committed account
    # or refresh-family revocation before changing state.
    db.scalar(select(User.id).where(User.id == user.id).with_for_update(key_share=True))
    user = current_user(request, db)
    require_student(user) if student else require_business(user)
    order = _order(db, user, id, student=student, lock=True)
    current_user(request, db)
    if canonical:
        check_optional_version(order, body)
    else:
        version_check(order, body["expectedVersion"])
    allowed = {"accept": ("pending",), "start": ("accepted",), "ready": ("preparing",),
               "complete": ("ready",), "cancel": ("pending",) if student else ("pending", "accepted", "preparing")}
    not_picked_up = canonical and not student and action == "cancel" and body.get("reason") == "not_picked_up"
    if not_picked_up:
        require(order.status == "ready", 400, "INVALID_STATUS_TRANSITION")
        business = db.scalar(select(Business).where(Business.id == order.business_id).with_for_update()
                             .execution_options(populate_existing=True))
        current_user(request, db)
        require(order.ready_at is not None, 422, "READY_TIME_UNAVAILABLE")
        base_time = max(as_utc(order.ready_at), as_utc(order.scheduled_pickup_time or order.ready_at))
        require(utcnow() >= base_time + timedelta(minutes=business.pickup_timeout_minutes),
                422, "PICKUP_TIMEOUT_NOT_REACHED", "Todavía no vence el plazo de recogida.")
        allowed["cancel"] = ("ready",)
    require(order.status in allowed[action], 400 if canonical else 409, "INVALID_STATUS_TRANSITION",
            "La acción no corresponde al estado actual.")
    new_status = {"accept": "accepted", "start": "preparing", "ready": "ready", "complete": "completed", "cancel": "cancelled"}[action]
    if action == "complete":
        request.app.state.limiter.check("pickup", user.id + ":" + order.id, 10, 60)
        matched = hmac.compare_digest(body["code"].strip().encode("utf-8"), order.pickup_code.encode("utf-8"))
        if not matched:
            # Operational audit survives the rejected SQL transaction. Never log
            # either code, the request body, a token, an email or a student ID.
            log.warning("Pickup verification rejected order=%s operator=%s", order.id, user.id)
            raise ApiError(422, "VERIFICATION_FAILED", "El código del pedido es incorrecto.",
                           audit={"actor_id": user.id, "action": "pickup.verification_failed",
                                  "target_type": "order", "target_id": order.id,
                                  "data": {"method": body["method"]}})
        from .v32_services import consume_voucher
        consume_voucher(db, order, utcnow())
        order.verification_method, order.verified_by = body["method"], user.id
        order.verified_at = utcnow()
    if action == "cancel":
        if not student:
            require(body["reason"] != "other" or bool(body.get("notes", "").strip()), 422,
                    "INVALID_CANCEL_REASON", "Describe el motivo de cancelación.")
        # Keep Business before Products to exclude catalog FOR UPDATE edits.
        # Cancellation does not change the business: KEY SHARE is sufficient
        # and can coexist with purchases' NO KEY UPDATE counter lock. Product
        # locks still serialize stock changes; Order prevents double returns.
        db.scalar(select(Business.id).where(Business.id == order.business_id).with_for_update(read=True, key_share=True))
        if not not_picked_up:
            # Revalidates after the final Product wait, before changing stock.
            _restore_stock(db, order, request)
        else:
            current_user(request, db)
        order.cancel_reason = "student_cancelled" if student and not canonical else body["reason"]
        order.cancel_notes = None if student and not canonical else body.get("notes", "").strip() or None
        order.cancelled_by = user.id
        order.cancelled_by_role = "ALUMNO" if student else "COCINA"
    previous = order.status
    order.status = new_status
    if action == "cancel" and body.get("voucherNotRedeemed"):
        from .v32_services import release_voucher
        release_voucher(db, order, user)
    _touch(order)
    setattr(order, new_status + "_at", order.updated_at)
    db.add(OrderTransition(order_id=order.id, actor_id=user.id, from_status=previous,
                           to_status=new_status, version=order.version, action=action,
                           actor_role="ALUMNO" if student else "COCINA",
                           payload={"reason": order.cancel_reason} if action == "cancel" else None))
    _order_event(db, order)
    db.flush()
    if canonical:
        return order
    result = order_dict(order, db, include_pickup=student)
    # Release contended rows in the handler thread, before FastAPI schedules
    # response serialization and dependency teardown on other threads.
    db.commit()
    return result


@router.post("/orders/{id}/accept")
def accept_order(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    return transition(db, user, id, "accept", body, request)


@router.post("/orders/{id}/start")
def start_order(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    return transition(db, user, id, "start", body, request)


@router.post("/orders/{id}/ready")
def ready_order(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    return transition(db, user, id, "ready", body, request)


@router.post("/orders/{id}/complete")
def complete_order(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    return transition(db, user, id, "complete", body, request)


@router.post("/orders/{id}/cancel")
def cancel_order(id: str, request: Request, db: DB, user: Operator, body: dict = Body(...)):
    return transition(db, user, id, "cancel", body, request)


class StudentItemInput(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    productId: str = Field(min_length=1, max_length=36)
    quantity: StrictInt = Field(ge=1, le=99)
    notes: str = Field(default="", max_length=500)


class StudentOrderInput(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    businessId: str = Field(min_length=1, max_length=36)
    items: list[StudentItemInput] = Field(min_length=1, max_length=50)
    paymentMethod: Literal["cash"] = "cash"


@router.get("/student/businesses")
def student_businesses(db: DB, user: Student, page: PAGE = 1, limit: LIMIT = 20):
    return page_result(db, select(Business).where(Business.is_active.is_(True)).order_by(Business.name, Business.id),
                       business_dict, page, limit)


@router.get("/student/businesses/{id}/products")
def student_products(id: str, db: DB, user: Student, page: PAGE = 1,
                     limit: Annotated[int, Query(ge=1, le=100)] = 20):
    b = db.get(Business, id)
    require(b is not None and b.is_active, 404, "NOT_FOUND", "Local no encontrado.")
    stmt = select(Product).where(Product.business_id == id, Product.is_deleted.is_(False),
                                 Product.is_available.is_(True)).order_by(Product.category, Product.name, Product.id)
    return page_result(db, stmt, product_dict, page, limit)


@router.post("/student/orders", status_code=201)
def create_student_order(body: StudentOrderInput, request: Request, db: DB, user: Student,
                         idempotency_key: Annotated[str, Header(alias="Idempotency-Key", min_length=16, max_length=128)]):
    require(bool(re.fullmatch(r"[A-Za-z0-9._:-]{16,128}", idempotency_key)), 422,
            "INVALID_IDEMPOTENCY_KEY", "Utiliza una clave única de entre 16 y 128 caracteres ASCII.")
    check_order_rate(request, user.id)
    return create_order_transaction(body, request, db, user, idempotency_key)


def generate_pickup_code() -> str:
    return "".join(secrets.choice(string.ascii_uppercase + string.digits) for _ in range(6))


def _pickup_collision(error: IntegrityError) -> bool:
    constraint = getattr(getattr(error.orig, "diag", None), "constraint_name", None)
    return constraint == "uq_orders_v3_pickup_code" or "UNIQUE constraint failed: orders.pickup_code" in str(error.orig)


def _reviewed_cart_rows(db, user_id, items, reviewed):
    """All cart writes already use the same per-student lock held by checkout."""
    expected = {row.id: as_utc(row.updatedAt) for row in reviewed}
    by_product = {item.productId: item for item in items}
    rows = db.scalars(select(CartItem).where(CartItem.user_id == user_id, CartItem.id.in_(expected))).all()
    matches = len(expected) == len(reviewed) == len(rows) == len(by_product) and all(
        row.product_id in by_product and row.quantity == by_product[row.product_id].quantity
        and row.notes == by_product[row.product_id].notes.strip() and as_utc(row.updated_at) == expected[row.id]
        for row in rows
    )
    require(matches, 409, 'CART_CHANGED', 'El carrito cambió. Revisa tus pedidos y el carrito antes de confirmar.')
    return rows


def _order_request_hash(body, *, canonical: bool):
    payload = body.model_dump()
    if canonical:
        # Omitted for existing app versions and already saved idempotency records.
        payload.pop("cartRows", None)
        if body.cartRows is not None:
            payload["cartRows"] = sorted(
                [{"id": row.id, "updatedAt": iso(row.updatedAt)} for row in body.cartRows], key=lambda row: row["id"])
        payload["expectedTotal"] = format(body.expectedTotal, ".2f")
        payload["items"] = sorted(
            [{**item, "notes": item.get("notes", "").strip()} for item in payload["items"]],
            key=lambda item: item["productId"],
        )
        payload["contract"] = "v3"
    return hashlib.sha256(json.dumps(payload, sort_keys=True, ensure_ascii=False,
                                    separators=(",", ":"), default=str).encode()).hexdigest()


# Only query shapes are shared. Each execution reads current rows inside the
# request's transaction and acquires the same locks in the same order.
_LOCK_BUYER = select(User.id).where(User.id == bindparam("buyer")).with_for_update(key_share=True)
_LOCK_BUSINESS = (
    select(Business).where(Business.id == bindparam("shop"))
    .options(load_only(Business.id, Business.is_active, Business.is_open, Business.timezone,
                       Business.auto_close_enabled, Business.close_time_local, Business.postponed_close_at,
                       Business.last_auto_close_date))
    .with_for_update(read=True, key_share=True).execution_options(populate_existing=True)
)
_STOCK_FIELDS = ("id", "business_id", "name", "price", "stock", "is_available",
                 "manual_available", "is_deleted", "deleted_at", "version")
_STOCK_FILTER = and_(Product.id.in_(bindparam("products", expanding=True)), Product.business_id == bindparam("shop"))
_LOCK_PRODUCTS = (
    select(Product).where(_STOCK_FILTER)
    .options(load_only(*(getattr(Product, name) for name in _STOCK_FIELDS)))
    .order_by(Product.id).with_for_update().execution_options(populate_existing=True)
)
_NEXT_NUMBER = (
    update(Business).where(Business.id == bindparam("shop")).values(
        next_order_number=Business.next_order_number + 1, version=Business.version + 1,
        updated_at=bindparam("stamp"))
    .returning(Business.next_order_number, Business.version, Business.updated_at)
    .execution_options(synchronize_session=False)
)


def _pg_purchase_locks():
    # Guard the catalog before stock. Consume all the ordered stock locks
    # before touching the counter, so waiting for A never queues product B.
    shop = (select(Business.id, Business.is_active, Business.is_open, Business.timezone,
                   Business.auto_close_enabled, Business.close_time_local, Business.postponed_close_at,
                   Business.last_auto_close_date)
            .where(Business.id == bindparam("shop")).with_for_update(read=True, key_share=True)
            .cte("shop_guard").prefix_with("MATERIALIZED"))
    stock = (select(*(getattr(Product, name) for name in _STOCK_FIELDS))
             .select_from(Product).join(shop, Product.business_id == shop.c.id)
             .where(_STOCK_FILTER, shop.c.is_active, shop.c.is_open)
             .order_by(Product.id).with_for_update(of=Product)
             .cte("locked_stock").prefix_with("MATERIALIZED"))
    counter = (_NEXT_NUMBER.where(select(func.count()).select_from(stock).scalar_subquery() > 0)
               .values(updated_at=func.clock_timestamp()).cte("numbered"))
    # Keep the shop even if no products matched to distinguish a missing
    # shop, a closure and an invalid item. The counter is always rolled back
    # on rejection, including partial matches and late authorization errors.
    return (select(shop, counter, stock)
            .select_from(shop.outerjoin(counter, true()).outerjoin(stock, true())))


_PG_PURCHASE_LOCKS = _pg_purchase_locks()


def _lock_purchase(db, shop, product_ids, batch):
    params = {"shop": shop, "products": product_ids}
    if batch:
        # Read detached projections. The reservation statement owns all
        # writes, so there is no ORM state to flush, expire or write twice.
        rows = db.connection().execute(_PG_PURCHASE_LOCKS, params).all()
        if not rows:
            raise ApiError(404, "NOT_FOUND", "Local no encontrado.")
        split = len(rows[0]) - len(_STOCK_FIELDS)
        business = SimpleNamespace(**dict(zip(rows[0]._fields[:split], rows[0][:split])))
        products = [SimpleNamespace(**dict(zip(_STOCK_FIELDS, row[split:])))
                    for row in rows if row[split] is not None]
    else:
        business = db.scalar(_LOCK_BUSINESS, {"shop": shop})
    require(business is not None and business.is_active, 404, "NOT_FOUND", "Local no encontrado.")
    require(business.is_open, 409, "BUSINESS_CLOSED", "El local no está recibiendo pedidos.")
    if not batch:
        products = db.scalars(_LOCK_PRODUCTS, params).all()
        counter = db.execute(_NEXT_NUMBER, {"shop": shop, "stamp": utcnow()}).one()
        for attribute in ("next_order_number", "version", "updated_at"):
            set_committed_value(business, attribute, getattr(counter, attribute))
    return business, products


def check_order_rate(request: Request, user_id: str) -> None:
    request.app.state.limiter.check("order-create", user_id, 30, 60)


def create_order_transaction(body, request: Request, db: Session, user: User | LockedBuyer,
                             idempotency_key: str, *, canonical: bool = False, serializer=None) -> dict:
    """One reservation/numbering/idempotency transaction for both API contracts."""
    # PostgreSQL text (including values decoded from a JSON recordset) cannot
    # represent NUL. Reject pasted control bytes before hashing or taking locks.
    require("\x00" not in body.businessId and
            all("\x00" not in i.productId and "\x00" not in i.notes for i in body.items) and
            (not canonical or all("\x00" not in r.id for r in body.cartRows or [])),
            422, "INVALID_INPUT", "El pedido contiene caracteres no válidos.")
    payload_hash = _order_request_hash(body, canonical=canonical)
    # sqlite3 legacy mode does not start a transaction on SELECT or SAVEPOINT,
    # and SQLite has no row locks. Serialize before reading inventory or retries.
    if db.get_bind().dialect.name == "sqlite":
        connection = db.connection()
        if not connection.connection.driver_connection.in_transaction:
            connection.exec_driver_sql("BEGIN IMMEDIATE")
    # Serializes retries by the same user even when the idempotency row does not yet exist.
    # PostgreSQL READ COMMITTED sees the first committed result after waiting on this lock.
    if isinstance(user, LockedBuyer):
        # The actor's row is stable under FOR NO KEY UPDATE. Refresh only
        # the volatile authorization and the receipt with a new snapshot.
        row = recheck_locked_buyer(request, db, user, receipt_key=idempotency_key)
        institutional_id = row.institutional_id
        previous = row if row.payload_hash is not None else None
    else:
        db.scalar(_LOCK_BUYER, {"buyer": user.id})
        user, institutional_id, previous = checkout_context(request, db, idempotency_key)
    require(user.is_active and user.role == "user" and user.email_verified and user.approval_status == "approved",
            403, "FORBIDDEN", "La cuenta no está autorizada para comprar.")
    if previous:
        require(hmac.compare_digest(previous.payload_hash, payload_hash), 409, "IDEMPOTENCY_CONFLICT",
                "La clave ya se utilizó con otro pedido.")
        result = previous.response_json
        db.commit()
        return result
    require(len({item.productId for item in body.items}) == len(body.items), 400 if canonical else 422,
            "INVALID_ITEMS" if canonical else "DUPLICATE_PRODUCT",
            "Agrupa las cantidades de cada producto en un solo renglón.")
    # A replay above can succeed after the original purchase consumed its rows.
    # A different purchase from another stale tab must be rejected instead.
    cart_rows = _reviewed_cart_rows(db, user.id, body.items, body.cartRows) if canonical and body.cartRows else []
    # Exclude catalog FOR UPDATE edits without queuing purchases/cancellations
    # on the business while a purchase is still waiting for its products.
    from .v32_services import closing_at, validate_schedule
    batch = canonical and serializer is not None and db.get_bind().dialect.name == 'postgresql'
    product_ids = sorted(item.productId for item in body.items)
    if batch:
        from .checkout_pg import insert_voucher_order, persist_reservation
        # These values depend only on the validated request. Generate them
        # before queuing on shared stock, never holding up the next buyer for
        # random IDs or a pickup code. Nothing is persisted here.
        order_id, code = new_id(), generate_pickup_code()
        line_ids = {pid: new_id() for pid in product_ids}
        write_ids = {"receipt": new_id(), "transition": new_id()}
        event_ids = [new_id() for _ in range(len(product_ids) + 3)]
    # Allocate only after the stock locks, using the current stored value rather
    # than the earlier shared-lock snapshot. UPDATE takes NO KEY UPDATE, which
    # coexists with the other transactions' KEY SHARE catalog guards. Failure
    # anywhere below rolls the number/version back with the whole reservation.
    b, products = _lock_purchase(db, body.businessId, product_ids, batch)
    recheck_locked_buyer(request, db, user)
    by_id = {p.id: p for p in products}
    invalid_ids, unavailable_ids = [], []
    for item in body.items:
        p = by_id.get(item.productId)
        if canonical:
            if p is None or p.is_deleted:
                invalid_ids.append(item.productId)
            elif not effective_availability(p) or (p.stock is not None and p.stock < item.quantity):
                unavailable_ids.append(item.productId)
            continue
        require(p is not None and not p.is_deleted, 422, "INVALID_PRODUCT", "Uno de los productos no pertenece al local.")
        require(p.is_available, 409, "PRODUCT_UNAVAILABLE", "Uno de los productos no está disponible.")
        require(p.stock is None or p.stock >= item.quantity, 409, "INSUFFICIENT_STOCK", "No hay existencias suficientes.")
    if invalid_ids:
        raise ApiError(422, "PRODUCT_NOT_IN_BUSINESS", "Uno de los productos no pertenece al local.",
                       {"productIds": invalid_ids})
    if unavailable_ids:
        raise ApiError(422, "PRODUCT_UNAVAILABLE", "Hay productos no disponibles o sin existencias suficientes.",
                       {"productIds": unavailable_ids})
    total = sum((by_id[item.productId].price * item.quantity for item in body.items), Decimal("0.00"))
    if canonical and total != body.expectedTotal:
        raise ApiError(409, "PRICE_CHANGED", "El precio cambió. Revisa el total antes de confirmar.",
                       {"currentTotal": float(total)})
    # Validate time after acquiring every row lock: contention may cross closing
    # time or shorten the pickup lead time. Rejection must leave no reservations.
    now = utcnow()
    day = now.astimezone(ZoneInfo(b.timezone)).date()
    deadline = closing_at(b, day)
    require(deadline is None or deadline > now or b.last_auto_close_date == day,
            409, "BUSINESS_CLOSED", "Ya pasó la hora de cierre del local.")
    scheduled = validate_schedule(b, body.scheduledPickupTime if canonical else None, now)
    values = dict(business_id=b.id, student_id=user.id, order_number=b.next_order_number - 1,
                  customer_name=user.display_name, customer_institutional_id=institutional_id,
                  total=total, subtotal=total, created_at=now, updated_at=now,
                  version=1, status="pending", payment_method=body.paymentMethod if canonical else "cash",
                  payment_status="pay_at_pickup" if not canonical or body.paymentMethod == "Efectivo" else "unverified",
                  stock_restored=False, scheduled_pickup_time=scheduled)
    if batch:
        # This object is only for serialization. The PG batch owns the INSERT.
        order = SimpleNamespace(
            id=order_id, pickup_code=code, **values,
            cancel_reason=None, cancel_notes=None, cancelled_by=None, verification_method=None,
            accepted_at=None, preparing_at=None, ready_at=None, completed_at=None, cancelled_at=None,
        )
        if order.payment_method == "ValeComida":
            for attempt in range(8):
                if attempt:
                    order.pickup_code = generate_pickup_code()
                if insert_voucher_order(db, order, values):
                    break
            else:
                raise ApiError(503, "CODE_GENERATION_UNAVAILABLE", "No fue posible crear el pedido. Intenta nuevamente.")
    elif canonical:
        # A savepoint confines a rare code collision without consuming inventory,
        # the per-local number, or the idempotency key in the outer transaction.
        for _ in range(8):
            order = Order(id=new_id(), pickup_code=generate_pickup_code(), items=[], **values)
            try:
                with db.begin_nested():
                    db.add(order)
                    db.flush()
                break
            except IntegrityError as error:
                if not _pickup_collision(error):
                    raise
        else:
            raise ApiError(503, "CODE_GENERATION_UNAVAILABLE", "No fue posible crear el pedido. Intenta nuevamente.")
    else:
        order = Order(id=new_id(), pickup_code=f"{secrets.randbelow(100_000_000):08d}", items=[], **values)
        db.add(order)
    if canonical and body.paymentMethod == "ValeComida":
        from .v32_services import reserve_voucher
        reserve_voucher(db, order, now)
        if batch:
            db.flush()  # Make the reserved voucher visible to the DTO query.
    # totalOrders is part of the public Business DTO. Its count changes only
    # for a committed new order; the atomic counter UPDATE bumped its version.
    events = [(f"business:{b.id}", "business.updated", {
        "id": b.id, "version": b.version, "updatedAt": iso(b.updated_at),
    })]
    lines, changed = [], []
    line = SimpleNamespace if batch else OrderItem
    for item in body.items:
        p = by_id[item.productId]
        reserved = item.quantity if p.stock is not None else 0
        lines.append(line(id=line_ids[p.id] if batch else new_id(), order_id=order.id,
                          product_id=p.id, name=p.name, quantity=item.quantity,
                          price=p.price, notes=item.notes.strip(), reserved_quantity=reserved))
        if reserved:
            p.stock -= reserved
            p.is_available = effective_availability(p)
            _touch(p)
            changed.append(p)
            events.append(_product_update(p))
    events.extend(_order_notifications(order, created=True))
    if batch:
        # PG inserts the lines and updates stock together. Avoid ORM cascades
        # and early stock updates during DTO construction (including vouchers).
        order.items = lines
        # A conflict did not consume any rows. Retry only the code and its
        # receipt, never the stock calculation, events or number allocation.
        with db.no_autoflush:
            for attempt in range(8):
                if attempt:
                    order.pickup_code = generate_pickup_code()
                result = serializer(order, db, user)
                if persist_reservation(db, order, changed, events, idempotency_key, payload_hash,
                                       result, values, cart_rows, write_ids, event_ids):
                    break
            else:
                raise ApiError(503, "CODE_GENERATION_UNAVAILABLE", "No fue posible crear el pedido. Intenta nuevamente.")
    else:
        order.items.extend(lines)
        for event in events:
            emit_event(db, *event)
        if not canonical:
            # Persist the legacy order before adding records that reference it.
            db.flush()
        result = serializer(order, db, user) if serializer else order_dict(order, db, include_pickup=True)
        db.add(IdempotencyRecord(user_id=user.id, key=idempotency_key, payload_hash=payload_hash,
                                 order_id=order.id, response_json=result))
        db.add(OrderTransition(order_id=order.id, actor_id=user.id, from_status=None, to_status="pending", version=1,
                               action="created", actor_role="ALUMNO"))
        for row in cart_rows:
            db.delete(row)
        db.flush()
    # Persist the complete reservation and idempotency response before replying.
    # Deferring COMMIT to dependency cleanup kept the hot product/business locks
    # across two thread-pool handoffs under sustained traffic.
    db.commit()
    return result


@router.get("/student/orders")
def student_orders(db: DB, user: Student, page: PAGE = 1, limit: LIMIT = 20):
    stmt = select(Order).where(Order.student_id == user.id).order_by(Order.created_at.desc(), Order.id)
    return page_result(db, stmt, lambda o: order_dict(o, db, include_pickup=True), page, limit)


@router.get("/student/orders/{id}")
def get_student_order(id: str, db: DB, user: Student):
    return order_dict(_order(db, user, id, student=True), db, include_pickup=True)


@router.post("/student/orders/{id}/cancel")
def cancel_student_order(id: str, request: Request, db: DB, user: Student, body: dict = Body(...)):
    return transition(db, user, id, "cancel", body, request, student=True)
