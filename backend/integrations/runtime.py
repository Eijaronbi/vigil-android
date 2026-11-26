import httpx

_transport: httpx.AsyncBaseTransport | None = None
_resolve_dns = True


def set_transport(transport: httpx.AsyncBaseTransport | None, *, resolve_dns: bool = False) -> None:
    global _transport, _resolve_dns
    _transport = transport
    _resolve_dns = resolve_dns


def reset_transport() -> None:
    set_transport(None, resolve_dns=True)


def transport() -> httpx.AsyncBaseTransport | None:
    return _transport


def resolve_dns() -> bool:
    return _resolve_dns
