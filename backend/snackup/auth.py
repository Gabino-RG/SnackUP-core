"""Password hashing, short lived access JWTs and current database authorization."""
import hashlib
from datetime import timezone
from typing import NamedTuple

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from fastapi import Depends, Request, Security
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import bindparam, select, update
from sqlalchemy.orm import Session

from .db import get_db, utcnow
from .errors import ApiError
from .identity_models import AcademicRecord, RefreshSession, User
from .operation_models import Business, IdempotencyRecord

PASSWORDS = PasswordHasher(time_cost=2, memory_cost=19456, parallelism=1)
# An actual Argon2 operation also runs for missing accounts. This is not a login.
_DUMMY_HASH = PASSWORDS.hash("non-account-timing-equalizer")
JWT_ISSUER = "snackup-backend"
JWT_AUDIENCE = "snackup-api"
REFRESH_COOKIE = "snackup_refresh"
BEARER = HTTPBearer(auto_error=False, scheme_name="BearerAuth", bearerFormat="JWT")


def as_utc(value):
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def hash_password(password: str) -> str:
    if not isinstance(password, str) or not 12 <= len(password) <= 128:
        raise ApiError(422, "INVALID_PASSWORD", "La contraseña debe tener entre 12 y 128 caracteres.")
    return PASSWORDS.hash(password)


def password_matches(password: str, encoded: str | None) -> bool:
    if not isinstance(password, str) or len(password) > 128:
        return False
    try:
        return PASSWORDS.verify(encoded or _DUMMY_HASH, password) and encoded is not None
    except (VerificationError, InvalidHashError):
        return False


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def ensure_account_state(user, record, business_active=True):
    if user.approval_status == "pending":
        raise ApiError(403, "ACCESS_PENDING", "La solicitud está pendiente de autorización.")
    if user.approval_status == "rejected":
        raise ApiError(403, "ACCESS_REJECTED", "La solicitud no fue autorizada.")
    if not user.is_active or user.role not in ("admin", "business", "user"):
        raise ApiError(403, "ACCESS_REVOKED", "El acceso está suspendido.")
    if not user.email_verified:
        raise ApiError(403, "EMAIL_NOT_VERIFIED", "Confirma tu correo antes de iniciar sesión.")
    if user.role == "business" and not business_active:
        raise ApiError(403, "ACCESS_REVOKED", "El local asignado no está activo.")
    if record is not None and not record.is_active:
        raise ApiError(403, "ACCESS_REVOKED", "El padrón institucional no autoriza el acceso.")
    if user.role == "user" and (record is None or record.kind != "student"):
        raise ApiError(403, "ACCESS_REVOKED", "El padrón institucional no autoriza el acceso.")


def ensure_account(user: User, db: Session) -> None:
    record = db.scalar(select(AcademicRecord).where(AcademicRecord.email == user.email)
                       .execution_options(populate_existing=True))
    active = True
    if user.role == "business":
        active = bool(db.scalar(select(Business.id).where(Business.id == user.business_id,
                                                          Business.is_active.is_(True))))
    ensure_account_state(user, record, active)


def decode_access_token(token, settings):
    try:
        claims = jwt.decode(token, settings.secret_key, algorithms=["HS256"],
                            issuer=JWT_ISSUER, audience=JWT_AUDIENCE,
                            options={"require": ["exp", "iat", "sub", "sid", "ver", "iss", "aud"]})
    except jwt.ExpiredSignatureError:
        raise ApiError(401, "TOKEN_EXPIRED", "La sesión requiere renovación.") from None
    except jwt.InvalidTokenError:
        raise ApiError(401, "UNAUTHENTICATED", "La sesión no es válida.") from None
    if not isinstance(claims.get("sid"), str) or not isinstance(claims.get("sub"), str):
        raise ApiError(401, "UNAUTHENTICATED", "La sesión no es válida.")
    return claims


class _RosterStatus(NamedTuple):
    kind: str
    is_active: bool


def verify_access_tokens(tokens, db, settings):
    """Fresh authorization rows for a Socket.IO batch, never cached ORM objects."""
    claims, result = {}, {}
    for token in dict.fromkeys(tokens):
        try:
            claims[token] = decode_access_token(token, settings)
        except ApiError:
            result[token] = None
    if not claims:
        return result
    # A product change can reach hundreds of students. Materializing three
    # complete entities per recipient also fetched password/token hashes and
    # profile data that must never be needed for notification routing.
    rows = db.execute(select(
            RefreshSession.id.label('session_id'), RefreshSession.expires_at,
            RefreshSession.auth_version.label('session_version'), User.id, User.role, User.business_id,
            User.auth_version, User.approval_status, User.is_active, User.email_verified,
            AcademicRecord.kind, AcademicRecord.is_active.label('roster_active'),
            Business.is_active.label('business_active'))
        .join(User, User.id == RefreshSession.user_id)
        .outerjoin(AcademicRecord, AcademicRecord.email == User.email)
        .outerjoin(Business, Business.id == User.business_id)
        .where(RefreshSession.id.in_({c['sid'] for c in claims.values()}), RefreshSession.revoked_at.is_(None)))
    by_session = {row.session_id: row for row in rows}
    now = utcnow()
    for token, c in claims.items():
        row = by_session.get(c['sid'])
        result[token] = None
        if (row is None or row.id != c['sub'] or as_utc(row.expires_at) <= now
                or c['ver'] != row.auth_version or row.session_version != row.auth_version):
            continue
        record = _RosterStatus(row.kind, row.roster_active) if row.kind is not None else None
        try:
            ensure_account_state(row, record, row.business_active)
            result[token] = row
        except ApiError:
            pass
    return result


# Reuse the query structure only. Each verification reads the current session,
# roster and business in a fresh statement, even after waiting on a write lock.
# Only User must be an attached ORM entity for the handlers that follow.
_ACCESS_QUERY = (
    select(User, RefreshSession.expires_at, RefreshSession.auth_version.label('session_version'),
           AcademicRecord.kind, AcademicRecord.is_active.label('roster_active'),
           Business.is_active.label('business_active'))
    .select_from(User)
    .join(RefreshSession, User.id == RefreshSession.user_id)
    .outerjoin(AcademicRecord, AcademicRecord.email == User.email)
    .outerjoin(Business, Business.id == User.business_id)
    .where(RefreshSession.id == bindparam('session_id'), User.id == bindparam('subject_id'),
           RefreshSession.revoked_at.is_(None))
    .execution_options(populate_existing=True)
)


_CHECKOUT_QUERY = (
    _ACCESS_QUERY.add_columns(AcademicRecord.institutional_id, IdempotencyRecord)
    .outerjoin(IdempotencyRecord, (IdempotencyRecord.user_id == User.id)
               & (IdempotencyRecord.key == bindparam('checkout_key')))
)


class _CheckoutAccess(NamedTuple):
    """Verified immutable token fields, scoped to a single transaction."""
    sub: str
    sid: str
    version: int
    valid_from: int
    expires: int


class LockedBuyer(NamedTuple):
    id: str
    email: str
    role: str
    display_name: str
    auth_version: int
    approval_status: str
    email_verified: bool
    is_active: bool
    access: _CheckoutAccess


# Only the buyer is locked, never the session, roster, or optional business.
# READ COMMITTED requires a separate statement after this lock to see a
# concurrent logout or the receipt committed by an earlier identical request.
_BUYER_COLUMNS = tuple(getattr(User, name) for name in LockedBuyer._fields if name != "access")
_LOCK_CHECKOUT_ACTOR = _ACCESS_QUERY.with_only_columns(
    *_BUYER_COLUMNS,
    RefreshSession.expires_at, RefreshSession.auth_version,
    AcademicRecord.kind, AcademicRecord.is_active, Business.is_active,
).with_for_update(of=User, key_share=True)

_LOCKED_BUYER_ACCESS = (
    select(RefreshSession.expires_at, RefreshSession.auth_version,
           AcademicRecord.kind, AcademicRecord.is_active)
    .select_from(RefreshSession)
    .outerjoin(AcademicRecord, AcademicRecord.email == bindparam("buyer_email"))
    .where(RefreshSession.id == bindparam("session_id"), RefreshSession.user_id == bindparam("subject_id"),
           RefreshSession.revoked_at.is_(None))
)

_LOCKED_BUYER_RECEIPT = (
    _LOCKED_BUYER_ACCESS.add_columns(
        AcademicRecord.institutional_id, IdempotencyRecord.payload_hash, IdempotencyRecord.response_json)
    .outerjoin(IdempotencyRecord, (IdempotencyRecord.user_id == RefreshSession.user_id)
               & (IdempotencyRecord.key == bindparam("checkout_key")))
)


def _validated_user(row, claims) -> User:
    if row is None:
        raise ApiError(401, "UNAUTHENTICATED", "La sesión fue revocada.")
    user, expires_at, session_version, kind, roster_active, active = row[:6]
    return _authorize_session(user, claims.get("ver"), expires_at, session_version, kind, roster_active, active)


def _authorize_session(user, token_version, expires_at, session_version, kind, roster_active, active):
    now = utcnow()
    if isinstance(user, LockedBuyer):
        # The original signature, subject and auth_version were checked by
        # checkout_actor. Time, refresh-session and roster can still change.
        timestamp = now.timestamp()
        if timestamp >= user.access.expires:
            raise ApiError(401, "TOKEN_EXPIRED", "La sesión requiere renovación.")
        if timestamp < user.access.valid_from:
            raise ApiError(401, "UNAUTHENTICATED", "La sesión no es válida.")
    if (as_utc(expires_at) <= now or
            token_version != user.auth_version or session_version != user.auth_version):
        raise ApiError(401, "UNAUTHENTICATED", "La sesión fue revocada.")
    record = _RosterStatus(kind, roster_active) if kind is not None else None
    ensure_account_state(user, record, active)
    return user


def recheck_locked_buyer(request: Request, db: Session, buyer: User | LockedBuyer, *, receipt_key: str | None = None):
    """Re-read the volatile session and roster after waiting for stock.

    The buyer was read under a lock in checkout_actor or checkout_context. Concurrent
    account edits cannot change this row until commit, but logout can still
    revoke the session while the checkout waits.
    """
    from .portal_scope import require_portal_role
    if isinstance(buyer, LockedBuyer):
        subject, sid, version = buyer.access.sub, buyer.access.sid, buyer.access.version
    else:
        claims = decode_access_token(_request_token(request), request.app.state.settings)
        subject, sid, version = claims["sub"], claims["sid"], claims["ver"]
    if subject != buyer.id or buyer.role != "user":
        raise ApiError(401, "UNAUTHENTICATED", "La sesión fue revocada.")
    params = {"session_id": sid, "subject_id": buyer.id, "buyer_email": buyer.email}
    query = _LOCKED_BUYER_ACCESS
    if receipt_key is not None:
        params["checkout_key"] = receipt_key
        query = _LOCKED_BUYER_RECEIPT
    row = db.connection().execute(query, params).first()
    if row is None:
        raise ApiError(401, "UNAUTHENTICATED", "La sesión fue revocada.")
    _authorize_session(buyer, version, *row[:4], active=None)
    require_portal_role(request, buyer.role)
    return row


def verify_access_token(token: str, db: Session, settings) -> User:
    claims = decode_access_token(token, settings)
    row = db.execute(_ACCESS_QUERY, {'session_id': claims['sid'], 'subject_id': claims['sub']}).first()
    return _validated_user(row, claims)


def _request_token(request: Request) -> str:
    authorization = request.headers.get("authorization", "")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise ApiError(401, "UNAUTHENTICATED", "Inicia sesión para continuar.")
    return token


def checkout_actor(request: Request, db: Session) -> User | LockedBuyer:
    if db.get_bind().dialect.name != "postgresql":
        return require_student(current_user(request, db))
    from .portal_scope import require_portal_role
    claims = decode_access_token(_request_token(request), request.app.state.settings)
    row = db.connection().execute(_LOCK_CHECKOUT_ACTOR, {
        "session_id": claims["sid"], "subject_id": claims["sub"],
    }).first()
    if row is None:
        raise ApiError(401, "UNAUTHENTICATED", "La sesión fue revocada.")
    size = len(_BUYER_COLUMNS)
    access = _CheckoutAccess(claims["sub"], claims["sid"], claims["ver"],
                             max(int(claims["iat"]), int(claims.get("nbf", 0))), int(claims["exp"]))
    actor = LockedBuyer(*row[:size], access)
    _authorize_session(actor, access.version, *row[size:])
    require_portal_role(request, actor.role)
    return require_student(actor)


def checkout_context(request: Request, db: Session, key: str) -> tuple[User, str | None, IdempotencyRecord | None]:
    """Read fresh authorization, attribution and retry state after locking the buyer."""
    from .portal_scope import require_portal_role
    claims = decode_access_token(_request_token(request), request.app.state.settings)
    row = db.execute(_CHECKOUT_QUERY, {
        'session_id': claims['sid'], 'subject_id': claims['sub'], 'checkout_key': key,
    }).first()
    user = _validated_user(row, claims)
    require_portal_role(request, user.role)
    student_id = row.institutional_id if row.kind == "student" and row.roster_active else None
    return user, student_id, row.IdempotencyRecord


def current_user(request: Request, db: Session = Depends(get_db, scope="function"),
                 credentials: HTTPAuthorizationCredentials | None = Security(BEARER)) -> User:
    user = verify_access_token(_request_token(request), db, request.app.state.settings)
    from .portal_scope import require_portal_role
    require_portal_role(request, user.role)
    return user


def request_user(request: Request, db: Session = Depends(get_db, scope="function"),
                 credentials: HTTPAuthorizationCredentials | None = Security(BEARER)) -> User:
    """The dependency returns its connection before FastAPI schedules the handler.

    Objects stay attached (expire_on_commit=False). Write handlers still call
    current_user after their locks; that function never ends their transaction.
    """
    user = current_user(request, db, credentials)
    db.commit()
    return user


def login_user(db: Session, request: Request, email: str, password: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    snapshot = (user.id, user.password_hash, user.auth_version) if user else None
    db.commit()  # No connection or row lock during Argon2, including its queue.
    def verify():
        matched = password_matches(password, snapshot[1] if snapshot else None)
        replacement = (hash_password(password) if matched and PASSWORDS.check_needs_rehash(snapshot[1]) else None)
        return matched, replacement
    # Fixed hash threads also bound allocator arenas: a semaphore on FastAPI's
    # rotating worker threads allowed each thread to retain an Argon2 buffer.
    matched, replacement = request.app.state.password_executor.submit(verify).result()
    if not matched:
        raise ApiError(401, "INVALID_CREDENTIALS", "Correo o contraseña incorrectos.")
    user = db.scalar(select(User).where(User.id == snapshot[0]).with_for_update(key_share=True)
                     .execution_options(populate_existing=True))
    if user is None or (user.password_hash, user.auth_version) != snapshot[1:]:
        raise ApiError(401, "INVALID_CREDENTIALS", "Correo o contraseña incorrectos.")
    # Read related authorization AFTER a possible row-lock wait. Joining it
    # into the locking SELECT could retain a pre-wait PostgreSQL snapshot.
    ensure_account(user, db)
    from .portal_scope import require_portal_role
    require_portal_role(request, user.role)
    if replacement:
        user.password_hash = replacement
    return user


def require_admin(user: User = Depends(request_user)) -> User:
    if user.role != "admin":
        raise ApiError(403, "FORBIDDEN", "Se requiere acceso administrativo.")
    return user


def require_master(user: User = Depends(require_admin)) -> User:
    if not user.is_master:
        raise ApiError(403, "MASTER_REQUIRED", "Solo la cuenta maestra administra accesos.")
    return user


def require_business(user: User = Depends(request_user)) -> User:
    if user.role != "business" or not user.business_id:
        raise ApiError(403, "FORBIDDEN", "Se requiere la cuenta del local.")
    return user


def require_student(user: User = Depends(request_user)) -> User:
    if user.role != "user":
        raise ApiError(403, "FORBIDDEN", "Se requiere una cuenta de estudiante.")
    return user


def revoke_user_sessions(db: Session, user: User) -> None:
    user.auth_version = (user.auth_version or 1) + 1
    db.execute(update(RefreshSession).where(RefreshSession.user_id == user.id,
                                          RefreshSession.revoked_at.is_(None)).values(revoked_at=utcnow()))


def require_origin(request: Request) -> None:
    from .portal_scope import expected_origin
    if request.headers.get("origin") != expected_origin(request):
        raise ApiError(403, "ORIGIN_NOT_ALLOWED", "El origen de la solicitud no está permitido.")
