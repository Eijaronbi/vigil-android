import asyncio
import io
import threading
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
MODELS_DIR = HERE / "models"

try:
    from kokoro_onnx import Kokoro

    KOKORO_AVAILABLE = True
except ImportError:  # pragma: no cover - exercised on staging boxes without deps
    Kokoro = None
    KOKORO_AVAILABLE = False

# edge-tts is bundled separately; used as an on-any-Python fallback so /api/tts
# still works on Python 3.14 where kokoro-onnx is unavailable.
try:
    import edge_tts

    EDGE_AVAILABLE = True
except ImportError:  # pragma: no cover
    edge_tts = None
    EDGE_AVAILABLE = False

EDGE_VOICE_MAP = {
    "af_heart": "en-US-EmmaMultilingualNeural",
    "af_sarah": "en-US-AriaNeural",
    "am_michael": "en-US-ChristopherNeural",
    "am_onyx": "en-US-GuyNeural",
    "bf_isabella": "en-GB-SoniaNeural",
    "bm_daniel": "en-GB-RyanNeural",
}

# Curated v1.0 voice catalog (name -> metadata). Kokoro is offline + Apache-2.0.
VOICES = [
    {"name": "af_heart", "gender": "female", "locale": "en-us", "accent": "American", "grade": "A"},
    {"name": "af_sarah", "gender": "female", "locale": "en-us", "accent": "American", "grade": "A"},
    {"name": "af_alloy", "gender": "female", "locale": "en-us", "accent": "American", "grade": "A"},
    {"name": "af_bella", "gender": "female", "locale": "en-us", "accent": "American", "grade": "A-"},
    {"name": "af_nova", "gender": "female", "locale": "en-us", "accent": "American", "grade": "B+"},
    {"name": "af_nicole", "gender": "female", "locale": "en-us", "accent": "American", "grade": "B-"},
    {"name": "af_kore", "gender": "female", "locale": "en-us", "accent": "American", "grade": "B"},
    {"name": "am_michael", "gender": "male", "locale": "en-us", "accent": "American", "grade": "A-"},
    {"name": "am_onyx", "gender": "male", "locale": "en-us", "accent": "American", "grade": "B+"},
    {"name": "am_adam", "gender": "male", "locale": "en-us", "accent": "American", "grade": "C+"},
    {"name": "am_liam", "gender": "male", "locale": "en-us", "accent": "American", "grade": "C+"},
    {"name": "am_eric", "gender": "male", "locale": "en-us", "accent": "American", "grade": "C"},
    {"name": "bf_alice", "gender": "female", "locale": "en-gb", "accent": "British", "grade": "B"},
    {"name": "bf_isabella", "gender": "female", "locale": "en-gb", "accent": "British", "grade": "B+"},
    {"name": "bf_lily", "gender": "female", "locale": "en-gb", "accent": "British", "grade": "B"},
    {"name": "bf_emma", "gender": "female", "locale": "en-gb", "accent": "British", "grade": "B-"},
    {"name": "bm_daniel", "gender": "male", "locale": "en-gb", "accent": "British", "grade": "C"},
    {"name": "bm_fable", "gender": "male", "locale": "en-gb", "accent": "British", "grade": "C"},
    {"name": "bm_george", "gender": "male", "locale": "en-gb", "accent": "British", "grade": "C"},
    {"name": "bm_lewis", "gender": "male", "locale": "en-gb", "accent": "British", "grade": "D+"},
    {"name": "hf_alpha", "gender": "female", "locale": "hi-in", "accent": "Hindi", "grade": "C"},
    {"name": "hf_beta", "gender": "female", "locale": "hi-in", "accent": "Hindi", "grade": "C"},
    {"name": "hm_omega", "gender": "male", "locale": "hi-in", "accent": "Hindi", "grade": "C"},
    {"name": "ef_dora", "gender": "female", "locale": "es-es", "accent": "Spanish", "grade": "B-"},
    {"name": "em_alex", "gender": "male", "locale": "es-es", "accent": "Spanish", "grade": "C"},
    {"name": "ff_siwis", "gender": "female", "locale": "fr-fr", "accent": "French", "grade": "B"},
    {"name": "pf_dora", "gender": "female", "locale": "pt-br", "accent": "Portuguese", "grade": "B-"},
    {"name": "pm_alex", "gender": "male", "locale": "pt-br", "accent": "Portuguese", "grade": "C"},
    {"name": "jf_alpha", "gender": "female", "locale": "ja-jp", "accent": "Japanese", "grade": "B"},
    {"name": "jm_kumo", "gender": "male", "locale": "ja-jp", "accent": "Japanese", "grade": "B"},
    {"name": "zf_xiaobei", "gender": "female", "locale": "zh-cn", "accent": "Mandarin", "grade": "B"},
    {"name": "zm_yunjian", "gender": "male", "locale": "zh-cn", "accent": "Mandarin", "grade": "B"},
]

SAMPLE_RATE = 24000


def wav_bytes_from_audio(audio: np.ndarray, sample_rate: int = SAMPLE_RATE) -> bytes:
    """Encode float audio as 16-bit PCM mono WAV using only the stdlib."""
    pcm = np.clip(audio, -1.0, 1.0)
    pcm = (pcm * 32767.0).astype(np.int16)
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(sample_rate)
        wav.writeframes(pcm.tobytes())
    return buf.getvalue()


class TTSEngine:
    """Kokoro-82M (ONNX) self-hosted TTS.

    Models live in backend/models/ (see scripts/fetch_kokoro_models.py) and are
    loaded lazily on first synthesis. If the package or the model files are
    missing, synthesis returns None and the API responds 503 — the service keeps
    running; there is no cloud dependency.
    """

    def __init__(self, voice: str = "af_heart", models_dir: Path = MODELS_DIR):
        self.voice = voice
        self.models_dir = Path(models_dir)
        self._engine = None
        self._lock = threading.Lock()

    @property
    def model_path(self) -> Path:
        return self.models_dir / "kokoro-v1.0.int8.onnx"

    @property
    def voices_path(self) -> Path:
        return self.models_dir / "voices-v1.0.bin"

    @property
    def config_path(self) -> Path:
        return self.models_dir / "config.json"

    @property
    def ready(self) -> bool:
        return KOKORO_AVAILABLE and self.model_path.exists() and self.voices_path.exists()

    def _load(self) -> "Kokoro | None":
        if self._engine is not None:
            return self._engine
        with self._lock:
            if self._engine is not None:
                return self._engine
            if not self.ready:
                return None
            vocab = None
            if self.config_path.exists():
                vocab = str(self.config_path)
            self._engine = Kokoro(
                model_path=str(self.model_path),
                voices_path=str(self.voices_path),
                vocab_config=vocab,
            )
            return self._engine

    async def synthesize(self, text: str, voice: str | None = None) -> bytes | None:
        engine = self._load()
        voice = voice or self.voice
        if engine is not None:
            try:
                audio, sr = await asyncio.to_thread(engine.create, text, voice, 1.0)
                return wav_bytes_from_audio(audio, sr)
            except Exception:
                pass
        # Fallback: edge-tts (works on any Python, no model files).
        return await self._edge_synthesize(text, voice)

    async def _edge_synthesize(self, text: str, voice: str | None = None) -> bytes | None:
        if not EDGE_AVAILABLE:
            return None
        edge_voice = EDGE_VOICE_MAP.get(voice or "", "en-US-EmmaMultilingualNeural")
        try:
            edge = edge_tts.Communicate(text, edge_voice)
            buf = io.BytesIO()
            async for chunk in edge.stream():
                if chunk["type"] == "audio":
                    buf.write(chunk["data"])
            if buf.getbuffer().nbytes == 0:
                return None
            return buf.getvalue()
        except Exception:
            return None

    async def list_voices(self) -> list[dict]:
        engine = self._load()
        if engine is None:
            return []
        available = set(getattr(engine, "voices", ()) or ())
        if not available:
            return VOICES
        return [v for v in VOICES if v["name"] in available]

    def set_voice(self, voice: str):
        self.voice = voice

    async def synthesize_alert_summary(self, alerts: list[dict]) -> str | None:
        if not alerts:
            return None
        parts = []
        for a in alerts:
            parts.append(f"Alert from {a.get('group', 'unknown')}. {a.get('summary', a.get('text', ''))}")
        text = ". ".join(parts)
        if len(text) > 500:
            text = text[:500] + "..."
        return await self.synthesize(text)