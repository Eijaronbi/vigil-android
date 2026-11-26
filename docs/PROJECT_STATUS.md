# Vigil implementation status

Last updated: 2026-11-22 00:57 UTC

## Verified milestone 1 — canonical schema and Clerk auth/tenant routing

### Evidence established

- The repository copy has no `.git` metadata, so file/status checkpoints are used instead of commits.
- Existing Python environment: `.venv/bin/python`; existing Flutter SDK: `.tooling/flutter` (no SDK reinstallation).
- Baseline command: `.venv/bin/python -m pytest -q --disable-warnings --maxfail=3`.
- Baseline result: **3 failed, 56 passed in 64.43s**. All three failures are the intended canonical-schema-path defect:
  - `tests/test_db_schema.py::test_schema_file_exists_and_parses`
  - `tests/test_db_schema.py::test_every_tenant_column_is_protected_by_rls`
  - `tests/test_db_schema.py::test_drop_sql_covers_functions_and_tables`
- Defect: `backend/db/schema.py` searches `docs/production/schema.sql` and `../docs/production/schema.sql`; the canonical file in this repository is `production/schema.sql`.
- Audit: no `/api/v2` production router is included in `backend/main.py`; the legacy JWT auth router is the only exposed auth surface.
- `.env` and `production/.env` are permission-restricted to mode 600. Secret values were not read into reports or logs.

### Exact configuration blockers

- `VIGIL_SUPABASE_URL`: **missing**.
- `VIGIL_SUPABASE_PUBLISHABLE_KEY`: **missing**.
- No Supabase value will be borrowed from another product. Storage adapters must report this configuration blocker until both values are supplied.
- Clerk test publishable/secret keys and NVIDIA credential are present in the project `.env`.
- Brevo key is present. Authentication email remains Clerk-owned. No email delivery has been tested or claimed.

### Flutter recovery

- `vigil-app/` source is absent from the live tree.
- `handoff-kimi3/02_FLUTTER_APP.txt` contains 51 exported Dart/config/test files.
- `handoff-kimi3/03_ANDROID_NATIVE.txt` contains the Android Gradle, manifest, layout/resource and Kotlin exports.
- Device/emulator verification has not run in this session and must not be inferred from historical reports.

### Deployment and production claims

- No deployment, publishing, APK, live email delivery, live Supabase storage, live 100k–200k-user capacity, or real-device verification has occurred in this session.
### Milestone 1 implementation and GREEN evidence

- Added failing-first `tests/test_production_auth_routing.py`: RED **9 failed in 1.18s**, each documented `/api/v2` route returned 404 before implementation.
- Corrected `backend/db/schema.py` to prefer `production/schema.sql`, retaining historical locations only as fallbacks. Updated migration/runbook references.
- Added `backend/auth/clerk.py`: RS256 Clerk session verification through JWKS; issuer, required claims, expiry and authorized-party checks; explicit auth-provider outage error; verified Clerk organization-to-tenant/role mapping.
- Added and mounted `backend/routers/production_auth.py`: `/api/v2/auth/me`, verified tenant session binding and owner/admin authorization. No route accepts an unsigned tenant ID.
- Focused GREEN: `16 passed in 1.13s` for `tests/test_db_schema.py tests/test_production_auth_routing.py`.
- Full backend GREEN: `.venv/bin/python -m pytest -q --disable-warnings --maxfail=3` → **163 passed in 63.73s**.
- Offline Alembic upgrade/downgrade SQL generated successfully. Canonical schema: `production/schema.sql`, **46 tables**. Evidence files: `.tooling/tmp/alembic-upgrade.sql` and `.tooling/tmp/alembic-downgrade.sql`. Upgrade includes `CREATE TABLE tenants` and RLS enablement; downgrade includes dropping `tenants`.
- Updated `production/03-API-CONTRACTS.md`, `production/08-SECURITY-PRIVACY-COMPLIANCE.md`, `production/09-TESTING.md`, `production/13-BACKEND-RUNBOOK.md`, `.env.example`.
- Not a live Clerk round trip: tests use an ephemeral RSA keypair and local JWKS stub. No real Clerk session token was printed or stored.
- Not a real Postgres migration/RLS test: offline SQL is validation only. Clerk `org_*` IDs still need a server-controlled mapping to Vigil UUID tenants before tenant DB transactions are wired.

### Next slice

Recover the handoff Flutter export, add failing storage/auth adapter tests, then restore the smallest verified application foundation using the existing `.tooling/flutter` SDK.

## Font Awesome 11 compatibility — 2026-11-22 17:44 UTC

- Fixed `FaIconData`/`IconData` compilation failures in `connector_brand.dart`, the connector and alert screens, and the GitHub/wallet login buttons. All Font Awesome glyphs now render through `FaIcon`; no Supabase or authentication behavior was changed by this fix.
- RED: focused Flutter tests compiled the auth tests but failed to load `connectors_screen_test.dart` because the brand record expected `IconData`.
- Focused GREEN: **6 passed** across `auth_service_test.dart`, `connectors_screen_test.dart`, `alerts_screen_test.dart`, and `shell_test.dart`.
- Full Flutter GREEN: `flutter test` → **84 passed**.
- Verification used the existing `.tooling/flutter` SDK and workspace `.tooling/pub-cache`; no SDK or dependency upgrade was performed.
