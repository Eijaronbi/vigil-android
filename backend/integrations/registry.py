from dataclasses import dataclass, field
from typing import Awaitable, Callable

from backend.core.errors import AppError

PARAM_TYPES = {"string": str, "integer": int, "number": float, "boolean": bool, "object": dict, "array": list}


@dataclass(frozen=True)
class Operation:
    id: str
    summary: str
    handler: Callable[..., Awaitable[object]]
    params: dict[str, str] = field(default_factory=dict)
    required: tuple[str, ...] = ()
    param_types: dict[str, str] = field(default_factory=dict)
    write: bool = False
    requires_approval: bool = False
    destructive: bool = False

    def tool_parameters(self) -> dict:
        properties = {
            name: {"type": "string", "description": description}
            for name, description in self.params.items()
        }
        for name, kind in self.param_types.items():
            if name in properties:
                properties[name] = {"type": kind, "description": self.params.get(name, name)}
        return {
            "type": "object",
            "properties": properties,
            "required": list(self.required),
            "additionalProperties": False,
        }

    def validate(self, params: dict) -> dict:
        if not isinstance(params, dict):
            raise AppError("validation_failed", "Operation parameters must be an object.", 400)
        unknown = sorted(set(params) - set(self.params))
        if unknown:
            raise AppError(
                "validation_failed",
                f"Unsupported parameter: {', '.join(unknown)}.",
                400,
            )
        missing = [name for name in self.required if params.get(name) in (None, "")]
        if missing:
            raise AppError(
                "validation_failed",
                f"Missing required parameter: {', '.join(missing)}.",
                400,
            )
        coerced: dict = {}
        for name, value in params.items():
            kind = self.param_types.get(name)
            if kind is None:
                coerced[name] = value
                continue
            expected = PARAM_TYPES[kind]
            if value is None:
                coerced[name] = None
                continue
            if expected is int:
                try:
                    coerced[name] = int(value)
                except (TypeError, ValueError) as exc:
                    raise AppError("validation_failed", f"{name} must be an integer.", 400) from exc
            elif expected is float:
                try:
                    coerced[name] = float(value)
                except (TypeError, ValueError) as exc:
                    raise AppError("validation_failed", f"{name} must be a number.", 400) from exc
            elif expected is bool:
                if isinstance(value, bool):
                    coerced[name] = value
                elif str(value).lower() in ("true", "1", "yes"):
                    coerced[name] = True
                elif str(value).lower() in ("false", "0", "no"):
                    coerced[name] = False
                else:
                    raise AppError("validation_failed", f"{name} must be a boolean.", 400)
            elif expected is dict and not isinstance(value, dict):
                raise AppError("validation_failed", f"{name} must be an object.", 400)
            elif expected is list and not isinstance(value, list):
                raise AppError("validation_failed", f"{name} must be a list.", 400)
            else:
                coerced[name] = value
        return coerced

    def tool_spec(self, connector: "Connector") -> dict:
        name = tool_name(connector.id, self.id)
        return {
            "type": "function",
            "function": {
                "name": name,
                "description": (
                    f"{connector.name}: {self.summary}"
                    + (" Requires explicit user approval before execution." if self.requires_approval else "")
                ),
                "parameters": self.tool_parameters(),
            },
        }


@dataclass(frozen=True)
class Connector:
    id: str
    name: str
    description: str
    category: str
    operations: dict[str, Operation]
    auth_fields: dict[str, str] = field(default_factory=dict)
    config_fields: dict[str, str] = field(default_factory=dict)
    docs_url: str = ""
    health: Callable[..., Awaitable[dict]] | None = None
    supports_events: bool = False


class ConnectorRegistry:
    def __init__(self) -> None:
        self._connectors: dict[str, Connector] = {}

    def register(self, connector: Connector) -> Connector:
        if connector.id in self._connectors:
            raise ValueError(f"duplicate connector id: {connector.id}")
        for op_id, op in connector.operations.items():
            if op_id != op.id:
                raise ValueError(f"operation key mismatch in {connector.id}")
        self._connectors[connector.id] = connector
        return connector

    def all(self) -> list[Connector]:
        return sorted(self._connectors.values(), key=lambda c: (c.category, c.name))

    def get(self, connector_id: str) -> Connector:
        connector = self._connectors.get(connector_id)
        if connector is None:
            raise AppError("not_found", "Unknown connector.", 404)
        return connector

    def operation(self, connector_id: str, operation_id: str) -> tuple[Connector, Operation]:
        connector = self.get(connector_id)
        operation = connector.operations.get(operation_id)
        if operation is None:
            raise AppError("not_found", "Unknown operation for this connector.", 404)
        return connector, operation

    def tool_specs(self, connected: set[str]) -> list[dict]:
        specs: list[dict] = []
        for connector in self.all():
            if connector.id not in connected:
                continue
            for operation in connector.operations.values():
                specs.append(operation.tool_spec(connector))
        return specs

    def resolve_tool(self, name: str, connected: set[str]) -> tuple[Connector, Operation]:
        for connector in self.all():
            if connector.id not in connected:
                continue
            for operation in connector.operations.values():
                if tool_name(connector.id, operation.id) == name:
                    return connector, operation
        raise AppError("not_found", "That integration tool is not available.", 404)


def tool_name(connector_id: str, operation_id: str) -> str:
    return f"{connector_id}__{operation_id.replace('.', '_')}"


registry = ConnectorRegistry()
