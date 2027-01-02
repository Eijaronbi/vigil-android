#!/usr/bin/env bash
set -euo pipefail
[[ $BACKEND_HOST =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]]
[[ $BACKEND_SSH_USER =~ ^[a-z_][a-z0-9_-]*$ ]]
[[ $BACKEND_PATH =~ ^/[a-zA-Z0-9_/-]+$ ]]
[[ $GITHUB_SHA =~ ^[0-9a-f]{40}$ ]]
known=$(mktemp)
eval "$(ssh-agent -s)" >/dev/null
trap 'ssh-agent -k >/dev/null; rm -f "$known"' EXIT
printf '%s\n' "$BACKEND_KNOWN_HOSTS" >"$known"
ssh-add - <<<"$BACKEND_SSH_KEY"
unset BACKEND_SSH_KEY
remote=(ssh -T -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$known" "$BACKEND_SSH_USER@$BACKEND_HOST")
docker save "vigil-backend:$GITHUB_SHA" | gzip | "${remote[@]}" 'docker load'
"${remote[@]}" "bash -s -- $BACKEND_PATH $GITHUB_SHA" <tools/ci/activate_backend.sh
