#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
HOOK="$DIR/../lib/reply_hook.py"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T"
PR_DIR="$HOME/.claude/code-reviewer/reviews/acme/widget/pr-7"
mkdir -p "$PR_DIR/round-1/history"
touch "$PR_DIR/round-1/history/v1.page.json"

hook() { jq -n --arg p "$1" '{prompt: $p}' | python3 "$HOOK"; }
REPLY=$'# Re: acme/widget PR 7 review, round 1, version 1\n\n## Decisions\n1. [review] GitHub action?\n   → **Comment**'

echo "Test: reply hook"
assert "python3 runs without a mise download into the temp HOME" 'python3 -c pass && [ ! -e "$HOME/.local/share/mise" ]'
assert "other prompts print nothing" '[ -z "$(hook "fix the login bug")" ]'
assert "bad stdin prints nothing" '[ -z "$(echo "not json" | python3 "$HOOK")" ]'
OUT="$(hook "$REPLY")"
assert "reply names the review dir" 'grep -qF "REVIEW_DIR=$PR_DIR/round-1" <<<"$OUT"'
assert "reply points to the reply steps" 'grep -qF "references/reply-loop.md" <<<"$OUT"'
assert "current version has no warning" '! grep -q "newer than this reply" <<<"$OUT"'

touch "$PR_DIR/round-1/history/v2.page.json"
assert "older version is flagged" 'hook "$REPLY" | grep -qF "Page version 2 is newer than this reply"'
mkdir -p "$PR_DIR/round-2"
assert "a round without a page is not newer" '! hook "$REPLY" | grep -q "Round 2"'
touch "$PR_DIR/round-2/page.json"
assert "older round is flagged" 'hook "$REPLY" | grep -qF "Round 2 is newer than this reply"'
assert "missing round says so" 'hook "${REPLY/round 1/round 9}" | grep -qF "round-9 does not exist"'

finish
