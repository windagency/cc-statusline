# Development image for the Go port. Everything Go-related lives here, so the
# host needs nothing but Docker. Pinned by version and digest.
FROM golang:1.27.5-bookworm@sha256:d4287285014a0f2664e06158c254c19ac707abbdc2120e66cf6a5b6b6d29ed8f

# jq runs the bash statusline for the side-by-side check; bash and git ship
# with the base image.
RUN apt-get update \
 && apt-get install -y --no-install-recommends jq \
 && rm -rf /var/lib/apt/lists/*

# Caches go to /cache, which dev/run.sh backs with a named volume.
ENV GOPATH=/cache/go \
    GOCACHE=/cache/go-build \
    GOFLAGS=-buildvcs=false \
    HOME=/tmp/home

WORKDIR /src
