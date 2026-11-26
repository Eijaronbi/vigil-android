from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest

from backend.auth.pairing import (
    CODE_LENGTH,
    MemoryPairingStore,
    PairingService,
)
from backend.core.errors import AppError

PEPPER = "test-pepper-value"
TENANT = "0199a000-0000-7000-8000-000000000001"
USER = "0199a000-0000-7000-8000-000000000002"


class FakeClock:
    def __init__(self) -> None:
        self.now = datetime.now(timezone.utc).replace(microsecond=0)

    def __call__(self) -> datetime:
        return self.now

    def advance(self, seconds: int) -> None:
        self.now += timedelta(seconds=seconds)


def _service(clock: FakeClock | None = None) -> tuple[PairingService, FakeClock]:
    active = clock or FakeClock()
    return (
        PairingService(
            pepper=PEPPER,
            store=MemoryPairingStore(),
            clock=active,
        ),
        active,
    )


def test_issued_code_is_six_digits() -> None:
    service, _ = _service()
    issued = service.issue(tenant_id=TENANT, user_id=USER)
    assert len(issued.code) == CODE_LENGTH
    assert issued.code.isdigit()


def test_redeem_returns_identity_once() -> None:
    service, _ = _service()
    issued = service.issue(tenant_id=TENANT, user_id=USER, role="member")
    record = service.redeem(issued.code)
    assert record.tenant_id == TENANT
    assert record.user_id == USER
    assert record.role == "member"

    with pytest.raises(AppError) as err:
        service.redeem(issued.code)
    assert err.value.code == "pairing_invalid"


def test_expired_code_is_rejected() -> None:
    service, clock = _service()
    issued = service.issue(tenant_id=TENANT, user_id=USER)
    clock.advance(301)
    with pytest.raises(AppError) as err:
        service.redeem(issued.code)
    assert err.value.code == "pairing_expired"


def test_wrong_code_is_rejected() -> None:
    service, _ = _service()
    service.issue(tenant_id=TENANT, user_id=USER)
    with pytest.raises(AppError) as err:
        service.redeem("000000")
    assert err.value.code == "pairing_invalid"


def test_non_digit_code_is_rejected_without_lookup() -> None:
    service, _ = _service()
    for bad in ["abcdef", "12345", "1234567", "", "12 456"]:
        with pytest.raises(AppError) as err:
            service.redeem(bad)
        assert err.value.code == "pairing_invalid"


def test_wrong_guesses_do_not_consume_a_valid_code() -> None:
    service, _ = _service()
    issued = service.issue(tenant_id=TENANT, user_id=USER)
    for _ in range(5):
        with pytest.raises(AppError):
            service.redeem("999999")
    record = service.redeem(issued.code)
    assert record.user_id == USER


def test_store_never_holds_the_plaintext_code() -> None:
    store = MemoryPairingStore()
    service = PairingService(pepper=PEPPER, store=store)
    issued = service.issue(tenant_id=TENANT, user_id=USER)
    stored = [record.code_hash for record in store._records.values()]
    assert issued.code not in stored
    assert all(len(value) == 64 for value in stored)


def test_pepper_changes_the_hash() -> None:
    store_a = MemoryPairingStore()
    store_b = MemoryPairingStore()
    PairingService(pepper="pepper-a", store=store_a).issue(tenant_id=TENANT, user_id=USER)
    PairingService(pepper="pepper-b", store=store_b).issue(tenant_id=TENANT, user_id=USER)
    assert set(store_a._records) != set(store_b._records)


def test_service_requires_pepper() -> None:
    with pytest.raises(ValueError):
        PairingService(pepper="", store=MemoryPairingStore())
