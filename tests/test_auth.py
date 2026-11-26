from __future__ import annotations

from datetime import datetime, timedelta, timezone

import jwt
import pytest

from backend.auth import passwords
from backend.auth.tokens import MemoryRefreshStore, TokenService
from backend.core.errors import AppError

SECRET = "x" * 32


class FakeClock:
    def __init__(self) -> None:
        # Anchor to real time: PyJWT validates exp against the system clock.
        self.now = datetime.now(timezone.utc).replace(microsecond=0)

    def __call__(self) -> datetime:
        return self.now

    def advance(self, seconds: int) -> None:
        self.now = self.now + timedelta(seconds=seconds)


def _service(clock: FakeClock | None = None) -> tuple[TokenService, FakeClock]:
    active = clock or FakeClock()
    return (
        TokenService(
            secret=SECRET,
            access_ttl_seconds=900,
            refresh_ttl_seconds=2_592_000,
            store=MemoryRefreshStore(),
            clock=active,
        ),
        active,
    )


def test_password_round_trip() -> None:
    encoded = passwords.hash_password("correct horse battery")
    assert encoded.startswith("$argon2id$")
    assert passwords.verify_password("correct horse battery", encoded).ok is True
    assert passwords.verify_password("wrong password here", encoded).ok is False


def test_password_policy_rejects_short() -> None:
    with pytest.raises(AppError):
        passwords.hash_password("short")


def test_verify_handles_empty_and_malformed_hash() -> None:
    assert passwords.verify_password("x" * 20, "").ok is False
    assert passwords.verify_password("x" * 20, "not-a-hash").ok is False


def test_issue_and_decode_access() -> None:
    service, _ = _service()
    pair = service.issue(user_id="u1", tenant_id="t1", role="member", device_id="d1")
    principal = service.decode_access(pair.access_token)
    assert principal.user_id == "u1"
    assert principal.tenant_id == "t1"
    assert principal.role == "member"
    assert principal.device_id == "d1"
    assert pair.access_expires_at < pair.refresh_expires_at


def test_expected_tenant_is_enforced() -> None:
    service, _ = _service()
    pair = service.issue(user_id="u1", tenant_id="t1", role="owner")
    with pytest.raises(AppError) as err:
        service.decode_access(pair.access_token, expected_tenant="t2")
    assert err.value.code == "tenant_forbidden"


def test_expired_access_is_token_expired() -> None:
    service, clock = _service()
    pair = service.issue(user_id="u1", tenant_id="t1", role="owner")
    clock.advance(901)
    with pytest.raises(AppError) as err:
        service.decode_access(pair.access_token)
    assert err.value.code == "token_expired"


def test_tampered_access_is_invalid() -> None:
    service, _ = _service()
    pair = service.issue(user_id="u1", tenant_id="t1", role="owner")
    tampered = jwt.encode(
        jwt.decode(pair.access_token, options={"verify_signature": False}),
        "y" * 32,
        algorithm="HS256",
    )
    with pytest.raises(AppError) as err:
        service.decode_access(tampered)
    assert err.value.code == "invalid_token"


def test_refresh_rotates_and_keeps_family() -> None:
    service, _ = _service()
    first = service.issue(user_id="u1", tenant_id="t1", role="member")
    second = service.rotate(first.refresh_token)
    assert second.family_id == first.family_id
    assert second.refresh_token != first.refresh_token
    assert service.decode_access(second.access_token).user_id == "u1"


def test_refresh_reuse_revokes_family() -> None:
    service, _ = _service()
    first = service.issue(user_id="u1", tenant_id="t1", role="member")
    second = service.rotate(first.refresh_token)

    with pytest.raises(AppError) as err:
        service.rotate(first.refresh_token)
    assert err.value.code == "token_reuse"

    with pytest.raises(AppError) as err:
        service.rotate(second.refresh_token)
    assert err.value.code == "invalid_token"


def test_expired_refresh_is_rejected() -> None:
    service, clock = _service()
    first = service.issue(user_id="u1", tenant_id="t1", role="member")
    clock.advance(2_592_001)
    with pytest.raises(AppError) as err:
        service.rotate(first.refresh_token)
    assert err.value.code == "token_expired"


def test_revoke_invalidates_refresh() -> None:
    service, _ = _service()
    first = service.issue(user_id="u1", tenant_id="t1", role="member")
    service.revoke(first.refresh_token)
    with pytest.raises(AppError) as err:
        service.rotate(first.refresh_token)
    assert err.value.code == "invalid_token"


def test_unknown_role_is_rejected() -> None:
    service, _ = _service()
    with pytest.raises(AppError):
        service.issue(user_id="u1", tenant_id="t1", role="root")


def test_short_secret_is_rejected_at_construction() -> None:
    with pytest.raises(ValueError):
        TokenService(secret="short", store=MemoryRefreshStore())
