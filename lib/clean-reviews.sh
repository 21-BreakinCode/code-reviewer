#!/usr/bin/env bash
# List every stored review with the state of its PR on GitHub, and delete the
# reviews of the PRs in the given states.
#
# usage: clean-reviews.sh                      list only, deletes nothing
#        clean-reviews.sh --delete MERGED      delete the reviews of merged PRs
#        clean-reviews.sh --delete MERGED,CLOSED
#
# One line per PR: <STATE>\t<owner>/<repo>#<number>\t<pr dir>
# STATE is MERGED, CLOSED, OPEN, or UNKNOWN (gh cannot read the PR).
# A deleted PR dir gets a "deleted" fourth column. UNKNOWN is never deleted.
#
# Before a delete, each call that the user gave (Block, Suggest, Nit, Skip) goes to
# <reviews root>/../calls.jsonl, one line per finding and round. The calls show which findings
# were worth reporting. If the script cannot save them, it deletes nothing of that PR.
set -euo pipefail
umask 077  # calls.jsonl names private repositories

REVIEWS_ROOT="$(bash "$(dirname "${BASH_SOURCE[0]}")/review-store.sh" root)"
CALLS_FILE="$(dirname "$REVIEWS_ROOT")/calls.jsonl"
DELETABLE_STATES=(MERGED CLOSED)

states_to_delete=""
if [[ "${1:-}" == "--delete" ]]; then
  states_to_delete=",${2:?usage: clean-reviews.sh [--delete MERGED[,CLOSED]]},"
  for state in ${states_to_delete//,/ }; do
    [[ " ${DELETABLE_STATES[*]} " == *" $state "* ]] || { echo "error: unknown PR state $state" >&2; exit 64; }
  done
elif [[ $# -gt 0 ]]; then
  echo "usage: clean-reviews.sh [--delete MERGED[,CLOSED]]" >&2
  exit 64
fi

# A decision with no "round" is a copy that a re-review made, and Discuss is not a final call.
save_calls() {  # <pr dir> <owner/repo> <number> ; writes all rounds at once, so a retry adds no line twice
  local round_dir calls=""
  for round_dir in "$1"/round-*/; do
    [[ -f "$round_dir/page.json" && -f "$round_dir/findings.json" ]] || continue
    calls+="$(jq -c --arg repo "$2" --argjson pr "$3" --slurpfile findings "$round_dir/findings.json" '
      .decisions // {} | to_entries[]
      | select(.value.round != null and (.value.call | IN("Block", "Suggest", "Nit", "Skip")))
      | . as $decision | ($findings[0][] | select(.id == $decision.key)) as $finding
      | {repo: $repo, pr: $pr, round: $decision.value.round, id: $finding.id, call: $decision.value.call,
         severity: $finding.severity, sources: $finding.sources, summary: $finding.summary}
    ' "$round_dir/page.json")"$'\n' || return 1
  done
  [[ -n "${calls//$'\n'/}" ]] || return 0
  grep . <<<"$calls" >> "$CALLS_FILE"  # a failed write, such as a full disk, is the result of this function
}

pr_state() {  # <pr dir> <owner/repo> <number>
  local login token="" url pr_json
  login="$(cat "$1/gh-login" 2>/dev/null || true)"
  [[ -n "$login" ]] && token="$(gh auth token --user "$login" 2>/dev/null || true)"
  # the url in pr.json keeps the host, so a GitHub Enterprise PR is asked on its own host
  url=""
  for pr_json in "$1"/round-*/pr.json; do
    url="$(jq -r '.url // empty' "$pr_json" 2>/dev/null || true)"
    [[ -n "$url" ]] && break
  done
  if [[ -n "$url" ]]; then
    GH_TOKEN="${token:-${GH_TOKEN:-}}" gh pr view "$url" --json state --jq .state 2>/dev/null || echo UNKNOWN
  else
    GH_TOKEN="${token:-${GH_TOKEN:-}}" gh pr view "$3" --repo "$2" --json state --jq .state 2>/dev/null || echo UNKNOWN
  fi
}

[[ -d "$REVIEWS_ROOT" ]] || { echo "no reviews in $REVIEWS_ROOT"; exit 0; }

shopt -s nullglob
for pr_dir in "$REVIEWS_ROOT"/*/*/pr-*/; do
  pr_dir="${pr_dir%/}"
  repo_dir="${pr_dir%/*}"
  slug="${repo_dir#"$REVIEWS_ROOT"/}"
  number="${pr_dir##*/pr-}"
  state="$(pr_state "$pr_dir" "$slug" "$number")"
  if [[ "$state" != UNKNOWN && "$states_to_delete" == *",$state,"* ]]; then
    if ! save_calls "$pr_dir" "$slug" "$number"; then
      echo "error: cannot save the calls of $slug#$number, so its reviews stay" >&2
      printf '%s\t%s#%s\t%s\n' "$state" "$slug" "$number" "$pr_dir"
      continue
    fi
    rm -rf -- "$pr_dir"
    rmdir "$repo_dir" "${repo_dir%/*}" 2>/dev/null || true
    printf '%s\t%s#%s\t%s\tdeleted\n' "$state" "$slug" "$number" "$pr_dir"
  else
    printf '%s\t%s#%s\t%s\n' "$state" "$slug" "$number" "$pr_dir"
  fi
done
