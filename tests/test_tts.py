"""Tests for the Kokoro-backed TTSEngine that do not require onnxruntime or
the downloaded model files."""

import sys
from pathlib import Path

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from backend import tts  # noqa: E402


def test_voice_catalog_has_required_voices():
    names = {v["name"] for v in tts.VOICES}
    for required in ("af_heart", "af_bella", "af_nicole", "bf_emma", "bm_george", "hf_alpha"):
        assert required in names
    # Every entry carries the fields the /api/tts/voices endpoint groups on.
    for v in tts.VOICES:
        assert set(v) >= {"name", "gender", "locale", "accent", "grade"}
        assert v["locale"] in {"en-us", "en-gb", "hi-in", "es-es", "fr-fr", "pt-br", "ja-jp", "zh-cn"}


def test_wav_encoder_produces_valid_header():
    audio = np.linspace(-1.0, 1.0, 1000, dtype=np.float32)
    data = tts.wav_bytes_from_audio(audio)
    assert data[:4] == b"RIFF"
    assert data[8:12] == b"WAVE"
    assert data[20:22] == b"\x01\x00"  # PCM
    assert data[22:24] == b"\x01\x00"  # mono
    frame_rate = int.from_bytes(data[24:28], "little")
    assert frame_rate == tts.SAMPLE_RATE


def test_engine_is_gracefully_unavailable_without_models():
    engine = tts.TTSEngine(voice="af_heart")
    assert engine.voice == "af_heart"
    # Without kokoro-onnx installed and no model files this must not raise.
    assert engine.ready is False


@pytest.mark.asyncio
async def test_synthesize_returns_none_when_not_ready(monkeypatch):
    engine = tts.TTSEngine()
    # The engine falls back to edge-tts when Kokoro is unavailable. To keep this
    # a dependency-free unit test, force the edge fallback to be unavailable too,
    # so synthesize must return None (no crash) when nothing is ready.
    monkeypatch.setattr(tts, "EDGE_AVAILABLE", False)
    monkeypatch.setattr(tts, "KOKORO_AVAILABLE", False)
    assert await engine.synthesize("hello") is None
    assert await engine.list_voices() == []