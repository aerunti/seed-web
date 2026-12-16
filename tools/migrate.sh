#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/@PROJECT_NAME@" ] || { echo "migrate: build/@PROJECT_NAME@ missing; run tools/build.sh" >&2; exit 1; }
exec "$ROOT/build/@PROJECT_NAME@" migrate "$PG_CONNINFO"
