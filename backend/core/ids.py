"""UUIDv7 generation.

Time-ordered identifiers keep B-tree inserts sequential. Python's stdlib does not
guarantee ``uuid7`` on every supported version, so this module implements the RFC 9562
layout with a monotonic counter for same-millisecond calls.
"""

from __future__ import annotations

import os
import threading
import time
import uuid

_lock = threading.Lock()
_last_ms = -1
_counter = 0
_MAX_COUNTER = 0xFFF


def uuid7() -> uuid.UUID:
    """Return a monotonic, time-ordered UUIDv7."""
    global _last_ms, _counter

    with _lock:
        now_ms = time.time_ns() // 1_000_000
        if now_ms > _last_ms:
            _last_ms = now_ms
            _counter = int.from_bytes(os.urandom(2), "big") & 0x0FFF
        else:
            _counter += 1
            if _counter > _MAX_COUNTER:
                _last_ms += 1
                _counter = 0
        ms = _last_ms
        counter = _counter

    rand_b = int.from_bytes(os.urandom(8), "big") & ((1 << 62) - 1)
    value = (
        ((ms & ((1 << 48) - 1)) << 80)
        | (0x7 << 76)
        | ((counter & 0x0FFF) << 64)
        | (0b10 << 62)
        | rand_b
    )
    return uuid.UUID(int=value)


def uuid7_str() -> str:
    return str(uuid7())
