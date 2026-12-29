"""
Shared pytest configuration for the Vigil backend test suite.

Sets a deterministic JWT secret so all test fixtures produce verifiable tokens
without depending on the .env file or external state.

It also points the app at a throwaway SQLite file. Several test modules call
``Base.metadata.drop_all(bind=engine)``; against the configured database that
wiped the live demo data (users, groups, messages) every time the suite ran.
The environment variable has to be set before ``backend.config`` and
``backend.database`` are imported, because the engine is created at import
time.
"""
import os
import tempfile
from pathlib import Path

import pytest

_TEST_DB_PATH = Path(tempfile.gettempdir()) / "vigil_test_message_monitor.db"
if _TEST_DB_PATH.exists():
    _TEST_DB_PATH.unlink()
os.environ["DATABASE_URL"] = f"sqlite:///{_TEST_DB_PATH.as_posix()}"

from backend.config import settings  # noqa: E402  (must follow the env setup)

TEST_JWT_SECRET = "vigil-test-jwt-secret-0123456789ab"


@pytest.fixture(autouse=True, scope="session")
def patch_jwt_secret():
    """Use a predictable JWT secret across the entire test session."""
    original = settings.jwt_secret_key
    settings.jwt_secret_key = TEST_JWT_SECRET
    yield
    settings.jwt_secret_key = original


@pytest.fixture(autouse=True, scope="session")
def cleanup_test_database():
    """Delete the throwaway test database when the session ends."""
    yield
    try:
        if _TEST_DB_PATH.exists():
            _TEST_DB_PATH.unlink()
    except OSError:
        pass


@pytest.fixture(autouse=True)
def reset_http_rate_limits():
    """Keep the API middleware limiter from leaking across test cases.

    The suite issues more than 60 requests from the same TestClient host within
    the one-minute window, which is valid traffic but trips the production
    limiter. Reset only the in-memory counters; the limiter itself is untouched.
    """
    from backend import middleware

    middleware.REQUEST_COUNTS.clear()
    middleware.AUTH_FAILURES.clear()
    middleware.AUTH_REQUESTS.clear()
    redis = middleware._redis()
    if redis is not None:
        try:
            for pattern in ("vigil:authreq:*", "vigil:rl:*", "vigil:authfail:*"):
                for key in redis.scan_iter(match=pattern):
                    redis.delete(key)
        except Exception:
            pass
    yield
