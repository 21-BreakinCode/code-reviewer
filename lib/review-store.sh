#!/usr/bin/env bash
# Where code-reviewer keeps its reviews: one dir per PR, one round dir per review.
#   ~/.claude/code-reviewer/reviews/<owner>/<repo>/pr-<number>/round-<n>/
# The files stay until /code-reviewer:clean finds the PR merged.
#
# usage: review-store.sh new <pr-url> [gh-login]   make the next round dir
#        review-store.sh latest <pr-url>            show the newest round dir
#        review-store.sh root                       show the reviews root
set -euo pipefail

REVIEWS_ROOT="$HOME/.claude/code-reviewer/reviews"
PR_URL_PATTERN='^https?://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+)$'
FINISHED_ROUND_FILE='report.md'  # assemble-report.py writes it last; a round without it stopped early

pr_dir_of() {  # <pr-url>
  if [[ ! "$1" =~ $PR_URL_PATTERN ]]; then
    echo "error: not a pull request url: $1" >&2
    exit 2
  fi
  printf '%s/%s/%s/pr-%s\n' "$REVIEWS_ROOT" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
}

newest_round_of() {  # <pr dir> [file that the round must hold] ; prints 0 when no round qualifies
  local newest=0 round_dir round
  for round_dir in "$1"/round-*; do
    round="${round_dir##*/round-}"
    [[ -d "$round_dir" && "$round" =~ ^[0-9]+$ ]] || continue
    [[ -z "${2:-}" || -f "$round_dir/$2" ]] || continue
    ((round > newest)) && newest="$round"
  done
  echo "$newest"
}

cmd_new() {  # <pr-url> [gh-login]
  local pr_dir newest finished
  pr_dir="$(pr_dir_of "$1")"
  newest="$(newest_round_of "$pr_dir")"
  finished="$(newest_round_of "$pr_dir" "$FINISHED_ROUND_FILE")"
  umask 077
  mkdir -p "$pr_dir/round-$((newest + 1))"
  # clean reads the account that can see the repo; gh never needs a switch
  if [[ -n "${2:-}" ]]; then printf '%s\n' "$2" > "$pr_dir/gh-login"; fi
  printf 'REVIEW_DIR=%s\nROUND=%s\n' "$pr_dir/round-$((newest + 1))" "$((newest + 1))"
  if ((finished > 0)); then
    printf 'PRIOR_DIR=%s\n' "$pr_dir/round-$finished"
  else
    printf 'PRIOR_DIR=\n'
  fi
}

cmd_latest() {  # <pr-url> ; a round that stopped before its report is skipped
  local pr_dir newest
  pr_dir="$(pr_dir_of "$1")"
  newest="$(newest_round_of "$pr_dir" "$FINISHED_ROUND_FILE")"
  if ((newest == 0)); then
    echo "error: no finished review of $1 in $pr_dir. Run /code-reviewer:review-pr first" >&2
    exit 1
  fi
  printf 'REVIEW_DIR=%s\nROUND=%s\n' "$pr_dir/round-$newest" "$newest"
}

case "${1:-}" in
  new) [[ $# -ge 2 ]] || { echo "usage: review-store.sh new <pr-url> [gh-login]" >&2; exit 64; }; cmd_new "$2" "${3:-}" ;;
  latest) [[ $# -eq 2 ]] || { echo "usage: review-store.sh latest <pr-url>" >&2; exit 64; }; cmd_latest "$2" ;;
  root) echo "$REVIEWS_ROOT" ;;
  *) echo "usage: review-store.sh new <pr-url> [gh-login] | latest <pr-url> | root" >&2; exit 64 ;;
esac
