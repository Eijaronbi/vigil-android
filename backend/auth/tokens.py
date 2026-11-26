"""Access and refresh tokens.

Design (``docs/production/08-SECURITY-PRIVACY-COMPLIANCE.md`` §4):

- Access token: short-lived JWT (15 min) with user, tenant, role and device claims.
- Refresh token: opaque 256-bit value, stored only as a SHA-256 hash.
- Rotation: every use consumes the old token and issues a new one in the same family.
- Reuse detection: presenting a consumed token revokes the whole family.

The store is a protocol so the SQL implementation can live in the ``tenancy`` or
``auth`` data layer. ``consume`` MUST be atomic (a single transaction / row lock);
that is what makes rotation safe under concurrency.
"""

from __future__ import annotations

import hashlib
import secrets
from dataclasses import dataclass, replace
from datetime import datetime, timedelta, timezone
from typing import Callable, Protocol

import jwt

from backend.core.errors import (
    invalid_token,
    tenant_forbidden,
    token_expired,
    token_reuse,
)
from backend.core.ids import uuid7_str

ALLOWED_ROLES = frozenset({"owner", "admin", "member", "viewer"})
DEVICE_SCOPES = frozenset({"voice", "feed", "agent"})


@dataclass(frozen=True)
class Principal:
    user_id: str
    tenant_id: str
    role: str
    device_id: str | None = None
    jti: str | None = None


@dataclass(frozen=True)
class TokenPair:
    access_token: str
    refresh_token: str
    access_expires_at: datetime
    refresh_expires_at: datetime
    family_id: str
    token_type: str = "Bearer"


@dataclass(frozen=True)
class RefreshRecord:
    token_hash: str
    family_id: str
    user_id: str
    tenant_id: str
    role: str
    created_at: datetime
    expires_at: datetime
    device_id: str | None = None
    used_at: datetime | None = None
    revoked_at: datetime | None = None

    @property
    def is_revoked(self) -> bool:
        return self.revoked_at is not None


class RefreshStore(Protocol):
    def add(self, record: RefreshRecord) -> None: ...

    def get(self, token_hash: str) -> RefreshRecord | None: ...

    def consume(self, token_hash: str, now: datetime) -> tuple[RefreshRecord | None, bool]:
        """Atomically mark a token used.

        Returns ``(record, consumed_now)``. ``record`` is ``None`` when unknown.
        ``consumed_now`` is ``True`` only when this call performed the transition.
        A previously consumed token returns ``(record, False)`` so the caller can
        revoke the family.
        """
        ...

    def revoke_family(self, family_id: str, now: datetime) -> None: ...


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _hash_token(raw: str) -> str:
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _as_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


class TokenService:
    def __init__(
        self,
        *,
        secret: str,
        issuer: str = "vigil-api",
        access_ttl_seconds: int = 900,
        refresh_ttl_seconds: int = 2_592_000,
        store: RefreshStore,
        clock: Callable[[], datetime] = _utcnow,
        algorithm: str = "HS256",
    ) -> None:
        if not secret or len(secret.encode("utf-8")) < 32:
            raise ValueError("Token secret must be at least 32 bytes.")
        if access_ttl_seconds <= 0 or refresh_ttl_seconds <= 0:
            raise ValueError("Token TTLs must be positive.")
        self._secret = secret
        self._issuer = issuer
        self._access_ttl = timedelta(seconds=access_ttl_seconds)
        self._refresh_ttl = timedelta(seconds=refresh_ttl_seconds)
        self._store = store
        self._clock = clock
        self._algorithm = algorithm

    def issue(
        self,
        *,
        user_id: str,
        tenant_id: str,
        role: str,
        device_id: str | None = None,
    ) -> TokenPair:
        self._validate_identity(user_id, tenant_id, role)
        now = _as_utc(self._clock())
        family_id = uuid7_str()
        access, access_exp = self._mint_access(
            user_id=user_id,
            tenant_id=tenant_id,
            role=role,
            device_id=device_id,
            now=now,
        )
        raw_refresh, record = self._mint_refresh(
            user_id=user_id,
            tenant_id=tenant_id,
            role=role,
            device_id=device_id,
            family_id=family_id,
            now=now,
        )
        self._store.add(record)
        return TokenPair(
            access_token=access,
            refresh_token=raw_refresh,
            access_expires_at=access_exp,
            refresh_expires_at=record.expires_at,
            family_id=family_id,
        )

    def rotate(self, refresh_token: str) -> TokenPair:
        if not refresh_token:
            raise invalid_token()
        now = _as_utc(self._clock())
        token_hash = _hash_token(refresh_token)
        record, consumed_now = self._store.consume(token_hash, now)

        if record is None:
            raise invalid_token()
        if record.is_revoked:
            raise invalid_token()
        if record.used_at is not None and not consumed_now:
            self._store.revoke_family(record.family_id, now)
            raise token_reuse()
        if _as_utc(record.expires_at) <= now:
            raise token_expired()

        access, access_exp = self._mint_access(
            user_id=record.user_id,
            tenant_id=record.tenant_id,
            role=record.role,
            device_id=record.device_id,
            now=now,
        )
        raw_refresh, new_record = self._mint_refresh(
            user_id=record.user_id,
            tenant_id=record.tenant_id,
            role=record.role,
            device_id=record.device_id,
            family_id=record.family_id,
            now=now,
        )
        self._store.add(new_record)
        return TokenPair(
            access_token=access,
            refresh_token=raw_refresh,
            access_expires_at=access_exp,
            refresh_expires_at=new_record.expires_at,
            family_id=record.family_id,
        )

    def revoke(self, refresh_token: str) -> None:
        if not refresh_token:
            return
        now = _as_utc(self._clock())
        record = self._store.get(_hash_token(refresh_token))
        if record is not None:
            self._store.revoke_family(record.family_id, now)

    def decode_access(
        self,
        access_token: str,
        *,
        expected_tenant: str | None = None,
    ) -> Principal:
        if not access_token:
            raise invalid_token()
        try:
            payload = jwt.decode(
                access_token,
                self._secret,
                algorithms=[self._algorithm],
                issuer=self._issuer,
                options={
                    "require": ["exp", "iat", "sub", "tid", "typ", "iss"],
                    # Expiry is checked below against the injected clock so tests and
                    # workers share one time source.
                    "verify_exp": False,
                    "verify_iat": False,
                },
            )
        except jwt.InvalidTokenError as exc:
            raise invalid_token() from exc

        now = _as_utc(self._clock())
        exp = payload.get("exp")
        iat = payload.get("iat")
        if not isinstance(exp, int) or not isinstance(iat, int):
            raise invalid_token()
        if now.timestamp() >= exp:
            raise token_expired()
        if iat > now.timestamp() + 60:
            raise invalid_token()

        if payload.get("typ") != "access":
            raise invalid_token()

        user_id = payload.get("sub")
        tenant_id = payload.get("tid")
        role = payload.get("role")
        if not isinstance(user_id, str) or not isinstance(tenant_id, str):
            raise invalid_token()
        if role not in ALLOWED_ROLES:
            raise invalid_token()
        if expected_tenant is not None and tenant_id != expected_tenant:
            raise tenant_forbidden()

        return Principal(
            user_id=user_id,
            tenant_id=tenant_id,
            role=role,
            device_id=payload.get("dev"),
            jti=payload.get("jti"),
        )

    def _mint_access(
        self,
        *,
        user_id: str,
        tenant_id: str,
        role: str,
        device_id: str | None,
        now: datetime,
    ) -> tuple[str, datetime]:
        expires_at = now + self._access_ttl
        payload = {
            "sub": user_id,
            "tid": tenant_id,
            "role": role,
            "typ": "access",
            "iss": self._issuer,
            "iat": int(now.timestamp()),
            "exp": int(expires_at.timestamp()),
            "jti": uuid7_str(),
        }
        if device_id:
            payload["dev"] = device_id
        token = jwt.encode(payload, self._secret, algorithm=self._algorithm)
        return token, expires_at

    def _mint_refresh(
        self,
        *,
        user_id: str,
        tenant_id: str,
        role: str,
        device_id: str | None,
        family_id: str,
        now: datetime,
    ) -> tuple[str, RefreshRecord]:
        raw = secrets.token_urlsafe(32)
        record = RefreshRecord(
            token_hash=_hash_token(raw),
            family_id=family_id,
            user_id=user_id,
            tenant_id=tenant_id,
            role=role,
            device_id=device_id,
            created_at=now,
            expires_at=now + self._refresh_ttl,
        )
        return raw, record

    @staticmethod
    def _validate_identity(user_id: str, tenant_id: str, role: str) -> None:
        if not user_id or not tenant_id:
            raise invalid_token("Missing user or workspace.")
        if role not in ALLOWED_ROLES:
            raise invalid_token("Unknown role.")


class MemoryRefreshStore:
    """Process-local store for tests and single-process development only."""

    def __init__(self) -> None:
        self._records: dict[str, RefreshRecord] = {}

    def add(self, record: RefreshRecord) -> None:
        self._records[record.token_hash] = record

    def get(self, token_hash: str) -> RefreshRecord | None:
        return self._records.get(token_hash)

    def consume(self, token_hash: str, now: datetime) -> tuple[RefreshRecord | None, bool]:
        record = self._records.get(token_hash)
        if record is None:
            return None, False
        if record.used_at is not None or record.is_revoked:
            return record, False
        updated = replace(record, used_at=now)
        self._records[token_hash] = updated
        return updated, True

    def revoke_family(self, family_id: str, now: datetime) -> None:
        for token_hash, record in list(self._records.items()):
            if record.family_id == family_id and record.revoked_at is None:
                self._records[token_hash] = replace(record, revoked_at=now)


__all__ = [
    "ALLOWED_ROLES",
    "DEVICE_SCOPES",
    "MemoryRefreshStore",
    "Principal",
    "RefreshRecord",
    "RefreshStore",
    "TokenPair",
    "TokenService",
]
