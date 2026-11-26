from backend.core.errors import AppError
from backend.integrations.connectors._common import allow_private, base_url
from backend.integrations.http import join_url, validate_url
from backend.integrations.registry import Connector, Operation, registry


def _prefix(ctx) -> str:
    value = str(ctx.config.get("api_prefix") or "/api/v1").strip()
    return "/" + value.strip("/")


def _path(ctx, suffix: str) -> str:
    return f"{_prefix(ctx)}/{suffix.lstrip('/')}"


def _headers(ctx) -> dict:
    key = ctx.secrets.get("api_key", "")
    style = str(ctx.config.get("auth_style") or "n8n").lower()
    if style != "none" and not key:
        raise AppError("auth_failed", "No API key is configured.", 401)
    headers = {"Accept": "application/json", "Content-Type": "application/json"}
    if style == "bearer":
        headers["Authorization"] = f"Bearer {key}"
    elif style != "none":
        headers["X-N8N-API-KEY"] = key
    return headers


async def _request(ctx, method: str, path: str, *, params=None, body=None):
    return await ctx.http.request(
        method,
        join_url(base_url(ctx), path),
        headers=_headers(ctx),
        params=params,
        json_body=body,
        allow_private=allow_private(ctx),
    )


def _workflow(item: dict) -> dict:
    return {
        "id": item.get("id"),
        "name": item.get("name"),
        "active": item.get("active"),
        "updated_at": item.get("updatedAt"),
        "created_at": item.get("createdAt"),
        "tags": [tag.get("name") if isinstance(tag, dict) else tag for tag in item.get("tags", [])],
    }


def _execution(item: dict) -> dict:
    return {
        "id": item.get("id"),
        "workflow_id": item.get("workflowId"),
        "status": item.get("status"),
        "mode": item.get("mode"),
        "started_at": item.get("startedAt"),
        "stopped_at": item.get("stoppedAt"),
        "finished": item.get("finished"),
    }


async def health(ctx, _params=None):
    resp = await _request(ctx, "GET", _path(ctx, "workflows"), params={"limit": 1})
    data = resp.json if isinstance(resp.json, dict) else {}
    return {"status": "ok", "detail": f"n8n reachable ({len(data.get('data', []))} workflow probe)."}


async def list_workflows(ctx, params):
    query = {"limit": params.get("limit", 50)}
    if params.get("active") is not None:
        query["active"] = str(bool(params["active"])).lower()
    resp = await _request(ctx, "GET", _path(ctx, "workflows"), params=query)
    data = resp.json if isinstance(resp.json, dict) else {}
    return [_workflow(item) for item in data.get("data", [])]


async def get_workflow(ctx, params):
    resp = await _request(ctx, "GET", _path(ctx, f"workflows/{params['workflow_id']}"))
    item = resp.json if isinstance(resp.json, dict) else {}
    result = _workflow(item)
    result["nodes"] = [
        {"name": node.get("name"), "type": node.get("type")} for node in item.get("nodes", [])
    ]
    result["connections"] = list((item.get("connections") or {}).keys())
    return result


async def set_active(ctx, params, active: bool):
    resp = await _request(
        ctx,
        "POST",
        _path(ctx, f"workflows/{params['workflow_id']}/{'activate' if active else 'deactivate'}"),
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    return {
        "workflow_id": params["workflow_id"],
        "active": item.get("active", active),
        "verified": item.get("active") is active,
    }


async def activate(ctx, params):
    return await set_active(ctx, params, True)


async def deactivate(ctx, params):
    return await set_active(ctx, params, False)


async def update_workflow(ctx, params):
    workflow = params["workflow"]
    if not isinstance(workflow, dict):
        raise AppError("validation_failed", "workflow must be an object.", 400)
    resp = await _request(
        ctx, "PUT", _path(ctx, f"workflows/{params['workflow_id']}"), body=workflow
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    return {"updated": True, "workflow": _workflow(item)}


async def list_executions(ctx, params):
    query = {"limit": params.get("limit", 20)}
    if params.get("status"):
        query["status"] = params["status"]
    if params.get("workflow_id"):
        query["workflowId"] = params["workflow_id"]
    if params.get("include_data"):
        query["includeData"] = "true"
    resp = await _request(ctx, "GET", _path(ctx, "executions"), params=query)
    data = resp.json if isinstance(resp.json, dict) else {}
    return [_execution(item) for item in data.get("data", [])]


async def get_execution(ctx, params):
    query = {"includeData": "true"} if params.get("include_data") else None
    resp = await _request(
        ctx, "GET", _path(ctx, f"executions/{params['execution_id']}"), params=query
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    result = _execution(item)
    result["data"] = item.get("data")
    return result


async def trigger_workflow(ctx, params):
    payload = params.get("payload") or {}
    if not isinstance(payload, dict):
        raise AppError("validation_failed", "payload must be an object.", 400)
    target = params.get("webhook_url") or ctx.config.get("webhook_url") or ""
    if not target:
        raise AppError(
            "config_error",
            "Set a webhook URL on the connection or pass webhook_url.",
            409,
        )
    if target.startswith("http://") or target.startswith("https://"):
        same_host = target.split("/")[2].lower() == base_url(ctx).split("/")[2].lower()
        if not same_host:
            raise AppError(
                "target_blocked",
                "The webhook host differs from the configured n8n host.",
                400,
            )
        url = validate_url(target, allow_private=allow_private(ctx))
    else:
        url = join_url(base_url(ctx), target)
    resp = await ctx.http.request(
        "POST",
        url,
        headers={"Accept": "application/json", "Content-Type": "application/json"},
        json_body=payload,
        allow_private=allow_private(ctx),
    )
    return {"triggered": True, "status": resp.status, "response": resp.json}


async def health_ok(ctx, _params):
    return await health(ctx, _params)


def build(connector_id: str, name: str, description: str, docs_url: str) -> Connector:
    return Connector(
        id=connector_id,
        name=name,
        description=description,
        category="automation",
        docs_url=docs_url,
        auth_fields={"api_key": "Required API key from the instance."},
        config_fields={
            "base_url": "Instance URL, e.g. https://n8n.example.com",
            "webhook_url": "Optional default webhook path or same-host URL.",
            "allow_private_network": "true only for a self-hosted instance on a trusted private network.",
        },
        health=health,
        operations={
            "workflows.list": Operation(
                id="workflows.list",
                summary="List workflows, optionally filtered by active state.",
                handler=list_workflows,
                params={"limit": "How many workflows to return.", "active": "Filter by active state."},
                param_types={"limit": "integer", "active": "boolean"},
            ),
            "workflows.get": Operation(
                id="workflows.get",
                summary="Get one workflow with its nodes and connection names.",
                handler=get_workflow,
                params={"workflow_id": "Workflow id."},
                required=("workflow_id",),
            ),
            "workflows.activate": Operation(
                id="workflows.activate",
                summary="Activate a workflow.",
                handler=activate,
                params={"workflow_id": "Workflow id."},
                required=("workflow_id",),
                write=True,
                requires_approval=True,
            ),
            "workflows.deactivate": Operation(
                id="workflows.deactivate",
                summary="Deactivate a workflow.",
                handler=deactivate,
                params={"workflow_id": "Workflow id."},
                required=("workflow_id",),
                write=True,
                requires_approval=True,
            ),
            "workflows.update": Operation(
                id="workflows.update",
                summary="Replace a workflow definition (full object).",
                handler=update_workflow,
                params={
                    "workflow_id": "Workflow id.",
                    "workflow": "Complete workflow object accepted by the instance API.",
                },
                required=("workflow_id", "workflow"),
                param_types={"workflow": "object"},
                write=True,
                requires_approval=True,
                destructive=True,
            ),
            "executions.list": Operation(
                id="executions.list",
                summary="List recent executions, including failures.",
                handler=list_executions,
                params={
                    "limit": "How many executions to return.",
                    "status": "Filter: success, error, waiting, canceled, running.",
                    "workflow_id": "Only executions of this workflow.",
                    "include_data": "Include execution data.",
                },
                param_types={"limit": "integer", "include_data": "boolean"},
            ),
            "executions.get": Operation(
                id="executions.get",
                summary="Get one execution and its error data.",
                handler=get_execution,
                params={"execution_id": "Execution id.", "include_data": "Include execution data."},
                required=("execution_id",),
                param_types={"include_data": "boolean"},
            ),
            "workflows.trigger": Operation(
                id="workflows.trigger",
                summary="Trigger a workflow through its webhook.",
                handler=trigger_workflow,
                params={
                    "payload": "JSON object posted to the webhook.",
                    "webhook_url": "Same-host webhook URL or path; defaults to the connection setting.",
                },
                param_types={"payload": "object"},
                write=True,
                requires_approval=True,
            ),
        },
    )


registry.register(
    build(
        "n8n",
        "n8n",
        "Inspect, activate and trigger n8n workflows through the public API.",
        "https://docs.n8n.io/api/",
    )
)
