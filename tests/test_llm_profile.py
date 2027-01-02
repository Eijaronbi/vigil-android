import httpx
from unittest.mock import patch
import pytest
from backend.config import Settings
from backend.routers import chat, voice
from backend.assistant_policy import POLICY, VERSION


@pytest.fixture
def profile(monkeypatch):
    for name, value in {
        'NVIDIA_API_KEY': 'fixture', 'VIGIL_LLM_PROVIDER': 'nvidia',
        'VIGIL_LLM_MODEL': 'qwen/qwen4-35b-a3b',
        'VIGIL_LLM_BASE_URL': 'https://integrate.api.nvidia.com/v1/',
    }.items():
        monkeypatch.setenv(name, value)
    cfg = Settings(_env_file=None, groq_api_key='fallback', openai_api_key='other')
    for module in (voice, chat):
        monkeypatch.setattr(module, 'settings', cfg)
    monkeypatch.setattr(chat, 'LLM_PROVIDERS', None)
    return cfg


def test_primary_and_fallbacks(profile):
    for providers in (chat._get_providers(), voice._providers()):
        assert providers[0]['model'] == profile.vigil_llm_model
        assert providers[0]['base_url'] == 'https://integrate.api.nvidia.com/v1'
        assert 'groq' in [p['name'] for p in providers[1:]]
    assert profile.scoring_chain('groq')[0]['model'] == profile.vigil_llm_model


@pytest.mark.parametrize('field', ['vigil_llm_provider', 'vigil_llm_model', 'vigil_llm_base_url', 'nvidia_api_key'])
def test_incomplete_profile(profile, field):
    setattr(profile, field, '')
    assert profile.preferred_llm() is None
    assert 'groq' in [p['name'] for p in voice._providers()]


def test_wrong_origin(profile):
    profile.vigil_llm_base_url = 'https://integrate.api.nvidia.com.invalid/v1'
    assert profile.preferred_llm() is None


async def test_http_failover(profile):
    with patch('httpx.AsyncClient.post') as post:
        post.side_effect = [httpx.Response(503), httpx.Response(200, json={'choices': [{'message': {'content': 'ok'}}]})]
        result = await chat._call_llm([{'role': 'user', 'content': 'test'}])
        assert result['choices'][0]['message']['content'] == 'ok'
        first, second = post.call_args_list
        assert first.args[0] == 'https://integrate.api.nvidia.com/v1/chat/completions'
        assert first.kwargs['json']['model'] == profile.vigil_llm_model
        assert second.kwargs['json']['model'] == profile.nvidia_fast_model


def test_policy_is_shared():
    assert VERSION in POLICY
    for prompt in (chat.SYSTEM_PROMPT, voice.AGENT_SYSTEM_PROMPT):
        assert POLICY in prompt
        for word in ('Connectors', 'Voice UI', 'overlay', 'locked', 'P2P', 'Remote PC'):
            assert word in prompt


async def test_stream_fallback(profile, monkeypatch):
    seen = []

    async def stream(self, messages):
        seen.append(self.model)
        if len(seen) == 2:
            yield 'ok'

    monkeypatch.setattr(chat.OpenAIProvider, 'stream', stream)
    assert [part async for part in chat._stream_with_fallback([])] == ['ok']
    assert seen == [profile.vigil_llm_model, profile.nvidia_fast_model]


async def test_auto_reply_fallback(profile, monkeypatch):
    from backend.routers import sources
    monkeypatch.setattr(sources, 'settings', profile)
    with patch('httpx.AsyncClient.post') as post:
        post.side_effect = [httpx.ReadTimeout('timeout'), httpx.Response(
            200, request=httpx.Request('POST', 'https://example.invalid'),
            json={'choices': [{'message': {'content': 'ok'}}]})]
        assert await sources._generate_reply('hi', 'user', 'group', 'telegram') == 'ok'
        assert post.call_args_list[0].kwargs['json']['model'] == profile.vigil_llm_model
