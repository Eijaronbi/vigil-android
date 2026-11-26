"""Dependency-free Prometheus metrics for the Vigil API.

Exposes request counters, latency histograms and build info in the Prometheus
text exposition format at ``/metrics``. Labels use the *route template*
(``/api/messages/{message_id}``) rather than the raw path so cardinality stays
bounded no matter how many ids clients request.
"""

from __future__ import annotations

import threading
import time
from collections import defaultdict

_VERSION = "2.0.0"
_BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0)
_MAX_SERIES = 5000

_lock = threading.Lock()
_requests: dict[tuple[str, str, str], int] = defaultdict(int)
_durations: dict[tuple[str, str], list[float]] = defaultdict(list)
_inflight = 0
_rejections = 0
_started_at = time.time()


def route_label(request) -> str:
    route = request.scope.get("route")
    path = getattr(route, "path", None)
    if path:
        return path
    raw = request.url.path
    return raw if len(raw) <= 64 else raw[:64]


def observe(method: str, route: str, status: int, duration_seconds: float) -> None:
    global _inflight
    with _lock:
        _inflight = max(0, _inflight - 1)
        key = (method, route, str(status))
        if len(_requests) < _MAX_SERIES or key in _requests:
            _requests[key] += 1
        dkey = (method, route)
        if len(_durations) < _MAX_SERIES or dkey in _durations:
            values = _durations[dkey]
            values.append(duration_seconds)
            if len(values) > 20000:
                del values[: len(values) - 20000]


def begin_request() -> None:
    global _inflight
    with _lock:
        _inflight += 1


def record_rate_limit_rejection() -> None:
    global _rejections
    with _lock:
        _rejections += 1


def render() -> str:
    with _lock:
        requests = dict(_requests)
        durations = {k: list(v) for k, v in _durations.items()}
        inflight = _inflight
        rejections = _rejections
        uptime = time.time() - _started_at

    lines: list[str] = []
    lines.append("# HELP vigil_build_info Build information for the running service.")
    lines.append("# TYPE vigil_build_info gauge")
    lines.append(f'vigil_build_info{{version="{_VERSION}"}} 1')
    lines.append("# HELP vigil_uptime_seconds Process uptime in seconds.")
    lines.append("# TYPE vigil_uptime_seconds gauge")
    lines.append(f"vigil_uptime_seconds {uptime:.3f}")
    lines.append("# HELP vigil_http_inflight_requests In-flight HTTP requests.")
    lines.append("# TYPE vigil_http_inflight_requests gauge")
    lines.append(f"vigil_http_inflight_requests {inflight}")
    lines.append("# HELP vigil_rate_limit_rejections_total Requests rejected by the rate limiter.")
    lines.append("# TYPE vigil_rate_limit_rejections_total counter")
    lines.append(f"vigil_rate_limit_rejections_total {rejections}")
    lines.append("# HELP vigil_http_requests_total Total HTTP requests by route and status.")
    lines.append("# TYPE vigil_http_requests_total counter")
    for (method, route, status), count in sorted(requests.items()):
        lines.append(
            f'vigil_http_requests_total{{method="{method}",route="{route}",status="{status}"}} {count}'
        )
    lines.append("# HELP vigil_http_request_duration_seconds HTTP request latency.")
    lines.append("# TYPE vigil_http_request_duration_seconds histogram")
    for (method, route), values in sorted(durations.items()):
        labels = f'method="{method}",route="{route}"'
        cumulative = 0
        for bucket in _BUCKETS:
            cumulative = sum(1 for v in values if v <= bucket)
            lines.append(
                f'vigil_http_request_duration_seconds_bucket{{{labels},le="{bucket}"}} {cumulative}'
            )
        lines.append(
            f'vigil_http_request_duration_seconds_bucket{{{labels},le="+Inf"}} {len(values)}'
        )
        lines.append(
            f"vigil_http_request_duration_seconds_sum{{{labels}}} {sum(values):.6f}"
        )
        lines.append(f"vigil_http_request_duration_seconds_count{{{labels}}} {len(values)}")
    return "\n".join(lines) + "\n"
