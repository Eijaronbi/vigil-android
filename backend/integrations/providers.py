import json
from collections.abc import AsyncIterator

import httpx

from backend.core.errors import AppError


class OpenAIProvider:
    def __init__(
        self,
        *,
        api_key: str,
        base_url: str = "https://api.openai.com/v1",
        model: str = "gpt-4o-mini",
        timeout: float = 60.0,
        transport: httpx.AsyncBaseTransport | None = None,
    ):
        self.api_key = api_key
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout
        self.transport = transport

    @property
    def configured(self) -> bool:
        return bool(self.api_key)

    def _headers(self) -> dict:
        return {
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        }

    def _body(self, messages, *, tools, tool_choice, response_format, model, temperature, max_tokens, stream):
        body = {"model": model or self.model, "messages": messages}
        if tools:
            body["tools"] = tools
        if tool_choice:
            body["tool_choice"] = tool_choice
        if response_format:
            body["response_format"] = {"type": response_format}
        if temperature is not None:
            body["temperature"] = temperature
        if max_tokens is not None:
            body["max_tokens"] = max_tokens
        if stream:
            body["stream"] = True
        return body

    async def complete(
        self,
        messages: list[dict],
        *,
        tools: list | None = None,
        tool_choice: str | None = None,
        response_format: str | None = None,
        model: str | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> dict:
        if not self.configured:
            raise AppError("config_error", "OpenAI is not configured.", 503)
        body = self._body(
            messages,
            tools=tools,
            tool_choice=tool_choice,
            response_format=response_format,
            model=model,
            temperature=temperature,
            max_tokens=max_tokens,
            stream=False,
        )
        try:
            async with httpx.AsyncClient(timeout=self.timeout, transport=self.transport) as client:
                resp = await client.post(
                    f"{self.base_url}/chat/completions", headers=self._headers(), json=body
                )
        except httpx.TimeoutException as exc:
            raise AppError("provider_timeout", "OpenAI did not respond in time.", 504) from exc
        except httpx.HTTPError as exc:
            raise AppError("provider_unreachable", "OpenAI could not be reached.", 502) from exc
        if resp.status_code == 401:
            raise AppError("auth_failed", "OpenAI rejected the API key.", 401)
        if resp.status_code == 429:
            raise AppError("rate_limited", "OpenAI rate-limited the request.", 429)
        if resp.status_code >= 400:
            raise AppError("provider_error", f"OpenAI returned HTTP {resp.status_code}.", 502)
        return resp.json()

    async def stream(
        self,
        messages: list[dict],
        *,
        model: str | None = None,
        tools: list | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> AsyncIterator[str]:
        if not self.configured:
            raise AppError("config_error", "OpenAI is not configured.", 503)
        body = self._body(
            messages,
            tools=tools,
            tool_choice=None,
            response_format=None,
            model=model,
            temperature=temperature,
            max_tokens=max_tokens,
            stream=True,
        )
        try:
            async with httpx.AsyncClient(timeout=self.timeout, transport=self.transport) as client:
                async with client.stream(
                    "POST",
                    f"{self.base_url}/chat/completions",
                    headers=self._headers(),
                    json=body,
                ) as resp:
                    if resp.status_code == 401:
                        raise AppError("auth_failed", "OpenAI rejected the API key.", 401)
                    if resp.status_code == 429:
                        raise AppError("rate_limited", "OpenAI rate-limited the request.", 429)
                    if resp.status_code >= 400:
                        raise AppError("provider_error", f"OpenAI returned HTTP {resp.status_code}.", 502)
                    async for line in resp.aiter_lines():
                        if not line.startswith("data:"):
                            continue
                        data = line[5:].strip()
                        if data == "[DONE]":
                            break
                        try:
                            payload = json.loads(data)
                        except json.JSONDecodeError:
                            continue
                        choices = payload.get("choices") or []
                        if not choices:
                            continue
                        delta = choices[0].get("delta") or {}
                        content = delta.get("content")
                        if content:
                            yield content
        except httpx.TimeoutException as exc:
            raise AppError("provider_timeout", "OpenAI did not respond in time.", 504) from exc
        except httpx.HTTPError as exc:
            raise AppError("provider_unreachable", "OpenAI could not be reached.", 502) from exc
