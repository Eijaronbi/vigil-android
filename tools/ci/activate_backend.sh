#!/usr/bin/env bash
# Receives an already uploaded image tag. Only manage containers we created.
set -euo pipefail
cd "$1"
release=$2
image="vigil-backend:$release"
[[ $2 =~ ^[0-9a-f]{40}$ && -s backend.env ]]
[[ $(stat -c %a backend.env) == 600 ]]
docker image inspect "$image" >/dev/null
name=vigil-backend
backup="$name-previous"
if docker container inspect "$backup" >/dev/null 2>&1; then
  echo 'Previous deployment interrupted; inspect the backup before retrying.' >&2
  exit 1
fi
old=false
if docker container inspect "$name" >/dev/null 2>&1; then
  [[ $(docker inspect -f '{{index .Config.Labels "vigil.managed"}}' "$name") == yes ]]
  docker rename "$name" "$backup"
  old=true
fi
rollback() {
  if [[ $(docker inspect -f '{{index .Config.Labels "vigil.release"}}' "$name" 2>/dev/null || true) == "$release" ]]; then
    docker rm -f "$name" >/dev/null
  fi
  if $old; then
    docker rename "$backup" "$name"
    docker start "$name"
  fi
}
trap 'rollback' EXIT
if $old; then docker stop "$backup"; fi
docker run -d --name "$name" --init --restart unless-stopped \
  --label vigil.managed=yes --label "vigil.release=$2" --cap-drop ALL \
  --security-opt no-new-privileges --env-file backend.env -e ENV=production \
  -p 127.0.0.1:8002:8080 "$image"
for i in {1..40}; do
  if [[ $(docker inspect -f '{{.State.Health.Status}}' "$name") == healthy ]]; then
    trap - EXIT
    if $old; then docker rm "$backup"; fi
    exit 0
  fi
  sleep 3
done
echo 'Readiness failed; reverting container.' >&2
exit 1
