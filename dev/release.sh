#!/usr/bin/env bash
# Builds the program for every supported platform, in the dev container, into
# bin/release/v<version>/ with a SHA256SUMS file. Usage: dev/release.sh 0.1.0
# Build from a clean checkout of the version's tag, so the files match it.
set -euo pipefail
cd "$(dirname "$0")/.."
v=${1:?usage: dev/release.sh <version, such as 0.1.0>}
[[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || { echo "not a version: $v" >&2; exit 2; }
# shellcheck disable=SC2016  # the script below expands inside the container
exec dev/run.sh sh -c '
  set -eu
  v=$1 out=bin/release/v$1
  rm -rf "$out" && mkdir -p "$out"
  for t in linux/amd64 linux/arm64 darwin/amd64 darwin/arm64 windows/amd64 windows/arm64; do
    os=${t%/*} arch=${t#*/} ext=
    [ "$os" = windows ] && ext=.exe
    CGO_ENABLED=0 GOOS=$os GOARCH=$arch go build -trimpath -ldflags "-s -w -X main.version=$v" \
      -o "$out/cc-statusline_${v}_${os}_${arch}$ext" ./cmd/cc-statusline
  done
  cd "$out" && sha256sum cc-statusline_* > SHA256SUMS
  ls
' sh "$v"
