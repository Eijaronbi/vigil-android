"""RSS/Atom feed watcher for VIGIL — stdlib only (no feedparser dependency).

Polls one or more feed URLs and emits new items as messages via a callback, so
the backend can classify and broadcast them like any other source.
"""

import asyncio
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

import httpx

NS = {
    "atom": "http://www.w3.org/2005/Atom",
    "dc": "http://purl.org/dc/elements/1.1/",
    "content": "http://purl.org/rss/1.0/modules/content/",
}


def _strip_ns(tag: str) -> str:
    return tag.split("}", 1)[1] if "}" in tag else tag


def parse_feed(xml_text: str) -> list[dict]:
    """Parse RSS 2.0 / RSS 1.0 / Atom XML into a list of item dicts."""
    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError:
        return []
    items: list[dict] = []

    if root.tag.endswith("feed"):  # Atom
        for entry in root.findall("atom:entry", NS):
            title = _text(entry, "atom:title", NS)
            link = _attr(entry, "atom:link", "href", NS)
            summary = _text(entry, "atom:summary", NS) or _text(entry, "atom:content", NS)
            published = _text(entry, "atom:published", NS) or _text(entry, "atom:updated", NS)
            items.append(_item(title, link, summary, published))
    else:  # RSS 2.0 / 1.0
        for item in root.iter("item"):
            title = _text(item, "title", {})
            link = _text(item, "link", {})
            summary = _text(item, "description", {}) or _text(item, "content:encoded", NS)
            published = _text(item, "pubDate", {}) or _text(item, "dc:date", NS)
            items.append(_item(title, link, summary, published))
    return items


def _item(title, link, summary, published):
    return {
        "source": "rss",
        "sender": "rss",
        "group_name": "RSS",
        "text": f"{title or ''} — {summary or ''}".strip(" —")[:2000],
        "timestamp": published or datetime.now(timezone.utc).isoformat(),
        "url": link or "",
        "title": title or "",
    }


def _text(el, path, ns):
    found = el.find(path, ns)
    return (found.text or "").strip() if found is not None and found.text else ""


def _attr(el, path, attr, ns):
    found = el.find(path, ns)
    return (found.get(attr) or "").strip() if found is not None else ""


class RssWatcher:
    def __init__(self, urls: list[str], on_item=None, poll_interval: int = 900):
        self.urls = urls
        self.on_item = on_item
        self.poll_interval = poll_interval
        self._seen: set[str] = set()
        self._task: asyncio.Task | None = None
        self._running = False

    async def start(self):
        self._running = True
        self._task = asyncio.create_task(self._loop())

    async def stop(self):
        self._running = False
        if self._task:
            self._task.cancel()
            self._task = None

    async def _loop(self):
        while self._running:
            try:
                for url in self.urls:
                    try:
                        await self._poll(url)
                    except Exception:
                        pass
            except Exception:
                pass
            await asyncio.sleep(self.poll_interval)

    async def _poll(self, url: str):
        async with httpx.AsyncClient(timeout=20, follow_redirects=True) as client:
            resp = await client.get(url)
            if resp.status_code != 200:
                return
        items = parse_feed(resp.text)
        for it in items:
            key = it.get("url") or it.get("title") or it["text"][:80]
            if key in self._seen:
                continue
            self._seen.add(key)
            if self.on_item:
                try:
                    await self.on_item(it)
                except Exception:
                    pass