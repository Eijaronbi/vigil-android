"""Probe just the selected profile: no fallback can mask a wrong model."""
import httpx
from backend.config import settings

cfg = settings.preferred_llm()
if not cfg:
    raise SystemExit('Invalid NVIDIA profile; check provider, model and allowed base URL')
try:
    response = httpx.post(cfg['base_url'] + '/chat/completions',
                          headers={'Authorization': 'Bearer ' + cfg['api_key']},
                          json={'model': cfg['model'], 'max_tokens': 128,
                                'messages': [{'role': 'user', 'content': 'Reply with OK only.'}]},
                          timeout=60)
    if response.status_code != 200:
        raise SystemExit(f'::error::NVIDIA returned HTTP {response.status_code}')
    if not response.json()['choices'][0]['message']['content'].strip():
        raise SystemExit('::error::Empty completion')
except Exception as exc:
    raise SystemExit(f'::error::NVIDIA probe failed: {type(exc).__name__}') from None
