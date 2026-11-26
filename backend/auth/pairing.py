"""Device pairing codes.

Flow (``docs/production/03-API-CONTRACTS.md``): an authenticated user requests a
short code, then a new device exchanges it for a device token. Properties:

- 6 digits, 5-minute TTL, single use.
- Only a peppered hash is stored, so a database leak does not reveal codes.
- Wrong guesses are limited by the API rate limiter (per IP and per account); the
  code space is 10^6 with a 5-minute TTL.
- The code carries the tenant and role it was issued for; the device cannot choose
  either.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets
from dataclasses import dataclass, replace
from datetime import datetime, timedelta, timezone
from typing import Callable, Protocol

from backend.core.errors import AppError

CODE_LENGTH = 6
DEFAULT_TTL_SECONDS = 300


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(value: datetime) -> datetime:
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


@dataclass(frozen=True)
class PairingRecord:
    code_hash: str
    tenant_id: str
    user_id: str
    role: str
    created_at: datetime
    expires_at: datetime
    consumed_at: datetime | None = None

    @property
    def is_consumed(self) -> bool:
        return self.consumed_at is not None


@dataclass(frozen=True)
class IssuedCode:
    code: str
    expires_at: datetime


class PairingStore(Protocol):
    def add(self, record: PairingRecord) -> None: ...

    def get(self, code_hash: str) -> PairingRecord | None: ...


    def consume(self, code_hash: str, now: datetime) -> tuple[PairingRecord | None, bool]: ...


def pairing_invalid() -> AppError:
    return AppError("pairing_invalid", "That code is not valid. Ask for a new one.", 401)


def pairing_expired() -> AppError:
    return AppError("pairing_expired", "That code expired. Ask for a new one.", 401)




class PairingService:
    def __init__(
        self,
        *,
        pepper: str,
        store: PairingStore,
        ttl_seconds: int = DEFAULT_TTL_SECONDS,
        clock: Callable[[], datetime] = _utcnow,
    ) -> None:
        if not pepper:
            raise ValueError("Pairing pepper is required.")
        if ttl_seconds <= 0:
            raise ValueError("Pairing TTL must be positive.")
        self._pepper = pepper.encode("utf-8")
        self._store = store
        self._ttl = timedelta(seconds=ttl_seconds)
        self._clock = clock

    def issue(self, *, tenant_id: str, user_id: str, role: str = "member") -> IssuedCode:
        if not tenant_id or not user_id:
            raise ValueError("tenant_id and user_id are required")
        now = _as_utc(self._clock())
        code = f"{secrets.randbelow(10 ** CODE_LENGTH):0{CODE_LENGTH}d}"
        record = PairingRecord(
            code_hash=self._hash(code),
            tenant_id=tenant_id,
            user_id=user_id,
            role=role,
            created_at=now,
            expires_at=now + self._ttl,
        )
        self._store.add(record)
        return IssuedCode(code=code, expires_at=record.expires_at)

    def redeem(self, code: str) -> PairingRecord:
        if not isinstance(code, str) or len(code) != CODE_LENGTH or not code.isdigit():
            raise pairing_invalid()

        now = _as_utc(self._clock())
        code_hash = self._hash(code)
        record = self._store.get(code_hash)
        if record is None or record.is_consumed:
            raise pairing_invalid()
        if _as_utc(record.expires_at) <= now:
            raise pairing_expired()

        consumed, consumed_now = self._store.consume(code_hash, now)
        if consumed is None or not consumed_now:
            raise pairing_invalid()
        return consumed

    def _hash(self, code: str) -> str:
        return hmac.new(self._pepper, code.encode("utf-8"), hashlib.sha256).hexdigest()


class MemoryPairingStore:
    """Process-local store for tests and local development only."""

    def __init__(self) -> None:
        self._records: dict[str, PairingRecord] = {}

    def add(self, record: PairingRecord) -> None:
        self._records[record.code_hash] = record

    def get(self, code_hash: str) -> PairingRecord | None:
        return self._records.get(code_hash)


    def consume(self, code_hash: str, now: datetime) -> tuple[PairingRecord | None, bool]:
        record = self._records.get(code_hash)
        if record is None:
            return None, False
        if record.consumed_at is not None:
            return record, False
        updated = replace(record, consumed_at=now)
        self._records[code_hash] = updated
        return updated, True


__all__ = [
    "CODE_LENGTH",
    "DEFAULT_TTL_SECONDS",
    "IssuedCode",

    "MemoryPairingStore",
    "PairingRecord",
    "PairingService",
    "PairingStore",
]


