"""Importing this module registers every built-in connector exactly once."""

from backend.integrations.connectors import (  # noqa: F401
    agent_servers,
    generic_http,
    github,
    n8n,
    openai,
    openclaw,
)
from backend.integrations.registry import registry

__all__ = ["registry"]
