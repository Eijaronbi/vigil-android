from dataclasses import replace

from backend.integrations.connectors.n8n import build
from backend.integrations.registry import registry

base = build(
    "openclaw",
    "OpenClaw",
    "Run an OpenClaw or n8n-compatible automation instance through the same verified workflow contract.",
    "",
)

registry.register(
    replace(
        base,
        config_fields={
            "base_url": "OpenClaw automation gateway URL.",
            "api_prefix": "API prefix exposed by the gateway (default /api/v1).",
            "auth_style": "n8n (X-N8N-API-KEY), bearer (Authorization: Bearer), or none.",
            "webhook_url": "Optional default webhook path or same-host URL.",
            "allow_private_network": "true only for a self-hosted instance on a trusted private network.",
        },
    )
)
