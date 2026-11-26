from __future__ import annotations

import uuid

import pytest

from backend.config import Settings
from backend.core.errors import AppError, rate_limited, validation_failed
from backend.core.ids import uuid7, uuid7_str
from backend.core.startup import collect_problems, validate_startup


def _settings(**overrides) -> Settings:
    values = {
        "env": "production",
        "auth_password": "a-strong-password-123",
        "jwt_secret_key": "x" * 32,
        "database_url": "postgresql+psycopg://vigil:secret@db:5432/vigil",
        "cors_origins": "https://app.vigil.example",
        "device_pairing_insecure": False,
        "secrets_kek": "kek-material",
    }
    values.update(overrides)
    return Settings(_env_file=None, **values)


def test_uuid7_is_time_ordered() -> None:
    ids = [uuid7() for _ in range(500)]
    assert ids == sorted(ids)


def test_uuid7_layout() -> None:
    value = uuid7()
    assert value.version == 7
    assert value.variant == uuid.RFC_4122
    assert uuid7_str() != uuid7_str()


def test_error_body_shape() -> None:
    err = validation_failed("bad input", field="amount")
    body = err.to_body()
    assert body["error"]["code"] == "validation_failed"
    assert body["error"]["details"] == {"field": "amount"}
    assert "request_id" not in body["error"]


def test_rate_limited_sets_retry_after() -> None:
    err = rate_limited(0)
    assert err.status_code == 429
    assert err.headers["Retry-After"] == "1"


def test_error_is_an_exception() -> None:
    with pytest.raises(AppError):
        raise validation_failed()


def test_production_config_clean() -> None:
    assert collect_problems(_settings()) == []
    assert validate_startup(_settings()) == []


@pytest.mark.parametrize(
    "overrides,needle",
    [
        ({"auth_password": "vigil"}, "AUTH_PASSWORD"),
        ({"auth_password": "short"}, "AUTH_PASSWORD"),
        ({"jwt_secret_key": "too-short"}, "JWT_SECRET_KEY"),
        ({"database_url": "sqlite:///./x.db"}, "Postgres"),
        ({"cors_origins": "*"}, "CORS_ORIGINS"),
        ({"device_pairing_insecure": True}, "DEVICE_PAIRING_INSECURE"),
        ({"secrets_kek": ""}, "SECRETS_KEK"),
    ],
)
def test_production_rejects_unsafe_defaults(overrides: dict, needle: str) -> None:
    problems = collect_problems(_settings(**overrides))
    assert any(needle in problem for problem in problems)
    with pytest.raises(RuntimeError):
        validate_startup(_settings(**overrides))


def test_development_warns_instead_of_raising() -> None:
    dev = _settings(env="development", auth_password="vigil", database_url="sqlite:///./x.db")
    problems = validate_startup(dev)
    assert problems
