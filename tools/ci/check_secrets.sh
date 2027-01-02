#!/usr/bin/env bash
# Called by CI with names, never values, as arguments.
set -eu
ready=true
for name in "$@"; do
  if [[ ! ${!name:-} =~ [^[:space:]] ]]; then
    echo "::notice::Missing secret: $name"
    ready=false
  fi
done
echo "ready=$ready" >>"$GITHUB_OUTPUT"
