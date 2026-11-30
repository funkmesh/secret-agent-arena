#!/usr/bin/env bash
# One-time setup for the bug-fix pipeline.
# No paid GitHub plan and no PAT required — the fix, test gate, and merge all
# happen in a single workflow run using the built-in GITHUB_TOKEN.
#
#   bash scripts/setup-automation.sh
#
set -euo pipefail
REPO="funkmesh/secret-agent-arena"

echo "==> Repo: $REPO"

echo
echo "==> 1/2 Labels"
gh label create claude-fix -R "$REPO" -c "#1D76DB" -d "Triggers automated Claude fix" --force
gh label create bug        -R "$REPO" -c "#D73A4A" -d "Something isn't working"        --force

echo
echo "==> 2/2 Claude API sign-in (workload identity federation; no key is stored)"
vars=$(gh variable list -R "$REPO" --json name --jq '.[].name')
if echo "$vars" | grep -qx ANTHROPIC_FEDERATION_RULE_ID \
    && echo "$vars" | grep -qx ANTHROPIC_ORGANIZATION_ID; then
  echo "    Already set."
else
  echo "    Not set yet. Create the federation rule in the Claude Console, then"
  echo "    store its identifiers as repository variables. The steps and the"
  echo "    exact values to match are in .github/AUTOMATION.md."
fi

echo
echo "Done. File a bug with the 'claude-fix' label to start the pipeline."
