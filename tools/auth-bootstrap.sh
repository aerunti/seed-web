#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$#" -eq 2 ] || { echo "usage: auth-bootstrap.sh EMAIL DISPLAY_NAME" >&2; exit 2; }
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/auth-bootstrap" ] || { echo "auth-bootstrap: build/auth-bootstrap missing; run tools/build.sh" >&2; exit 1; }
exec "$ROOT/build/auth-bootstrap" "$PG_CONNINFO" "$1" "$2"
