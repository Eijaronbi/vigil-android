# Changelog

All notable changes to VigilPC are recorded here. This project follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and intends to use semantic
versioning. Historical releases before this file existed are summarised from the
repository status notes and are not retroactively invented.

## [0.3.2] - 2026-10-24

### Added
- LISTEN is now push-to-talk: click it, speak, and the command transcribes and
  executes automatically — no wake word, no Send button. Block-based
  endpointing stops at ~0.9 s of silence (`Mic.record_until_silence`).
- Microphone preflight popup on LISTEN: if the mic is unavailable or captures
  silence it says exactly why and can open `ms-settings:privacy-microphone`.
- Local movie library (`media_library.py`): scans Videos/Movies/Downloads/
  Desktop/Documents (2 levels, ≥ 80 MB, common video extensions), speaks a
  numbered list with sizes, plays by title/ordinal, and falls back to the LLM
  only to match a fuzzy title against real files.
- Capability registry (`capabilities.py`): every capability, its example
  phrases, availability and the exact missing piece; used by `--help`,
  failure explanations and the LLM system prompt.
- LLM receives a full system prompt: machine facts, capability list
  (available + UNAVAILABLE with reasons), access boundaries (home folders,
  no shell/admin/passwords), and current failure context.

### Changed
- Deterministic intents stay first. Only utterances nothing understood and
  actions that failed/are unsupported go to the LLM — with the failure text —
  so the spoken explanation says precisely what is wrong and what to fix.
- `wake_chunk_seconds` default 2.0 → 1.2 s (faster wake in always-on mode).
- LLM calls use larger token budgets + `reasoning_effort=low` for gpt-oss
  models; empty reasoning-only replies can no longer swallow the answer.

## [0.3.1] - 2026-10-24

### Added
- OpenClaw Gateway connector (first-class, docs/adr/0008): direct HTTP talks to
  the configured Gateway using the official surface — `GET /v1/models` status
  and capability discovery, `POST /v1/chat/completions` agent runs with Bearer
  token/password auth, honest diagnostics for unreachable/unauthorized/429/404
  (endpoint not enabled server-side), local rolling session context (10 turns)
  so follow-up voice commands continue the task. Voice intents:
  "ask/tell openclaw to …", "is openclaw connected", "openclaw status",
  "stop the openclaw task". Contract tests run against a local fake gateway.
- docs/API.md and docs/DATABASE.md completing the production-guidelines doc set.

### Changed
- `VIGIL_STT_ENGINE` default is now `auto`: cloud Groq transcription when a key
  exists (on the target 2-core laptop on-device whisper needed ~74 s for one
  3 s chunk, making voice unusable), on-device fallback otherwise;
  `VIGIL_STT_MODEL` default downgraded `small` → `tiny` for the same reason.

## [0.3.0] - 2026-10-21

### Added
- Natural-phrase wake mode (`VIGIL_WAKE_MODE=stt`) accepting "hey", "hello",
  "I need you to", "hey Vigil" and the existing model phrases.
- Opt-in open-listening mode (`VIGIL_WAKE_MODE=any`).
- Energy gate before transcription in natural/open wake modes.
- Single-use confirmation store with configurable TTL (default 90 seconds).
- Confirmation requirement for spreadsheet appends, plus timestamped backup and atomic
  save.
- Central `.env`/configuration loader, including `JINA_API_KEY` and data directories.
- `--version`, `--ui` and `--tray` CLI flags.
- Project documentation system: product requirements, architecture, seven ADRs,
  implementation plan, development/testing/security/deployment guides, contributing
  guide, changelog, proprietary licence.
- Windows CI workflow (ruff + pytest), ruff configuration and new unit tests.

### Changed
- App and URL launching no longer build shell command strings; executables are launched
  with argument vectors and URLs are restricted to http/https.
- Optional-dependency imports now resolve dotted module paths correctly, fixing keyboard
  typing and key combos.
- `pyproject.toml` now declares the real optional dependency groups, dynamic version and
  development tools.
- README rewritten as the project entry point with links to detailed documentation.
- Cloud STT honours `VIGIL_STT_LANGUAGE`.
- Browser automation stops the previous Playwright instance before restarting.

### Fixed
- Typing and key-press actions failed because `pynput.keyboard` was imported as the
  top-level package.
- Stale confirmations could remain after expiry.
- OCR could read the wrong screenshot when captures overlapped.
- Version metadata and template strings disagreed (0.1.0 vs 0.2.0).
- Packaging bug where `tkinter` and `PIL` were in the PyInstaller exclude list, so the
  frozen windowed build could not open its own UI/tray (LoadLibrary errors).
- Recycle-bin delete handler was dead code (`def recycle` glued to a comment line).
- Increased key-press coverage: `copy`, `paste`, `cut`, `select all`, `undo`, `redo`,
  `save`, `find`, `alt tab`, `f5`, and combos like `control c` / `alt f4` / `win d`.

### Security
- Removed shell interpolation from app launch.
- Added URL scheme validation.
- Spreadsheet writes now require explicit confirmation and preserve a backup.
- STT stays on-device by default (privacy-first); wake transcription never uploads audio.

### Added (late 0.3.0 additions)
- Default wake mode changed to `stt`: say **`jeremiah`** or **`hello`** (or `hey`) to
  wake; on-device transcription only. `VIGIL_WAKE_MODE=any` wakes on every spoken
  phrase; the `hey Jarvis` model stays available for lowest-CPU wake.
- Hybrid wake: `VIGIL_WAKE_TEXT_FALLBACK` (default on) so model mode also accepts
  casual phrases when it misses.
- Voice actions now reachable by speech: screen reading ("what's on my screen"),
  richer screenshot phrasing, louder/quieter.
- 48-test suite covering NLU, wake fallback, confirmations and helpers.

## [0.2.0] - 2026-10-12

### Added
- Edge-TTS neural voice, Groq cloud STT option, Playwright browsing, screen OCR,
  key combos, spreadsheet support, timers, tray exe and installer.
- Agent mode with allowlisted tools and existing confirmation flow.

## [0.1.0] - 2026-10-04

### Added
- Initial offline pipeline: mic, openWakeWord, faster-whisper, deterministic NLU,
  actions, pyttsx3, text mode and packaging.
