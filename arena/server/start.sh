#!/usr/bin/env bash
# Signs in as the container's managed identity, for submit.sh, then serves.
set -euo pipefail
mkdir -p "$ARENA_WORK_DIR"
if [ -n "${ARENA_STORAGE_ACCOUNT:-}" ]; then
  az login --identity ${AZURE_CLIENT_ID:+--client-id "$AZURE_CLIENT_ID"} --allow-no-subscriptions --output none
fi
exec /app/server
