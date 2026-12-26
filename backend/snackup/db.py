from datetime import datetime, timezone
from pathlib import Path
import logging
from uuid import uuid4

from fastapi import Request
from sqlalchemy import DateTime, Integer, JSON, String, Text, create_engine, event
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, sessionmaker


def utcnow():
    return datetime.now(timezone.utc)


def new_id():
    return uuid4().hex


class Base(DeclarativeBase):
    pass


class OutboxEvent(Base):
    __tablename__ = 'outbox_events'
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    event_id: Mapped[str] = mapped_column(String(32), default=new_id, unique=True)
    topic: Mapped[str] = mapped_column(Text, index=True)
    event_type: Mapped[str] = mapped_column(String(80))
    data: Mapped[dict] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), index=True)
    publish_attempts: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    last_error: Mapped[str | None] = mapped_column(String(80), nullable=True)
    next_attempt_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True, index=True)


def emit_event(db, topic, event_type, data):
    db.add(OutboxEvent(topic=topic, event_type=event_type, data=data))


class Database:
    def __init__(self, settings):
        # SQL bind values can include private order receipts and session data.
        kwargs = {'pool_pre_ping': True, 'hide_parameters': True}
        if settings.database_url.startswith('sqlite'):
            kwargs['connect_args'] = {'check_same_thread': False, 'timeout': 15}
            if settings.database_url == 'sqlite://':
                from sqlalchemy.pool import StaticPool
                kwargs['poolclass'] = StaticPool
            elif settings.database_url.startswith('sqlite:///'):
                Path(settings.database_url.removeprefix('sqlite:///')).parent.mkdir(parents=True, exist_ok=True)
        else:
            # Reuse warm PostgreSQL connections (and their prepared statements)
            # after a menu burst. Pre-ping still checks idle connections.
            kwargs.update(pool_size=settings.pool_size, max_overflow=settings.max_overflow,
                          pool_timeout=settings.pool_timeout_seconds, pool_use_lifo=True)
        self.engine = create_engine(settings.database_url, **kwargs)
        if self.engine.dialect.name == 'sqlite':
            @event.listens_for(self.engine, 'connect')
            def configure_sqlite(connection, _):
                cursor = connection.cursor()
                cursor.execute('PRAGMA foreign_keys=ON')
                cursor.execute('PRAGMA busy_timeout=15000')
                cursor.close()
        self.sessions = sessionmaker(self.engine, expire_on_commit=False, autoflush=True)

    def dispose(self):
        self.engine.dispose()


def get_db(request: Request):
    with request.app.state.db.sessions() as session:
        try:
            yield session
            session.commit()
        except BaseException:
            session.rollback()
            # A media upload is staged until its metadata transaction commits.
            for path in session.info.get('created_media_files', ()):
                try:
                    Path(path).unlink(missing_ok=True)
                except OSError:
                    logging.getLogger('snackup.media').warning('Rolled back media cleanup required')
            raise
        else:
            # Never remove a file while the deletion could still roll back.
            for path in session.info.get('deleted_media_files', ()):
                try:
                    Path(path).unlink(missing_ok=True)
                except OSError:
                    logging.getLogger('snackup.media').warning('Deferred media cleanup required')
