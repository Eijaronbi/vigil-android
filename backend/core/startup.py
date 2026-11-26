"""Startup safety checks.

``docs/production/BACKEND.md`` §2.2: refuse to start in production when a security
default is still in place. Development keeps the same checks as warnings so a local
run is never blocked by missing production secrets.
"""

from __future__ import annotations

from backend.config import Settings, settings

UNSAFE_PASSWORDS = {"", "vigil", "password", "changeme"}


def collect_problems(s: Settings) -> list[str]:
    """Return human-readable unsafe-configuration problems for production."""
    problems: list[str] = []

    if s.auth_password.strip().lower() in UNSAFE_PASSWORDS or len(s.auth_password) < 12:
        problems.append("AUTH_PASSWORD must be set to at least 12 characters.")

    if not s.jwt_secret_key or len(s.jwt_secret_key.encode("utf-8")) < 32:
        problems.append("JWT_SECRET_KEY must be at least 32 bytes.")

    if s.database_url.startswith("sqlite"):
        problems.append("DATABASE_URL must point at Postgres in production.")

    if s.env.lower() == "production" and "*" in _split_csv(s.cors_origins):
        problems.append("CORS_ORIGINS must not contain '*' in production.")

    if s.env.lower() == "production" and s.device_pairing_insecure:
        problems.append("DEVICE_PAIRING_INSECURE must be false in production.")

    if s.env.lower() == "production" and not s.secrets_kek:
        problems.append("SECRETS_KEK is required to encrypt connector credentials.")

    return problems


def validate_startup(s: Settings | None = None) -> list[str]:
    """Raise in production if unsafe; return warnings otherwise.

    Returns the list of problems (empty when production-ready).
    """
    active = s or settings
    problems = collect_problems(active)
    if active.env.lower() == "production" and problems:
        raise RuntimeError("Unsafe production configuration: " + " ".join(problems))
    return problems


def _split_csv(value: str) -> list[str]:
    return [part.strip() for part in value.split(",") if part.strip()]


__all__ = ["collect_problems", "validate_startup", "UNSAFE_PASSWORDS"]
