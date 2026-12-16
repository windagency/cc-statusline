#!/usr/bin/env bash
# Runs a command in the development container, e.g. `dev/run.sh go test ./...`.
# Only the repository is mounted; Go's caches live in a named volume, never
# in the host's home folder. Set DEV_NETWORK=1 when the command needs the
# network (the first module download); tests run offline.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
image=cc-statusline-dev
volume=cc-statusline-dev-cache

docker build -q -t "$image" "$root/dev" >/dev/null

# The volume starts root-owned; hand it to the host user once.
docker run --rm -v "$volume:/cache" "$image" chown "$(id -u):$(id -g)" /cache

network=none
[[ ${DEV_NETWORK:-} == 1 ]] && network=bridge

tty=()
[[ -t 0 && -t 1 ]] && tty=(-it)

exec docker run --rm "${tty[@]}" \
  --network "$network" \
  --user "$(id -u):$(id -g)" \
  -v "$root:/src" \
  -v "$volume:/cache" \
  "$image" "$@"
