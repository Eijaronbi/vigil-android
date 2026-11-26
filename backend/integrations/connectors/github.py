from backend.core.errors import AppError
from backend.integrations.connectors._common import allow_private
from backend.integrations.http import join_url
from backend.integrations.registry import Connector, Operation, registry


def _api(ctx) -> str:
    return str(ctx.config.get("api_url") or "https://api.github.com").rstrip("/")


def _headers(ctx) -> dict:
    token = ctx.secrets.get("token", "")
    if not token:
        raise AppError("auth_failed", "No GitHub token is configured.", 401)
    return {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }


async def _request(ctx, method: str, path: str, *, params=None, body=None):
    return await ctx.http.request(
        method,
        join_url(_api(ctx), path),
        headers=_headers(ctx),
        params=params,
        json_body=body,
        allow_private=allow_private(ctx),
    )


def _repo(ctx, params) -> tuple[str, str]:
    value = str(params.get("repository") or ctx.config.get("default_repo") or "").strip()
    if "/" not in value:
        raise AppError(
            "validation_failed",
            "Pass repository as owner/name or set a default repository.",
            400,
        )
    owner, name = value.split("/", 1)
    if not owner or not name:
        raise AppError("validation_failed", "repository must be owner/name.", 400)
    return owner, name


def _issue(item: dict) -> dict:
    return {
        "number": item.get("number"),
        "title": item.get("title"),
        "state": item.get("state"),
        "user": (item.get("user") or {}).get("login"),
        "labels": [label.get("name") for label in item.get("labels", [])],
        "created_at": item.get("created_at"),
        "updated_at": item.get("updated_at"),
        "html_url": item.get("html_url"),
        "pull_request": bool(item.get("pull_request")),
    }


def _run(item: dict) -> dict:
    return {
        "id": item.get("id"),
        "name": item.get("name"),
        "status": item.get("status"),
        "conclusion": item.get("conclusion"),
        "branch": item.get("head_branch"),
        "event": item.get("event"),
        "created_at": item.get("created_at"),
        "html_url": item.get("html_url"),
    }


async def health(ctx, _params=None):
    resp = await _request(ctx, "GET", "/user")
    user = resp.json if isinstance(resp.json, dict) else {}
    return {"status": "ok", "detail": f"GitHub reachable as {user.get('login', 'token')}."}


async def list_repos(ctx, params):
    resp = await _request(
        ctx,
        "GET",
        "/user/repos",
        params={
            "per_page": params.get("limit", 30),
            "sort": "updated",
            "affiliation": "owner,collaborator,organization_member",
        },
    )
    items = resp.json if isinstance(resp.json, list) else []
    return [
        {
            "full_name": item.get("full_name"),
            "private": item.get("private"),
            "default_branch": item.get("default_branch"),
            "updated_at": item.get("updated_at"),
        }
        for item in items
    ]


async def get_repo(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(ctx, "GET", f"/repos/{owner}/{repo}")
    item = resp.json if isinstance(resp.json, dict) else {}
    return {
        "full_name": item.get("full_name"),
        "description": item.get("description"),
        "private": item.get("private"),
        "default_branch": item.get("default_branch"),
        "open_issues": item.get("open_issues_count"),
        "stars": item.get("stargazers_count"),
        "html_url": item.get("html_url"),
    }


async def list_issues(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx,
        "GET",
        f"/repos/{owner}/{repo}/issues",
        params={
            "state": params.get("state", "open"),
            "per_page": params.get("limit", 20),
        },
    )
    items = resp.json if isinstance(resp.json, list) else []
    return [_issue(item) for item in items if not item.get("pull_request")]


async def get_issue(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx, "GET", f"/repos/{owner}/{repo}/issues/{params['number']}"
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    result = _issue(item)
    result["body"] = (item.get("body") or "")[:8000]
    return result


async def create_issue(ctx, params):
    owner, repo = _repo(ctx, params)
    body = {"title": params["title"]}
    if params.get("body"):
        body["body"] = params["body"]
    if params.get("labels"):
        labels = params["labels"]
        body["labels"] = labels if isinstance(labels, list) else [labels]
    resp = await _request(ctx, "POST", f"/repos/{owner}/{repo}/issues", body=body)
    item = resp.json if isinstance(resp.json, dict) else {}
    return {"created": True, "issue": _issue(item)}


async def comment_issue(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx,
        "POST",
        f"/repos/{owner}/{repo}/issues/{params['number']}/comments",
        body={"body": params["body"]},
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    return {"commented": True, "comment_id": item.get("id"), "html_url": item.get("html_url")}


async def list_pulls(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx,
        "GET",
        f"/repos/{owner}/{repo}/pulls",
        params={"state": params.get("state", "open"), "per_page": params.get("limit", 20)},
    )
    items = resp.json if isinstance(resp.json, list) else []
    return [
        {
            "number": item.get("number"),
            "title": item.get("title"),
            "state": item.get("state"),
            "draft": item.get("draft"),
            "user": (item.get("user") or {}).get("login"),
            "head": (item.get("head") or {}).get("ref"),
            "base": (item.get("base") or {}).get("ref"),
            "updated_at": item.get("updated_at"),
            "html_url": item.get("html_url"),
        }
        for item in items
    ]


async def get_pull(ctx, params):
    owner, repo = _repo(ctx, params)
    number = params["number"]
    resp = await _request(ctx, "GET", f"/repos/{owner}/{repo}/pulls/{number}")
    item = resp.json if isinstance(resp.json, dict) else {}
    reviews = await _request(ctx, "GET", f"/repos/{owner}/{repo}/pulls/{number}/reviews")
    sha = (item.get("head") or {}).get("sha") or ""
    check_body = {}
    if sha:
        checks = await _request(
            ctx, "GET", f"/repos/{owner}/{repo}/commits/{sha}/check-runs"
        )
        check_body = checks.json if isinstance(checks.json, dict) else {}
    return {
        "number": item.get("number"),
        "title": item.get("title"),
        "state": item.get("state"),
        "mergeable": item.get("mergeable"),
        "draft": item.get("draft"),
        "body": (item.get("body") or "")[:8000],
        "reviews": [
            {"user": (review.get("user") or {}).get("login"), "state": review.get("state")}
            for review in (reviews.json if isinstance(reviews.json, list) else [])
        ],
        "checks": [
            {"name": check.get("name"), "status": check.get("status"), "conclusion": check.get("conclusion")}
            for check in check_body.get("check_runs", [])
        ],
    }


async def list_runs(ctx, params):
    owner, repo = _repo(ctx, params)
    query = {"per_page": params.get("limit", 10)}
    if params.get("status"):
        query["status"] = params["status"]
    if params.get("branch"):
        query["branch"] = params["branch"]
    resp = await _request(ctx, "GET", f"/repos/{owner}/{repo}/actions/runs", params=query)
    body = resp.json if isinstance(resp.json, dict) else {}
    return [_run(item) for item in body.get("workflow_runs", [])]


async def get_run(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx, "GET", f"/repos/{owner}/{repo}/actions/runs/{params['run_id']}"
    )
    item = resp.json if isinstance(resp.json, dict) else {}
    result = _run(item)
    result["jobs_url"] = item.get("jobs_url")
    return result


async def run_jobs(ctx, params):
    owner, repo = _repo(ctx, params)
    resp = await _request(
        ctx,
        "GET",
        f"/repos/{owner}/{repo}/actions/runs/{params['run_id']}/jobs",
        params={"per_page": 50},
    )
    body = resp.json if isinstance(resp.json, dict) else {}
    jobs = []
    for job in body.get("jobs", []):
        jobs.append(
            {
                "id": job.get("id"),
                "name": job.get("name"),
                "status": job.get("status"),
                "conclusion": job.get("conclusion"),
                "failed_steps": [
                    step.get("name")
                    for step in job.get("steps", [])
                    if step.get("conclusion") == "failure"
                ],
            }
        )
    return jobs


async def failed_run(ctx, params):
    owner, repo = _repo(ctx, params)
    runs = await list_runs(ctx, {"repository": f"{owner}/{repo}", "status": "failure", "limit": 1})
    if not runs:
        return {"found": False}
    run = runs[0]
    jobs = await run_jobs(ctx, {"repository": f"{owner}/{repo}", "run_id": run["id"]})
    return {
        "found": True,
        "run": run,
        "failed_jobs": [job for job in jobs if job.get("conclusion") == "failure"],
    }


registry.register(
    Connector(
        id="github",
        name="GitHub",
        description="Read repositories, issues, pull requests and Actions runs; write only with approval.",
        category="developer",
        docs_url="https://docs.github.com/en/rest",
        auth_fields={"token": "Required fine-grained or classic token with the scopes you intend to use."},
        config_fields={
            "api_url": "Optional API base for GitHub Enterprise (default https://api.github.com).",
            "default_repo": "Optional default repository as owner/name.",
        },
        health=health,
        operations={
            "repos.list": Operation(
                id="repos.list",
                summary="List repositories the token can access.",
                handler=list_repos,
                params={"limit": "How many repositories to return."},
                param_types={"limit": "integer"},
            ),
            "repos.get": Operation(
                id="repos.get",
                summary="Inspect repository metadata.",
                handler=get_repo,
                params={"repository": "owner/name; defaults to the connection setting."},
            ),
            "issues.list": Operation(
                id="issues.list",
                summary="List open or closed issues.",
                handler=list_issues,
                params={
                    "repository": "owner/name; defaults to the connection setting.",
                    "state": "open, closed or all.",
                    "limit": "How many issues to return.",
                },
                param_types={"limit": "integer"},
            ),
            "issues.get": Operation(
                id="issues.get",
                summary="Get one issue with its body.",
                handler=get_issue,
                params={"repository": "owner/name.", "number": "Issue number."},
                required=("number",),
                param_types={"number": "integer"},
            ),
            "issues.create": Operation(
                id="issues.create",
                summary="Create an issue.",
                handler=create_issue,
                params={
                    "repository": "owner/name.",
                    "title": "Issue title.",
                    "body": "Issue body.",
                    "labels": "Optional label list.",
                },
                required=("title",),
                param_types={"labels": "array"},
                write=True,
                requires_approval=True,
            ),
            "issues.comment": Operation(
                id="issues.comment",
                summary="Add a comment to an issue or pull request.",
                handler=comment_issue,
                params={
                    "repository": "owner/name.",
                    "number": "Issue or PR number.",
                    "body": "Comment text.",
                },
                required=("number", "body"),
                param_types={"number": "integer"},
                write=True,
                requires_approval=True,
            ),
            "pulls.list": Operation(
                id="pulls.list",
                summary="List pull requests.",
                handler=list_pulls,
                params={
                    "repository": "owner/name.",
                    "state": "open, closed or all.",
                    "limit": "How many PRs to return.",
                },
                param_types={"limit": "integer"},
            ),
            "pulls.get": Operation(
                id="pulls.get",
                summary="Inspect a pull request, its reviews and checks.",
                handler=get_pull,
                params={"repository": "owner/name.", "number": "PR number."},
                required=("number",),
                param_types={"number": "integer"},
            ),
            "actions.runs": Operation(
                id="actions.runs",
                summary="List GitHub Actions workflow runs.",
                handler=list_runs,
                params={
                    "repository": "owner/name.",
                    "status": "Optional status filter such as failure or success.",
                    "branch": "Optional branch filter.",
                    "limit": "How many runs to return.",
                },
                param_types={"limit": "integer"},
            ),
            "actions.run": Operation(
                id="actions.run",
                summary="Get one workflow run.",
                handler=get_run,
                params={"repository": "owner/name.", "run_id": "Run id."},
                required=("run_id",),
                param_types={"run_id": "integer"},
            ),
            "actions.jobs": Operation(
                id="actions.jobs",
                summary="List jobs and failed steps for a run.",
                handler=run_jobs,
                params={"repository": "owner/name.", "run_id": "Run id."},
                required=("run_id",),
                param_types={"run_id": "integer"},
            ),
            "actions.failed": Operation(
                id="actions.failed",
                summary="Summarize the latest failed run and its failed jobs.",
                handler=failed_run,
                params={"repository": "owner/name."},
            ),
        },
    )
)
