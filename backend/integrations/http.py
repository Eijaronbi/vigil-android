import ipaddress
import socket
from dataclasses import dataclass
from urllib.parse import urljoin, urlparse

import httpx

from backend.core.errors import AppError

BLOCKED_HOSTNAMES = {"localhost", "metadata.google.internal", "metadata"}
MAX_REDIRECTS = 3


class TargetBlocked(AppError):
    def __init__(self, message: str = "That destination is not allowed."):
        super().__init__("target_blocked", message, 400)


class IntegrationHTTPError(AppError):
    def __init__(self, code: str, message: str, status_code: int = 502):
        super().__init__(code, message, status_code)


@dataclass
class HTTPResult:
    status: int
    headers: dict
    json: object | None
    text: str

    def as_dict(self) -> dict:
        return {"status": self.status, "json": self.json, "text": self.text[:4000]}


def _ip_blocked(ip: ipaddress.IPv4Address | ipaddress.IPv6Address) -> bool:
    return any(
        (
            ip.is_private,
            ip.is_loopback,
            ip.is_link_local,
            ip.is_reserved,
            ip.is_multicast,
            ip.is_unspecified,
        )
    )


def _resolve(host: str) -> list[str]:
    try:
        infos = socket.getaddrinfo(host, None)
    except OSError as exc:
        raise TargetBlocked("That host could not be resolved.") from exc
    addresses = {info[4][0] for info in infos}
    if not addresses:
        raise TargetBlocked("That host could not be resolved.")
    return sorted(addresses)


def validate_url(
    url: str,
    *,
    allow_private: bool = False,
    allowed_hosts: tuple[str, ...] = (),
    resolve: bool = True,
) -> str:
    parsed = urlparse(url)
    if parsed.scheme not in ("https", "http"):
        raise TargetBlocked("Only http and https destinations are allowed.")
    if not parsed.hostname:
        raise TargetBlocked("That URL has no host.")
    if parsed.username or parsed.password:
        raise TargetBlocked("Credentials in URLs are not allowed.")
    if parsed.scheme == "http" and not allow_private:
        raise TargetBlocked("Plain http is only allowed for explicitly local integrations.")

    host = parsed.hostname.lower().rstrip(".")
    if host in BLOCKED_HOSTNAMES and not allow_private:
        raise TargetBlocked("Local and metadata destinations are blocked.")

    if allowed_hosts:
        permitted = False
        for entry in allowed_hosts:
            entry = entry.lower().strip().rstrip(".")
            if not entry:
                continue
            if entry.startswith("*."):
                entry = entry[2:]
            if host == entry or host.endswith("." + entry):
                permitted = True
                break
        if not permitted:
            raise TargetBlocked("That host is not on the connector allowlist.")

    if not allow_private:
        try:
            literal = ipaddress.ip_address(host)
        except ValueError:
            literal = None
        if literal is not None and _ip_blocked(literal):
            raise TargetBlocked("Private and metadata IP addresses are blocked.")
        if resolve:
            for address in _resolve(host):
                if _ip_blocked(ipaddress.ip_address(address)):
                    raise TargetBlocked("That host resolves to a private address.")
    return url


def join_url(base: str, path: str) -> str:
    if not path or path.startswith("http://") or path.startswith("https://"):
        raise TargetBlocked("Operations may only use paths on the configured base URL.")
    if not path.startswith("/"):
        path = "/" + path
    return urljoin(base.rstrip("/") + "/", path.lstrip("/"))


class SafeHttpClient:
    def __init__(
        self,
        *,
        transport: httpx.AsyncBaseTransport | None = None,
        timeout: float = 20.0,
        max_bytes: int = 2_000_000,
        resolve_dns: bool = True,
    ):
        self._transport = transport
        self._timeout = timeout
        self._max_bytes = max_bytes
        self._resolve_dns = resolve_dns

    async def request(
        self,
        method: str,
        url: str,
        *,
        headers: dict | None = None,
        params: dict | None = None,
        json_body: object | None = None,
        allow_private: bool = False,
        allowed_hosts: tuple[str, ...] = (),
        resolve: bool | None = None,
    ) -> HTTPResult:
        if resolve is None:
            resolve = self._resolve_dns
        current = validate_url(
            url,
            allow_private=allow_private,
            allowed_hosts=allowed_hosts,
            resolve=resolve,
        )
        request_headers = dict(headers or {})
        for _ in range(MAX_REDIRECTS + 1):
            try:
                async with httpx.AsyncClient(
                    timeout=self._timeout,
                    follow_redirects=False,
                    transport=self._transport,
                ) as client:
                    response = await client.request(
                        method,
                        current,
                        headers=request_headers,
                        params=params,
                        json=json_body,
                    )
            except httpx.TimeoutException as exc:
                raise IntegrationHTTPError(
                    "provider_timeout", "The service did not respond in time.", 504
                ) from exc
            except httpx.HTTPError as exc:
                raise IntegrationHTTPError(
                    "provider_unreachable", "The service could not be reached.", 502
                ) from exc

            if response.status_code in (301, 302, 303, 307, 308):
                location = response.headers.get("location")
                if not location:
                    break
                current = validate_url(
                    urljoin(current, location),
                    allow_private=allow_private,
                    allowed_hosts=allowed_hosts,
                    resolve=resolve,
                )
                if response.status_code == 303:
                    method = "GET"
                    json_body = None
                continue
            return self._normalize(response)
        raise IntegrationHTTPError("provider_error", "Too many redirects from the service.")

    def _normalize(self, response: httpx.Response) -> HTTPResult:
        body = response.content
        if len(body) > self._max_bytes:
            raise IntegrationHTTPError(
                "provider_response_too_large", "The service returned too much data."
            )
        text = body.decode("utf-8", errors="replace")
        parsed: object | None = None
        content_type = response.headers.get("content-type", "")
        if "json" in content_type or text.lstrip().startswith(("{", "[")):
            try:
                parsed = response.json()
            except ValueError:
                parsed = None
        if response.status_code >= 400:
            raise self._error_for(response.status_code, parsed, text)
        return HTTPResult(
            status=response.status_code,
            headers=dict(response.headers),
            json=parsed,
            text=text,
        )

    @staticmethod
    def _error_for(status: int, parsed: object, text: str) -> IntegrationHTTPError:
        detail = ""
        if isinstance(parsed, dict):
            message = parsed.get("message") or parsed.get("error")
            if isinstance(message, dict):
                message = message.get("message")
            if message:
                detail = str(message)[:200]
        if not detail:
            detail = text.strip()[:200]
        if status == 401:
            return IntegrationHTTPError("auth_failed", "The service rejected the credentials.", 401)
        if status == 403:
            return IntegrationHTTPError("forbidden", "The service denied this operation.", 403)
        if status == 404:
            return IntegrationHTTPError("not_found", "The requested resource was not found.", 404)
        if status == 429:
            return IntegrationHTTPError("rate_limited", "The service rate-limited this request.", 429)
        return IntegrationHTTPError(
            "provider_error",
            f"The service returned HTTP {status}." + (f" {detail}" if detail else ""),
            502,
        )
