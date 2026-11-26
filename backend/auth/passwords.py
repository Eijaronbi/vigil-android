"""Argon2id password hashing.

Parameters follow ``docs/production/08-SECURITY-PRIVACY-COMPLIANCE.md`` §4:
memory 64 MiB, time cost 3, parallelism 4. They are configurable so a deployment can
raise them without a code change.
"""

from __future__ import annotations

from dataclasses import dataclass

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

from backend.core.errors import validation_failed

MIN_PASSWORD_LENGTH = 12
MAX_PASSWORD_LENGTH = 1024


class PasswordPolicyError(ValueError):
    """Raised when a password cannot be accepted at all."""


@dataclass(frozen=True)
class VerifyResult:
    ok: bool
    needs_rehash: bool = False


def build_hasher(
    *,
    time_cost: int = 3,
    memory_cost: int = 65_536,
    parallelism: int = 4,
) -> PasswordHasher:
    return PasswordHasher(
        time_cost=time_cost,
        memory_cost=memory_cost,
        parallelism=parallelism,
        hash_len=32,
        salt_len=16,
    )


def validate_password_policy(password: str) -> None:
    if not isinstance(password, str):
        raise PasswordPolicyError("Password must be text.")
    if len(password) < MIN_PASSWORD_LENGTH:
        raise PasswordPolicyError(
            f"Password must be at least {MIN_PASSWORD_LENGTH} characters."
        )
    if len(password) > MAX_PASSWORD_LENGTH:
        raise PasswordPolicyError(
            f"Password must be at most {MAX_PASSWORD_LENGTH} characters."
        )


def hash_password(
    password: str,
    *,
    time_cost: int = 3,
    memory_cost: int = 65_536,
    parallelism: int = 4,
) -> str:
    """Hash a password, enforcing the policy. Raises ``AppError`` on weakness."""
    try:
        validate_password_policy(password)
    except PasswordPolicyError as exc:
        raise validation_failed(str(exc)) from exc
    hasher = build_hasher(
        time_cost=time_cost,
        memory_cost=memory_cost,
        parallelism=parallelism,
    )
    return hasher.hash(password)


def verify_password(
    password: str,
    encoded_hash: str,
    *,
    time_cost: int = 3,
    memory_cost: int = 65_536,
    parallelism: int = 4,
) -> VerifyResult:
    """Verify a password without leaking timing or hash details.

    An empty or malformed hash returns ``ok=False`` rather than raising, so callers
    can use one response path for "no such user" and "wrong password".
    """
    if not password or not encoded_hash or len(password) > MAX_PASSWORD_LENGTH:
        return VerifyResult(False)
    hasher = build_hasher(
        time_cost=time_cost,
        memory_cost=memory_cost,
        parallelism=parallelism,
    )
    try:
        hasher.verify(encoded_hash, password)
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return VerifyResult(False)
    return VerifyResult(True, needs_rehash=hasher.check_needs_rehash(encoded_hash))


__all__ = [
    "PasswordPolicyError",
    "VerifyResult",
    "build_hasher",
    "hash_password",
    "validate_password_policy",
    "verify_password",
    "MIN_PASSWORD_LENGTH",
    "MAX_PASSWORD_LENGTH",
]
