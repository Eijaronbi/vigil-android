from datetime import datetime
from unittest.mock import AsyncMock, MagicMock, patch

import httpx
import pytest

from backend.watchers.twitter_watcher import TwitterWatcher


@pytest.fixture
def watcher():
    return TwitterWatcher()


def _result_html(username: str, post_id: str, snippet: str) -> str:
    return (
        '<div class="result">'
        f'<a rel="nofollow" class="result__a" href="https://x.com/{username}/status/{post_id}">'
        f"{username} on X</a>"
        f'<a class="result__snippet" href="https://x.com/{username}/status/{post_id}">{snippet}</a>'
        "</div>"
    )


def _respond_for_username(mock_resp: httpx.Response, html: str):
    async def _handler(*args, **kwargs):
        query = kwargs.get("data", {}).get("q", "")
        username = query.replace("site:x.com ", "") if query else "user"
        if username in html:
            return mock_resp
        resp = MagicMock(spec=httpx.Response)
        resp.status_code = 200
        resp.text = _result_html(username, "111", "Post")
        return resp

    return _handler


@pytest.mark.asyncio
async def test_poll_returns_posts(watcher):
    html = _result_html("elonmusk", "1234567890123", "First tweet") + _result_html(
        "elonmusk", "1234567890124", "Second tweet"
    )
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 200
    mock_resp.text = html

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.return_value = mock_resp
        posts = await watcher.poll("elonmusk")

    assert len(posts) == 2
    assert posts[0]["source"] == "twitter"
    assert posts[0]["sender"] == "@elonmusk"
    assert posts[0]["group_name"] == "Twitter/elonmusk"
    assert posts[0]["text"] == "First tweet"
    assert posts[0]["post_id"] == "1234567890123"
    assert posts[0]["url"] == "https://x.com/elonmusk/status/1234567890123"
    assert posts[1]["text"] == "Second tweet"
    assert isinstance(posts[0]["timestamp"], datetime)
    mock_post.assert_awaited_once()
    assert mock_post.await_args.kwargs["data"]["q"] == "site:x.com elonmusk"


@pytest.mark.asyncio
async def test_poll_skips_duplicates(watcher):
    html = _result_html("user1", "555", "Duplicate")
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 200
    mock_resp.text = html

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.return_value = mock_resp
        posts1 = await watcher.poll("user1")
        posts2 = await watcher.poll("user1")

    assert len(posts1) == 1
    assert len(posts2) == 0


@pytest.mark.asyncio
async def test_poll_separates_usernames(watcher):
    html = _result_html("alice", "111", "Post")
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 200
    mock_resp.text = html

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.side_effect = _respond_for_username(mock_resp, html)
        posts_a = await watcher.poll("alice")
        posts_b = await watcher.poll("bob")

    assert len(posts_a) == 1
    assert len(posts_b) == 1
    assert posts_a[0]["group_name"] == "Twitter/alice"
    assert posts_b[0]["group_name"] == "Twitter/bob"


@pytest.mark.asyncio
async def test_poll_404_returns_empty(watcher):
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 404

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.return_value = mock_resp
        posts = await watcher.poll("nonexistent")

    assert posts == []


@pytest.mark.asyncio
async def test_poll_timeout_returns_empty(watcher):
    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.side_effect = httpx.TimeoutException("timeout", request=None)
        posts = await watcher.poll("user")

    assert posts == []


@pytest.mark.asyncio
async def test_poll_http_error_returns_empty(watcher):
    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.side_effect = httpx.HTTPStatusError(
            "error", request=MagicMock(), response=MagicMock()
        )
        posts = await watcher.poll("user")

    assert posts == []


@pytest.mark.asyncio
async def test_poll_request_error_returns_empty(watcher):
    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.side_effect = httpx.RequestError("error", request=MagicMock())
        posts = await watcher.poll("user")

    assert posts == []


@pytest.mark.asyncio
async def test_poll_skips_empty_snippet_lines(watcher):
    html = _result_html("user", "777", "") + _result_html("user", "888", "Real post")
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 200
    mock_resp.text = html

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.return_value = mock_resp
        posts = await watcher.poll("user")

    assert len(posts) == 1
    assert posts[0]["text"] == "Real post"


@pytest.mark.asyncio
async def test_poll_unescapes_html_entities(watcher):
    html = _result_html("user", "999", "Hello &amp; welcome")
    mock_resp = MagicMock(spec=httpx.Response)
    mock_resp.status_code = 200
    mock_resp.text = html

    with patch("httpx.AsyncClient.post", new_callable=AsyncMock) as mock_post:
        mock_post.return_value = mock_resp
        posts = await watcher.poll("user")

    assert len(posts) == 1
    assert posts[0]["text"] == "Hello & welcome"
