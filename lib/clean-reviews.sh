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
set -euo pipefail

REVIEWS_ROOT="$(bash "$(dirname "${BASH_SOURCE[0]}")/review-store.sh" root)"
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
    rm -rf -- "$pr_dir"
    rmdir "$repo_dir" "${repo_dir%/*}" 2>/dev/null || true
    printf '%s\t%s#%s\t%s\tdeleted\n' "$state" "$slug" "$number" "$pr_dir"
  else
    printf '%s\t%s#%s\t%s\n' "$state" "$slug" "$number" "$pr_dir"
  fi
done
