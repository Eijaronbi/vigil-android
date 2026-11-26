# Contributing to VigilPC

This repository is private and proprietary. Contributions require the owner's explicit
permission. If you have access, follow the rules below.

## Getting set up

See `docs/DEVELOPMENT.md`. In short:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -U pip
pip install -e ".[dev]"
python -m vigilpc --status
python -m pytest -q
ruff check .
```

## Branch naming

Use short, descriptive branches:

- `feat/<topic>` — new behaviour
- `fix/<topic>` — bug fix
- `docs/<topic>` — documentation only
- `chore/<topic>` — tooling, dependencies, build
- `security/<topic>` — security hardening

Never commit directly to `main`. Open a pull request from a topic branch.

## Commit messages

Use Conventional Commits, imperative mood, concise subject (≤ 72 characters):

```
feat(wake): add natural phrase wake mode
fix(system): resolve dotted optional-dependency imports
docs(security): document secret handling
test(excel): cover atomic append and backup
```

One logical change per commit. Do not mix formatting-only changes with behaviour changes.

## Coding conventions

- Python 3.10+ syntax; `from __future__ import annotations` where useful.
- 4-space indentation, UTF-8, LF endings (see `.editorconfig`).
- Keep optional imports inside the module boundary and degrade gracefully.
- Return `(ok: bool, message: str)` from system/action helpers.
- Never build shell strings from user or model text. Use argument lists.
- Never log, print or commit secrets.
- Prefer small, typed helpers; keep comments for non-obvious decisions only.

## Tests

- Add or update tests for every behavioural change.
- Safety-critical paths (confirmations, URL validation, shell-free launching, file
  writes) require regression tests.
- Run the full suite before opening a PR:

```powershell
python -m pytest -q
ruff check .
```

- Tests must not require a microphone, API keys, network access or a real desktop.
  Mock or skip optional hardware/integrations.

## Documentation

Update the relevant document when behaviour changes:

- product scope → `docs/PRODUCT_REQUIREMENTS.md`
- architecture/flow → `docs/ARCHITECTURE.md` (+ ADR for a significant decision)
- roadmap/status → `docs/IMPLEMENTATION_PLAN.md`
- commands/config → `README.md`, `docs/DEVELOPMENT.md`, `.env.example`
- security-relevant behaviour → `docs/SECURITY.md`
- release/build changes → `docs/DEPLOYMENT.md`
- user-visible change → `CHANGELOG.md` under `Unreleased`

## Dependencies

- Prefer the standard library and existing dependencies.
- New runtime dependencies must be justified, added to the correct optional extra in
  `pyproject.toml`, and reflected in `VigilPC.spec` if the packaged build needs them.
- Avoid dependencies that duplicate existing capabilities.
- Do not add heavy training frameworks (torch, tensorflow) to the default install.

## Security and secrets

- Never commit `.env`, API keys, tokens, certificates, private keys or `.ppn` files.
- Use `.env.example` for variable names and safe placeholders.
- Do not paste secrets into issues, PRs, logs or screenshots.
- Report a vulnerability privately to the repository owner; do not open a public issue.

## Pull requests

A PR must include:

1. What problem it solves and user-visible outcome.
2. Key implementation decisions and any architecture/doc updates.
3. Tests and checks actually run (with results).
4. Risks, limitations and follow-up work.
5. Screenshots only when UI changed and no secrets are visible.

Required before merge:

- `pytest` and `ruff check .` pass.
- No unrelated changes, generated artifacts or secrets.
- Documentation is consistent with the code.
- At least one owner review.

The owner merges; contributors do not merge their own PRs.
