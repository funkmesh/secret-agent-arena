#!/usr/bin/env bash
#
# Start the local LM Studio server with CORS enabled so the Codenames AI web app
# (served from a different origin, e.g. http://localhost:8000) can reach it from
# the browser. Without CORS the browser blocks the request and every AI turn
# silently fails.
#
# Usage:
#   scripts/start-lmstudio.sh [--port PORT] [--model MODEL] [--context N]
#
# Options:
#   --port PORT      Server port (default: 1234)
#   --model MODEL    Optionally (re)load this model id before serving
#   --context N      Context length for --model (default: 8192; the game needs
#                    >= 4096 — see the app's "Context window" setting)
#
# Examples:
#   scripts/start-lmstudio.sh
#   scripts/start-lmstudio.sh --model google/gemma-4-12b --context 8192
#
set -euo pipefail

PORT=1234
MODEL=""
CONTEXT=8192

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port)    PORT="$2";    shift 2 ;;
    --model)   MODEL="$2";   shift 2 ;;
    --context) CONTEXT="$2"; shift 2 ;;
    -h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,"");print;next}{exit}' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 1 ;;
  esac
done

if ! command -v lms >/dev/null 2>&1; then
  echo "Error: 'lms' (LM Studio CLI) not found on PATH." >&2
  echo "Install LM Studio from https://lmstudio.ai, then run 'lms bootstrap'" >&2
  echo "(or add ~/.lmstudio/bin to your PATH)." >&2
  exit 1
fi

echo "Starting LM Studio server on port ${PORT} with CORS enabled…"
lms server start --cors --port "${PORT}"

if [[ -n "${MODEL}" ]]; then
  echo "Loading model '${MODEL}' with context length ${CONTEXT}…"
  lms load "${MODEL}" --context-length "${CONTEXT}" --yes
fi

BASE="http://127.0.0.1:${PORT}"

# Confirm the CORS header is actually present on a browser-style request.
if curl -sS -D - -o /dev/null "${BASE}/v1/models" -H "Origin: http://localhost" \
     2>/dev/null | grep -qi '^access-control-allow-origin:'; then
  echo "✓ CORS enabled — the web app can reach ${BASE}/v1 from the browser."
else
  echo "⚠ Could not confirm the CORS header; check the LM Studio server." >&2
fi

cat <<EOF

Configure the app provider (Players & Providers → Add provider):
  Type:           OpenAI-compatible
  Base URL:       ${BASE}/v1
  Model:          ${MODEL:-<your model id — see ${BASE}/v1/models>}
  API key:        (leave blank)
  Context window: ${CONTEXT}   (must be >= 4096)
EOF
