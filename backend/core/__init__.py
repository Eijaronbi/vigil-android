"""Core primitives shared by every backend module.

No imports from ``backend.api`` or feature modules belong here.
"""

from backend.core.errors import AppError
from backend.core.ids import uuid7, uuid7_str

__all__ = ["AppError", "uuid7", "uuid7_str"]
