#!/usr/bin/env bash
set -euo pipefail

# One-command idempotent bootstrap for 1c-bsl-mcp-suite server (Docker Compose).
# Usage:
#   sudo ./init.sh https://bsl.example.com [/opt/bsl]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORIGIN="${1:-https://bsl.example.com}"
DATA_ROOT="${2:-${BSL_DATA_ROOT:-/opt/bsl}}"

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  echo "Run as root (sudo ./init.sh https://your-domain.example.com)" >&2
  exit 1
fi

gen_hex() {
  local bytes="$1"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  else
    od -An -N"$bytes" -tx1 /dev/urandom | tr -d ' \n'
  fi
}

mkdir -p \
  "$DATA_ROOT/workspaces" \
  "$DATA_ROOT/cache" \
  "$DATA_ROOT/scc" \
  "$DATA_ROOT/sync" \
  "$DATA_ROOT/budget-metrics" \
  "$DATA_ROOT/private" \
  "$DATA_ROOT/casdoor/data"

TOKEN_FILE="$DATA_ROOT/private/control-token"
if [ ! -f "$TOKEN_FILE" ]; then
  gen_hex 32 > "$TOKEN_FILE"
  echo "Created $TOKEN_FILE"
fi

DIR_JSON="$DATA_ROOT/private/directory.json"
if [ ! -f "$DIR_JSON" ]; then
  cat > "$DIR_JSON" <<EOF
{
  "clientId": "change-me-after-casdoor-setup",
  "clientSecret": "$(gen_hex 24)",
  "webhookSecret": "$(gen_hex 24)"
}
EOF
  echo "Created starter $DIR_JSON (update clientId/clientSecret after Casdoor setup)"
fi

chown -R 65532:65532 \
  "$DATA_ROOT/workspaces" \
  "$DATA_ROOT/cache" \
  "$DATA_ROOT/scc" \
  "$DATA_ROOT/sync" \
  "$DATA_ROOT/budget-metrics" \
  "$DATA_ROOT/private"
chown -R 1000:1000 "$DATA_ROOT/casdoor/data"

chmod 0700 "$DATA_ROOT/cache" "$DATA_ROOT/scc" "$DATA_ROOT/private" "$DATA_ROOT/casdoor/data"
chmod 0400 "$TOKEN_FILE" "$DIR_JSON"

ENV_FILE="$SCRIPT_DIR/.env"
if [ ! -f "$ENV_FILE" ]; then
  if [ -f "$SCRIPT_DIR/.env.example" ]; then
    sed \
      -e "s|^BSL_ORIGIN=.*|BSL_ORIGIN=$ORIGIN|" \
      -e "s|^BSL_DATA_ROOT=.*|BSL_DATA_ROOT=$DATA_ROOT|" \
      -e "s|^BSL_DIRECTORY_JSON=.*|BSL_DIRECTORY_JSON=$DIR_JSON|" \
      -e "s|^BSL_CONTROL_TOKEN=.*|BSL_CONTROL_TOKEN=$TOKEN_FILE|" \
      -e "s|^BSL_SYNC_STATE_DIR=.*|BSL_SYNC_STATE_DIR=$DATA_ROOT/sync|" \
      -e "s|^BSL_SCC_DIR=.*|BSL_SCC_DIR=$DATA_ROOT/scc|" \
      -e "s|^BSL_CACHE_DIR=.*|BSL_CACHE_DIR=$DATA_ROOT/cache|" \
      -e "s|^BSL_BUDGET_METRICS_DIR=.*|BSL_BUDGET_METRICS_DIR=$DATA_ROOT/budget-metrics|" \
      -e "s|^BSL_CASDOOR_DATA_DIR=.*|BSL_CASDOOR_DATA_DIR=$DATA_ROOT/casdoor/data|" \
      "$SCRIPT_DIR/.env.example" > "$ENV_FILE"
  else
    cat > "$ENV_FILE" <<EOF
BSL_ORIGIN=$ORIGIN
BSL_DATA_ROOT=$DATA_ROOT
BSL_SYNC_CLIENT_ID=change-me-after-casdoor-setup
BSL_ENDPOINT_OWNER=
EOF
  fi
  chmod 0600 "$ENV_FILE"
  echo "Created $ENV_FILE"
fi

echo ""
echo "Ready! Next steps:"
echo "  1. Start all 3 containers:  docker compose -f $SCRIPT_DIR/compose.yaml up -d"
echo "  2. Open Casdoor (via HTTPS /bsl/auth or http://127.0.0.1:18551), create org 'bsl', OAuth apps and users."
echo "  3. Put real clientId/clientSecret in $DIR_JSON and BSL_SYNC_CLIENT_ID in $ENV_FILE, then: docker compose restart hub"
