#!/usr/bin/env bash
# Builds the static Secret Agent Arena site from game records and publishes it
# to an Azure Storage static website.
#
#   ARENA_STORAGE_ACCOUNT=<account> [ARENA_SWA_NAME=<app>] \
#       [ARENA_AUTH_MODE=key|login] arena/deploy.sh RECORDS_DIR[,DIR...] ["notice"]
#
# ARENA_AUTH_MODE defaults to "key" (an interactive az login). CI sets "login"
# because its federated identity holds Storage Blob Data Contributor and has no
# account key: see .github/workflows/arena-publish.yml.
#
# With ARENA_SWA_NAME set, the same site also goes to an Azure Static Web App,
# which is what serves the public domain over HTTPS (see below).
#
# The site is plain files in the account's $web container — no server, no
# database service. One-time setup (StorageV2 account, static website enabled):
#
#   az group create -n secret-agent-arena-rg -l eastus
#   az storage account create -n <account> -g secret-agent-arena-rg \
#       --sku Standard_LRS --kind StorageV2 --https-only true \
#       --min-tls-version TLS1_2 --allow-blob-public-access false
#   az storage blob service-properties update --account-name <account> \
#       --static-website --index-document index.html --404-document index.html
#
# (--allow-blob-public-access false is deliberate: the static website endpoint
# still serves $web, but no other container can ever be made public by mistake.)
#
# PUBLISHING IS ADDITIVE. The full records already on the site
# ($web/data/traces, and $web/data/positions for position-bank runs) are the
# arena's database of record: they are downloaded first and rebuilt together
# with the new ones, so any machine — or CI — can publish a run without holding
# every earlier game. Nothing is ever deleted.
#
# To take runs back out of the results, withdraw them; to undo that, restore
# them (see eval/src/arena/withdrawn.dart). Both work with no new records:
#
#   ARENA_WITHDRAW=<run id>[,<run id>] ARENA_WITHDRAW_REASON="..." \
#   ARENA_RESTORE=<run id>[,<run id>]  arena/deploy.sh EMPTY_DIR
#
# The list, with the reasons, is public: $web/data/withdrawn.json.
set -euo pipefail

# Ambient storage credentials OUTRANK --account-name in the az CLI: with
# AZURE_STORAGE_CONNECTION_STRING exported, every command below silently talks
# to THAT account instead of ARENA_STORAGE_ACCOUNT. On 2026-09-23 this aborted a
# publish with a baffling "ContainerNotFound" ($web does not exist in someone's
# unrelated account) — and had that account happened to have a $web container,
# the fail-closed check would have passed and the arena would have been
# published to the wrong place. This script always names its account and auth
# mode explicitly, so ambient storage credentials are never what we want.
unset AZURE_STORAGE_CONNECTION_STRING AZURE_STORAGE_ACCOUNT \
      AZURE_STORAGE_KEY AZURE_STORAGE_SAS_TOKEN AZURE_STORAGE_AUTH_MODE

ACCOUNT="${ARENA_STORAGE_ACCOUNT:?set ARENA_STORAGE_ACCOUNT to the storage account name}"
RECORDS="${1:?usage: arena/deploy.sh RECORDS_DIR[,DIR...] [notice]}"
NOTICE="${2:-}"
# Where the site is built. Overridable so the script can be tested without
# touching the working tree's own build output.
OUT="${ARENA_BUILD_DIR:-build/arena}"

# How the az CLI authenticates to storage. Locally that is the account key
# ("key"), which is what an interactive `az login` can always reach. In CI
# there is no key: the workflow signs in as a federated (OIDC) identity that
# holds Storage Blob Data Contributor, so it must use "login" instead.
AUTH_MODE="${ARENA_AUTH_MODE:-key}"

EXISTING="${ARENA_PUBLISHED_DIR:-build/arena-published}"
rm -rf "$OUT" "$EXISTING"
mkdir -p "$EXISTING/data/traces" "$EXISTING/data/positions"

# FAIL CLOSED. If the already-published records cannot be fetched, stop: going
# on would rebuild the index from the new records alone and publish a
# leaderboard that has silently lost every earlier game. "Nothing published
# yet" (count 0) is fine; "could not tell" and "got fewer than exist" are not.
PUBLISHED=$(az storage blob list --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
  --container-name '$web' --prefix 'data/traces/' --num-results '*' \
  --query 'length(@)' --output tsv) \
  || { echo "deploy: could not list published records — aborting, nothing changed." >&2; exit 1; }
if [ "$PUBLISHED" -gt 0 ]; then
  az storage blob download-batch \
    --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
    --source '$web' --destination "$EXISTING" --pattern 'data/traces/*.json' \
    --output none \
    || { echo "deploy: downloading published records failed — aborting, nothing changed." >&2; exit 1; }
fi
FETCHED=$(find "$EXISTING/data/traces" -name '*.json' | wc -l | tr -d ' ')
if [ "$FETCHED" -ne "$PUBLISHED" ]; then
  echo "deploy: $PUBLISHED record(s) are published but only $FETCHED were fetched — aborting, nothing changed." >&2
  exit 1
fi
echo "Already published: $PUBLISHED game(s)"

# Position-bank runs are records too, and just as fail-closed: a rebuild that
# could not fetch them would publish a site that has silently lost them.
POSITION_RUNS=$(az storage blob list --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
  --container-name '$web' --prefix 'data/positions/' --num-results '*' \
  --query 'length(@)' --output tsv) \
  || { echo "deploy: could not list published position runs — aborting, nothing changed." >&2; exit 1; }
if [ "$POSITION_RUNS" -gt 0 ]; then
  az storage blob download-batch \
    --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
    --source '$web' --destination "$EXISTING" --pattern 'data/positions/*.json' \
    --output none \
    || { echo "deploy: downloading published position runs failed — aborting, nothing changed." >&2; exit 1; }
fi
FETCHED_RUNS=$(find "$EXISTING/data/positions" -name '*.json' | wc -l | tr -d ' ')
if [ "$FETCHED_RUNS" -ne "$POSITION_RUNS" ]; then
  echo "deploy: $POSITION_RUNS position run(s) are published but only $FETCHED_RUNS were fetched — aborting, nothing changed." >&2
  exit 1
fi
echo "Already published: $POSITION_RUNS position-bank run(s)"

# Withdrawn runs. Fail-closed too: building without the list would quietly put
# every withdrawn run back on the leaderboard.
WITHDRAWN="$EXISTING/data/withdrawn.json"
HAS_WITHDRAWN=$(az storage blob list --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
  --container-name '$web' --prefix 'data/withdrawn.json' --num-results '*' \
  --query 'length(@)' --output tsv) \
  || { echo "deploy: could not look for the withdrawn-runs list — aborting, nothing changed." >&2; exit 1; }
if [ "$HAS_WITHDRAWN" -gt 0 ]; then
  az storage blob download-batch \
    --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
    --source '$web' --destination "$EXISTING" --pattern 'data/withdrawn.json' \
    --output none && [ -f "$WITHDRAWN" ] \
    || { echo "deploy: downloading the withdrawn-runs list failed — aborting, nothing changed." >&2; exit 1; }
fi

# Who asked for each community run: request.json and state.json files in a
# PRIVATE container, for the admin page only. Never print what is in them (CI
# logs are public), and never put them in $OUT before the upload to $web.
COMMUNITY="$EXISTING-community"
rm -rf "$COMMUNITY"
if [ -n "${ARENA_SWA_NAME:-}" ]; then
  mkdir -p "$COMMUNITY"
  CONTAINER="${ARENA_PENDING_CONTAINER:-community-pending}"
  HAS_COMMUNITY=$(az storage container exists --account-name "$ACCOUNT" \
    --auth-mode "$AUTH_MODE" --name "$CONTAINER" --query exists --output tsv) \
    || { echo "deploy: could not look for the community container — aborting, nothing changed." >&2; exit 1; }
  if [ "$HAS_COMMUNITY" = "true" ]; then
    for name in request state; do
      az storage blob download-batch \
        --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
        --source "$CONTAINER" --destination "$COMMUNITY" --pattern "*/$name.json" \
        --output none \
        || { echo "deploy: downloading who asked for the community runs failed — aborting, nothing changed." >&2; exit 1; }
    done
  fi
fi

WEB_ENDPOINT=$(az storage account show -n "$ACCOUNT" \
  --query primaryEndpoints.web -o tsv 2>/dev/null) \
  || WEB_ENDPOINT="https://${ACCOUNT}.z13.web.core.windows.net/"
WEB_ENDPOINT="${WEB_ENDPOINT%/}/"

# With a Static Web App, the site there does NOT hold the traces: they are
# ~90% of the bytes and the Free plan caps an app at 250 MB (1,924 games were
# ~229 MB). Pages load each trace from the storage account's own HTTPS
# endpoint instead, which needs a CORS rule on the account's blob service
# (GET/HEAD, any origin — the data is public). See arena/README.md.
TRACE_BASE="${ARENA_TRACE_BASE:-}"
if [ -z "$TRACE_BASE" ] && [ -n "${ARENA_SWA_NAME:-}" ]; then
  TRACE_BASE="${WEB_ENDPOINT}data/traces/"
fi
SITE_ARGS=(--records "$EXISTING,$RECORDS" --out "$OUT")
[ -n "$NOTICE" ] && SITE_ARGS+=(--notice "$NOTICE")
[ -n "$TRACE_BASE" ] && SITE_ARGS+=(--trace-base "$TRACE_BASE")
[ -f "$WITHDRAWN" ] && SITE_ARGS+=(--withdrawn "$WITHDRAWN")
[ -n "${ARENA_WITHDRAW:-}" ] && SITE_ARGS+=(--withdraw "$ARENA_WITHDRAW")
[ -n "${ARENA_RESTORE:-}" ] && SITE_ARGS+=(--restore "$ARENA_RESTORE")
[ -n "${ARENA_WITHDRAW_REASON:-}" ] && SITE_ARGS+=(--reason "$ARENA_WITHDRAW_REASON")
# The community-runs server's origin, once there is one (arena/README.md).
[ -n "${ARENA_RUN_SERVER:-}" ] && SITE_ARGS+=(--run-server "$ARENA_RUN_SERVER")

# On CI, the commit being published (arena-backup.yml rebuilds with it).
[ -n "${GITHUB_SHA:-}" ] && SITE_ARGS+=(--commit "$GITHUB_SHA")

# arena_site de-duplicates by game id, so re-publishing a run is harmless.
dart run eval/bin/arena_site.dart "${SITE_ARGS[@]}"

# Traces are immutable and large (~100 KB each): the ones fetched above are
# already on the site, byte for byte, so re-uploading them on every publish
# would grow with the whole history. Drop them from the upload. Summaries ARE
# re-uploaded — they are small, and a newer builder may add fields to them.
if [ "$PUBLISHED" -gt 0 ]; then
  for f in "$EXISTING"/data/traces/*.json; do
    rm -f "$OUT/data/traces/$(basename "$f")"
  done
fi
echo "Uploading $(find "$OUT/data/traces" -name '*.json' | wc -l | tr -d ' ') new trace(s)"

# no-cache: the index changes on every publish, and the files are small.
az storage blob upload-batch \
  --account-name "$ACCOUNT" --auth-mode "$AUTH_MODE" \
  --destination '$web' --source "$OUT" \
  --overwrite --content-cache-control "no-cache" --output none

echo "Published: $WEB_ENDPOINT"

# The public face of the arena is an Azure Static Web App, because Azure
# Storage serves a custom domain over plain HTTP only and sign-in needs
# HTTPS. It is deployed LAST, after storage holds every trace, because its
# pages load traces from storage: deploying it first could list a game whose
# trace is not there yet. A Static Web App deployment replaces the whole app,
# so it gets the whole site except data/traces (the index and the per-game
# summaries stay on it, so a storage outage costs only the trace view).
#
# Storage remains the database of record. If the Static Web App is ever lost,
# nothing is: the next deploy rebuilds it from the records in $web.
if [ -n "${ARENA_SWA_NAME:-}" ]; then
  rm -rf "$OUT/data/traces"
  # The admin page (arena/admin) goes to the app ONLY, and only now that the
  # upload to the public container is done. The app keeps it private through
  # the "/admin*" rule in its config; without the rule, it is left out.
  if jq -e '.routes[0] == {route: "/admin*", allowedRoles: ["owner"], headers: {"Cache-Control": "no-store"}}' \
      "$OUT/staticwebapp.config.json" >/dev/null; then
    cp -R arena/admin "$OUT/admin"
    dart run eval/bin/arena_admin.dart --index "$OUT/data/index.json" \
      --community "$COMMUNITY" --out "$OUT/admin/runs.json"
  else
    echo "deploy: staticwebapp.config.json does not protect /admin* — admin page left out." >&2
  fi
  rm -rf "$COMMUNITY"
  SWA_TOKEN=$(az staticwebapp secrets list --name "$ARENA_SWA_NAME" \
    --resource-group "${ARENA_RG:-secret-agent-arena-rg}" \
    --query properties.apiKey --output tsv) \
    || { echo "deploy: could not read the Static Web App deployment token." >&2; exit 1; }
  # The token must not reach the log: swa echoes its arguments on failure.
  deploy_app() {
    npx -y @azure/static-web-apps-cli@latest deploy "$OUT" \
      --deployment-token "$SWA_TOKEN" --env production >/dev/null 2>&1 \
      || { echo "deploy: publishing to the Static Web App failed." >&2; exit 1; }
  }
  # Before the deploy: without it the check below could not be made.
  SWA_HOST=$(az staticwebapp show --name "$ARENA_SWA_NAME" \
    --resource-group "${ARENA_RG:-secret-agent-arena-rg}" \
    --query defaultHostname --output tsv)
  deploy_app
  echo "Published: https://$SWA_HOST"

  # Trust nothing: ask for the private list as a stranger would, in spellings
  # the docs do not say the rule covers. If it is readable, or that cannot be
  # checked, take it down.
  if [ -d "$OUT/admin" ]; then
    for path in admin/runs.json 'admin/runs.json?x=1' Admin/runs.json ADMIN/runs.json \
        /admin/runs.json admin//runs.json admin%2Fruns.json %61dmin/runs.json ./admin/runs.json; do
      if ! BODY=$(curl -s --path-as-is --retry 3 --max-time 30 "https://$SWA_HOST/$path") \
          || [[ "$BODY" == *saa.admin.v1* ]]; then
        echo "deploy: the admin list is, or may be, readable without signing in (/$path). Taking it down." >&2
        rm -rf "$OUT/admin"
        deploy_app
        exit 1
      fi
    done
    echo "Admin page: https://$SWA_HOST/admin/ (checked: closed to strangers)"
  fi
fi

