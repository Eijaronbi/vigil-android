#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
export DATABASE_URL="sqlite:///$tmp/smoke.db" ENV=development REDIS_URL=''
python -m uvicorn backend.main:app --host 127.0.0.1 --port 18002 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true; rm -rf "$tmp"' EXIT
for i in {1..45}; do
  kill -0 "$pid"
  if curl -fs http://127.0.0.1:18002/healthz; then break; fi
  sleep 1
done
echo
curl -fsS http://127.0.0.1:18002/readyz; echo
code=$(curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:18002/api/voice/providers)
echo "Unauthenticated voice providers: $code"
[[ $code == 401 || $code == 403 ]]
