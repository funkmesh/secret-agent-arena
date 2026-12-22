#!/usr/bin/env bash
# Posts the messages written by eval/bin/run_notices.dart (and by
# community_runs.dart) on their GitHub issues.
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/name arena/notify.sh DIR
#
# Always succeeds: a message that cannot be posted is a warning, never a reason
# for a run or a publish to fail.
set -uo pipefail

DIR="${1:?usage: arena/notify.sh DIR}"
[ -f "$DIR/list.tsv" ] || exit 0

post() {
  local issue="$1" once="$2" close="$3" file="$DIR/$4" title="$5" said
  if [ "$issue" = "-" ]; then
    gh issue create -R "$GITHUB_REPOSITORY" --title "$title" --body-file "$file"
    return
  fi
  if [ "$once" != "-" ]; then
    said=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$issue/comments" --jq '.[].body') || return 1
    if [[ "$said" == *"<!-- arena:$once -->"* ]]; then
      echo "Issue $issue already says this."
      return 0
    fi
  fi
  gh issue comment "$issue" -R "$GITHUB_REPOSITORY" --body-file "$file" || return 1
  [ "$close" != "close" ] || gh issue close "$issue" -R "$GITHUB_REPOSITORY" --reason completed
}

while IFS=$'\t' read -r issue once close file title; do
  post "$issue" "$once" "$close" "$file" "$title" </dev/null \
    || echo "::warning::could not post to issue $issue"
done < "$DIR/list.tsv"
exit 0
