# AGENTS.md — Vigil PC repository rules

Read `docs/PRODUCT_REQUIREMENTS.md`, `docs/DESIGN.md`, `docs/ARCHITECTURE.md`,
`docs/DATABASE.md`, `docs/API.md` before changing code. These are the source of
truth; do not invent features outside the PRD without asking.

## Code quality and structure
- Layered design: `mic → wake/stt → nlu → actions → tts`, plus optional
  `llm`, `system`, `browser`, `excel`, `social`, `openclaw`, `media_library`.
- Keep modules small and single-purpose; extend existing modules instead of
  creating parallel systems (one voice pipeline, one NLU, one router).
- Type hints on every public function; `from __future__ import annotations`.
- Every optional dependency must degrade gracefully at import time
  (`try/except` + `AVAILABLE` flag). The text mode must always work.
- User-facing strings are spoken: short, plain, no markdown, no emoji.
- No comments that restate code; docstrings explain intent.

## Dependencies
- Standard library first. New dependency = new packaging surface (PyInstaller
  hooks, installer size) — justify it in the PR/commit and update
  `VigilPC.spec`, `pyproject.toml`, docs, and tests.
- Never add a dependency that requires admin rights or a system service.

## Security and secrets
- Secrets only via environment / `.env` (`GROQ_API_KEY`, `JINA_API_KEY`,
  `OCLAW_GATEWAY_TOKEN|PASSWORD`). Never log, print, commit, or put them in
  HTML/docs/tests. HTTP clients must redact errors to status + message.
- No shell-string execution. Launches go through `launch.py` validation.
- Destructive actions (close/delete/sleep/shutdown, spreadsheet writes) always
  go through `confirm.py` TTL confirmation. Deletes use the Recycle Bin.
- Failures must name the exact missing capability/reason (see
  `capabilities.py`) — never a bare refusal.

## Testing
- Verify locally first: `python -m pytest tests` (no `--timeout`; it conflicts
  with the seleniumbase pytest plugin). All tests must pass before a build.
- New behavior ships with tests: NLU intent, pure logic, fake-device tests for
  audio, fake HTTP for connectors. No test may require hardware or network.
- Manual checklist lives in `docs/TESTING.md`.

## Change discipline
- Inspect before editing; reuse existing patterns; keep unrelated changes out.
- Version bumps go in three places: `pyproject.toml`, `vigilpc/__init__.py`,
  `VigilPC.iss` (`#define MyAppVersion`).
- Release loop: pytest → `build-exe.ps1` (--clean) → ISCC → move installer to
  `OPENCODE\release\` → silent install → `VigilPC.exe --status` (7 layers) →
  launch UI. Document user-visible changes in `CHANGELOG.md`.
