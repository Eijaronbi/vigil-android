import asyncio
import json
import re
import time

import httpx


def clean_model_json(raw: str) -> str:
    """Return the first JSON object in a model response, with any reasoning
    (<think>…</think>, reasoning_content, prose) stripped. Robust to MiniMax-M3
    and other reasoning models that wrap their answer."""
    text = raw or ""
    # Strip <think>...</think> blocks.
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL)
    text = re.sub(r"```(?:json)?\s*|\s*```", "", text)
    # Find the outermost JSON object.
    start = text.find("{")
    if start == -1:
        return text.strip()
    depth = 0
    for i in range(start, len(text)):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[start : i + 1]
    return text[start:].strip()


# Process-wide token-bucket rate limiter for LLM calls (GMI / MiniMax / Groq /
# OpenRouter) so a flood of incoming messages can't trigger 429s and force
# the provider to throttle the key. Defaults to 30 requests per 60s — safely
# below MiniMax-M3 and Groq free-tier per-minute caps.
class _AsyncRateLimiter:
    def __init__(self, max_calls: int = 30, period: float = 60.0):
        self._max_calls = max_calls
        self._period = period
        self._timestamps: list[float] = []
        self._lock = asyncio.Lock()

    async def acquire(self) -> None:
        async with self._lock:
            now = time.monotonic()
            cutoff = now - self._period
            self._timestamps = [t for t in self._timestamps if t > cutoff]
            if len(self._timestamps) >= self._max_calls:
                sleep_for = self._period - (now - self._timestamps[0])
                if sleep_for > 0:
                    await asyncio.sleep(sleep_for)
                    now = time.monotonic()
                    cutoff = now - self._period
                    self._timestamps = [t for t in self._timestamps if t > cutoff]
            self._timestamps.append(now)


_llm_limiter = _AsyncRateLimiter(max_calls=30, period=60.0)


class LLMScorer:
    def __init__(self, api_key: str, model: str = "qwen/qwen3.8-27b", base_url: str | None = None):
        self.api_key = api_key
        self.model = model
        self.base_url = base_url or "https://api.groq.com/openai/v1"

    @property
    def api_url(self) -> str:
        return f"{self.base_url.rstrip('/')}/chat/completions"

    async def score(
        self,
        text: str,
        sender: str,
        group_name: str,
        sender_rules: list | None = None,
        keyword_matches: list | None = None,
        providers: list[dict] | None = None,
    ) -> dict:
        # If a provider list is given, try each in order until one succeeds
        # (real runtime failover). Otherwise use the single configured provider.
        if providers:
            last_err = None
            for p in providers:
                self.api_key = p.get("key", self.api_key)
                self.model = p.get("model", self.model)
                self.base_url = p.get("url", self.base_url)
                result = await self._score_once(
                    text, sender, group_name, sender_rules, keyword_matches
                )
                if result.get("error") is None:
                    return result
                last_err = result.get("error")
            return {"score": 0, "summary": text[:100], "error": last_err}

        return await self._score_once(
            text, sender, group_name, sender_rules, keyword_matches
        )

    async def _score_once(self, text, sender, group_name, sender_rules, keyword_matches) -> dict:
        context = (
            f"Message from {sender} in {group_name}:\n"
            f"Text: {text}\n"
        )
        if sender_rules:
            context += f"Sender rules: {sender_rules}\n"
        if keyword_matches:
            context += f"Keyword matches: {keyword_matches}\n"

        system_prompt = (
            "You are a message importance classifier. "
            "Rate the importance of the following message on a scale of 0-10. "
            "Respond in JSON with keys: importance (integer 0-10), "
            "summary (one-sentence summary), reason (brief explanation)."
        )

        try:
            # Cap rate so a flood of incoming messages can't trigger provider
            # 429s and force-throttle our key. The limiter sleeps until the
            # next allowed slot, which guarantees the call will run cleanly.
            await _llm_limiter.acquire()
            async with httpx.AsyncClient() as client:
                response = await client.post(
                    self.api_url,
                    headers={
                        "Authorization": f"Bearer {self.api_key}",
                        "Content-Type": "application/json",
                    },
                    json={
                        "model": self.model,
                        "messages": [
                            {"role": "system", "content": system_prompt},
                            {"role": "user", "content": context},
                        ],
                    },
                    timeout=30,
                )

            if response.status_code != 200:
                return {
                    "score": 0,
                    "summary": text[:100],
                    "error": f"API returned status {response.status_code}",
                }

            data = response.json()
            content = data["choices"][0]["message"]["content"]
            # DeepSeek/M3-style reasoning models may wrap/prefix output with
            # <think>...</think> or reasoning_content. Strip those before parsing.
            parsed = json.loads(clean_model_json(content))

            importance = int(parsed.get("importance", 0))
            importance = max(0, min(10, importance))

            return {
                "score": importance,
                "summary": str(parsed.get("summary", text[:100])),
                "reason": str(parsed.get("reason", "")),
            }

        except Exception as e:
            return {
                "score": 0,
                "summary": text[:100],
                "error": str(e),
            }

