#!/usr/bin/env bash
# Hands over a finished community run: uploads its records, and who asked for
# it (request.json), to a PRIVATE container. community-publish.yml takes it from
# there.
#
#   ARENA_STORAGE_ACCOUNT=<account> arena/submit.sh RUN_DIR RUN_ID
#
# It never publishes. The identity it runs under needs write access to this one
# container and must not have any to $web, the arena's database of record.
# See "Runs on a visitor's own keys" in arena/README.md.
set -euo pipefail

# Ambient credentials outrank --account-name; see deploy.sh.
unset AZURE_STORAGE_CONNECTION_STRING AZURE_STORAGE_ACCOUNT \
      AZURE_STORAGE_KEY AZURE_STORAGE_SAS_TOKEN AZURE_STORAGE_AUTH_MODE

ACCOUNT="${ARENA_STORAGE_ACCOUNT:?set ARENA_STORAGE_ACCOUNT to the storage account name}"
RUN_DIR="${1:?usage: arena/submit.sh RUN_DIR RUN_ID}"
RUN_ID="${2:?usage: arena/submit.sh RUN_DIR RUN_ID}"

# request.json marks the run as complete, so it goes last: a run half uploaded
# is never picked up.
[ -f "$RUN_DIR/request.json" ] || { echo "submit: no request.json in $RUN_DIR" >&2; exit 1; }

az storage blob upload-batch \
  --account-name "$ACCOUNT" --auth-mode login \
  --destination "${ARENA_PENDING_CONTAINER:-community-pending}" \
  --destination-path "$RUN_ID/games" --source "$RUN_DIR/games" --output none

az storage blob upload \
  --account-name "$ACCOUNT" --auth-mode login \
  --container-name "${ARENA_PENDING_CONTAINER:-community-pending}" \
  --name "$RUN_ID/request.json" --file "$RUN_DIR/request.json" --output none
