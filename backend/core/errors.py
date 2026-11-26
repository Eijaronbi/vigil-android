"""Stable error taxonomy.

Every API error is an :class:`AppError` with a machine code, a human message and an
HTTP status. The wire shape is defined in ``docs/production/03-API-CONTRACTS.md``:

    {"error": {"code": "...", "message": "...", "request_id": "..."}}

Messages are safe to show to a user: no secrets, tokens, SQL or stack traces.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any


@dataclass
class ErrorBody:
    code: str
    message: str
    request_id: str | None = None
    details: dict[str, Any] | None = None

    def to_dict(self) -> dict[str, Any]:
        body: dict[str, Any] = {"code": self.code, "message": self.message}
        if self.request_id:
            body["request_id"] = self.request_id
        if self.details:
            body["details"] = self.details
        return body


@dataclass
class AppError(Exception):
    """Base class for expected, mapped failures."""

    code: str
    message: str
    status_code: int = 400
    details: dict[str, Any] | None = None
    request_id: str | None = None
    headers: dict[str, str] = field(default_factory=dict)

    def __post_init__(self) -> None:
        super().__init__(self.message)

    def to_body(self) -> dict[str, Any]:
        return {"error": ErrorBody(
            code=self.code,
            message=self.message,
            request_id=self.request_id,
            details=self.details,
        ).to_dict()}


def validation_failed(message: str = "The request is not valid.", **details: Any) -> AppError:
    return AppError("validation_failed", message, 400, details or None)


def invalid_token(message: str = "Sign in again.") -> AppError:
    return AppError("invalid_token", message, 401)


def token_expired(message: str = "Your session expired. Sign in again.") -> AppError:
    return AppError("token_expired", message, 401)


def token_reuse(message: str = "This session was revoked. Sign in again.") -> AppError:
    return AppError("token_reuse", message, 401)


def tenant_forbidden(message: str = "You do not have access to this workspace.") -> AppError:
    return AppError("tenant_forbidden", message, 403)


def not_found(message: str = "Not found.") -> AppError:
    return AppError("not_found", message, 404)


def conflict(code: str = "conflict", message: str = "This already exists.") -> AppError:
    return AppError(code, message, 409)


def rate_limited(retry_after_seconds: int) -> AppError:
    return AppError(
        "rate_limited",
        "Too many requests. Try again shortly.",
        429,
        headers={"Retry-After": str(max(1, retry_after_seconds))},
    )


def provider_error(message: str = "The provider did not respond. Try again.") -> AppError:
    return AppError("provider_error", message, 502)
