#!/usr/bin/env bash
# Runs deploy-ui's tests in Docker: Debian, bash 5, util-linux `script`, GNU userland.
# The Mac run (/bin/bash 3.2, BSD tools) is `/bin/bash tests/run.sh`; together they cover
# both platforms the deploy scripts run on. The folder is mounted read-only.
#
#   tests/run-linux.sh [filter]
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
image=terje-web-tools/deploy-ui-tests:1

if ! docker image inspect "$image" >/dev/null 2>&1; then
	docker build -q -t "$image" - >/dev/null <<'EOF'
FROM debian:stable-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends procps util-linux bsdutils git perl-base \
 && rm -rf /var/lib/apt/lists/*
EOF
fi

exec docker run --rm --init -v "$here":/deploy-ui:ro -w /deploy-ui "$image" bash tests/run.sh "$@"
