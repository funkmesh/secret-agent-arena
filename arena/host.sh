#!/usr/bin/env bash
# Creates or updates the community-runs server on Azure Container Apps. Safe to
# run again: it changes only what differs. Needs `az login` as an owner of the
# resource group. See "Runs on a visitor's own keys" in arena/README.md.
#
#   arena/host.sh            build this checkout and deploy it
#
# Optional, from the environment; left as they are when unset:
#   GITHUB_CLIENT_ID         the OAuth app visitors sign in with, and its
#   GITHUB_CLIENT_SECRET     secret: together they switch runs on
#   ARENA_GITHUB_TOKEN       lets the server open an issue for each run
#
# UPDATING STOPS RUNS IN PROGRESS. The script refuses while there are any.
set -euo pipefail
cd "$(dirname "$0")/.."

G="${ARENA_RG:-secret-agent-arena-rg}"
WHERE=eastus
ACCOUNT="${ARENA_STORAGE_ACCOUNT:-saarenad6a00ca417}"
CONTAINER=community-pending
REGISTRY="${ARENA_REGISTRY:-saarenaregistry}"
APP=arena-runs
ENVIRONMENT=arena-runs-env
SITE="${ARENA_SITE_ORIGIN:-https://secretagentarena.com}"
q() { az "$@" --output tsv 2>/dev/null; }

URL=$(q containerapp show -n $APP -g "$G" --query properties.configuration.ingress.fqdn || true)
if [ -n "$URL" ]; then
  ACTIVE=$(curl -sf --max-time 30 "https://$URL/api/config" | jq -r .activeRuns) || ACTIVE=unknown
  if [ "$ACTIVE" != 0 ] && [ -z "${ARENA_STOP_RUNS:-}" ]; then
    echo "host: runs in progress: $ACTIVE. They would be lost. Try later, or set ARENA_STOP_RUNS=1." >&2
    exit 1
  fi
fi

echo "Private container for finished runs"
STORAGE=$(q storage account show -n "$ACCOUNT" -g "$G" --query id)
az storage container-rm create --storage-account "$STORAGE" --name $CONTAINER --public-access off --output none

echo "Image"
az acr show -n "$REGISTRY" -g "$G" --output none 2>/dev/null \
  || az acr create -n "$REGISTRY" -g "$G" -l $WHERE --sku Basic --admin-enabled false --output none
TAG=$(git rev-parse --short HEAD)
IMAGE="$REGISTRY.azurecr.io/$APP:$TAG"
docker buildx build --platform linux/amd64 -f arena/server/Dockerfile -t "$IMAGE" --load .
az acr login -n "$REGISTRY" --output none
docker push --quiet "$IMAGE"

echo "Identity: may pull the image and write to that one container, nothing else"
az identity show -n $APP -g "$G" --output none 2>/dev/null \
  || az identity create -n $APP -g "$G" -l $WHERE --output none
WHO=$(q identity show -n $APP -g "$G" --query id)
CLIENT=$(q identity show -n $APP -g "$G" --query clientId)
PRINCIPAL=$(q identity show -n $APP -g "$G" --query principalId)
grant() {
  az role assignment create --assignee-object-id "$PRINCIPAL" --assignee-principal-type ServicePrincipal \
    --role "$1" --scope "$2" --output none
}
grant AcrPull "$(q acr show -n "$REGISTRY" -g "$G" --query id)"
grant "Storage Blob Data Contributor" "$STORAGE/blobServices/default/containers/$CONTAINER"

echo "Server"
az containerapp env show -n $ENVIRONMENT -g "$G" --output none 2>/dev/null \
  || az containerapp env create -n $ENVIRONMENT -g "$G" -l $WHERE --logs-destination none --output none
SETTINGS=("ARENA_SITE_ORIGIN=$SITE" "ARENA_STORAGE_ACCOUNT=$ACCOUNT" "AZURE_CLIENT_ID=$CLIENT")
[ -z "${GITHUB_CLIENT_ID:-}" ] || SETTINGS+=("GITHUB_CLIENT_ID=$GITHUB_CLIENT_ID")
if [ -z "$URL" ]; then
  # Exactly one copy, always on: runs live in its memory.
  az containerapp create -n $APP -g "$G" --environment $ENVIRONMENT --image "$IMAGE" \
    --user-assigned "$WHO" --registry-server "$REGISTRY.azurecr.io" --registry-identity "$WHO" \
    --ingress external --target-port 8080 --transport http \
    --min-replicas 1 --max-replicas 1 --cpu 0.5 --memory 1Gi \
    --env-vars "${SETTINGS[@]}" --output none
fi
if [ -n "${GITHUB_CLIENT_SECRET:-}" ]; then
  az containerapp secret set -n $APP -g "$G" --secrets "sign-in-secret=$GITHUB_CLIENT_SECRET" --output none
  SETTINGS+=("GITHUB_CLIENT_SECRET=secretref:sign-in-secret")
fi
if [ -n "${ARENA_GITHUB_TOKEN:-}" ]; then
  az containerapp secret set -n $APP -g "$G" --secrets "github-token=$ARENA_GITHUB_TOKEN" --output none
  SETTINGS+=("ARENA_GITHUB_TOKEN=secretref:github-token")
fi
# A changed secret is read only by a new revision, hence the suffix.
az containerapp update -n $APP -g "$G" --image "$IMAGE" --set-env-vars "${SETTINGS[@]}" \
  --revision-suffix "r$(date +%s)" --output none

# The old version answers until the new one is ready to take over.
for _ in $(seq 1 60); do
  READY=$(q containerapp show -n $APP -g "$G" \
    --query "properties.latestReadyRevisionName == properties.latestRevisionName")
  [ "$READY" != true ] || break
  sleep 5
done
[ "$READY" = true ] || { echo "host: the new version did not start; the old one is still serving." >&2; exit 1; }
URL=$(q containerapp show -n $APP -g "$G" --query properties.configuration.ingress.fqdn)
for _ in $(seq 1 30); do
  if CONFIG=$(curl -sf --max-time 10 "https://$URL/api/config"); then break; fi
  sleep 5
done
echo "Server: https://$URL"
jq '{enabled, activeRuns, runIssues}' <<<"${CONFIG:?the server does not answer}"
